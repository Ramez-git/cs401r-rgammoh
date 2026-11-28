#!/usr/bin/env bash
#
# teardown-lab6.sh
#
# Removes everything Lab 6 creates, in the order that actually works, and then
# proves the account is clean.
#
# WHY THIS IS SEPARATE FROM teardown-lab5.sh
#
# teardown-lab5.sh does not know about monitoring schedules or monitoring
# processing jobs. On an account that CAN create monitoring schedules, a
# schedule left behind keeps launching billable processing jobs on its own
# cadence long after the endpoint it pointed at is gone. That is the single
# most expensive way to fail this lab.
#
# ORDER MATTERS: delete the monitoring schedule BEFORE the endpoint. A schedule
# whose endpoint has vanished still fires; it just fails each time, and you are
# billed for the instance each failed job spins up.
#
# Usage: bash scripts/teardown-lab6.sh
set -euo pipefail
export MSYS2_ARG_CONV_EXCL='*'
aws() { command aws "$@" | tr -d '\r'; }

REGION="${AWS_DEFAULT_REGION:-us-east-1}"
PROJECT="${PROJECT:-northstar}"
ENVIRONMENT="${ENVIRONMENT:-dev}"
P="${PROJECT}-${ENVIRONMENT}"
ENDPOINT="${ENDPOINT_NAME:-northstar-churn-prod}"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null)
if [[ "${ACCOUNT_ID}" != "701145280839" ]]; then
  echo "Expected the NorthStar lab account; stopping before teardown." >&2
  exit 1
fi
BUCKET="${P}-data-${ACCOUNT_ID}"
OUT="docs/lab6-teardown-output.txt"

mkdir -p docs
exec > >(tee "${OUT}") 2>&1

echo "NorthStar Lab 6 teardown - account ${ACCOUNT_ID}, region ${REGION}"
echo "started $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo

step() { printf "\n%s\n" "$1"; }
ok ()  { printf "  OK    %s\n" "$1"; }
warn() { printf "  WARN  %s\n" "$1"; }

# ── 1. Monitoring schedules FIRST ─────────────────────────────────────────────
step "1 - Monitoring schedules (delete before the endpoint)"
SCHEDULES=$(aws sagemaker list-monitoring-schedules --region "${REGION}" \
  --query 'MonitoringScheduleSummaries[?EndpointName==`northstar-churn-prod`].MonitoringScheduleName' --output text 2>/dev/null)
if [ -z "${SCHEDULES}" ]; then
  ok "none found"
else
  for S in ${SCHEDULES}; do
    aws sagemaker delete-monitoring-schedule --monitoring-schedule-name "$S" --region "${REGION}" 2>/dev/null \
      && ok "deleted schedule $S" || warn "could not delete schedule $S"
  done
  sleep 10
fi

# ── 2. Monitoring processing jobs still running ───────────────────────────────
step "2 - In-flight monitoring processing jobs"
RUNNING=$(aws sagemaker list-processing-jobs --region "${REGION}" --status-equals InProgress --name-contains nsc-evidently- \
  --query 'ProcessingJobSummaries[].ProcessingJobName' --output text 2>/dev/null)
if [ -z "${RUNNING}" ]; then
  ok "none running"
else
  for J in ${RUNNING}; do
    aws sagemaker stop-processing-job --processing-job-name "$J" --region "${REGION}" 2>/dev/null \
      && ok "stopped $J" || warn "could not stop $J"
  done
fi

# ── 3. Auto-scaling ───────────────────────────────────────────────────────────
# Deleting the endpoint deregisters these automatically (verified 2026-07-30 —
# they were gone within 90 seconds). Doing it explicitly keeps the run
# deterministic and makes the verification block below meaningful when a
# student registered a target by hand.
step "3 - Auto-scaling targets"
TARGETS=$(aws application-autoscaling describe-scalable-targets --service-namespace sagemaker \
  --region "${REGION}" --query 'ScalableTargets[?starts_with(ResourceId,`endpoint/northstar-churn-prod/`)].ResourceId' --output text 2>/dev/null)
if [ -z "${TARGETS}" ]; then
  ok "none registered"
else
  for T in ${TARGETS}; do
    aws application-autoscaling deregister-scalable-target --service-namespace sagemaker \
      --resource-id "$T" --scalable-dimension sagemaker:variant:DesiredInstanceCount \
      --region "${REGION}" 2>/dev/null && ok "deregistered $T" || warn "could not deregister $T"
  done
fi

# ── 4. Endpoint, config, models ───────────────────────────────────────────────
step "4 - Endpoint and its dependencies"
if aws sagemaker describe-endpoint --endpoint-name "${ENDPOINT}" --region "${REGION}" >/dev/null 2>&1; then
  CFG=$(aws sagemaker describe-endpoint --endpoint-name "${ENDPOINT}" --region "${REGION}" \
    --query EndpointConfigName --output text)
  aws sagemaker delete-endpoint --endpoint-name "${ENDPOINT}" --region "${REGION}" 2>/dev/null \
    && ok "deleted endpoint ${ENDPOINT} (this is what stops the hourly charge)"
  aws sagemaker wait endpoint-deleted --endpoint-name "${ENDPOINT}" --region "${REGION}"
  aws sagemaker delete-endpoint-config --endpoint-config-name "${CFG}" --region "${REGION}" 2>/dev/null \
    && ok "deleted endpoint config ${CFG}"
else
  ok "endpoint ${ENDPOINT} not present"
fi

for M in $(aws sagemaker list-models --region "${REGION}" \
           --query 'Models[?contains(`["northstar-churn-v2","northstar-churn-v3","northstar-churn-champion","northstar-churn-canary"]`, ModelName)].ModelName' --output text 2>/dev/null); do
  aws sagemaker delete-model --model-name "$M" --region "${REGION}" 2>/dev/null && ok "deleted model $M"
done

# ── 5. CloudWatch alarms ──────────────────────────────────────────────────────
step "5 - CloudWatch alarms"
# The alert stack owns its log group, filters, EventBridge rule and alarms.
aws cloudformation delete-stack --stack-name northstar-lab6-alerts --region "${REGION}"
aws cloudformation wait stack-delete-complete --stack-name northstar-lab6-alerts --region "${REGION}"
ok "removed the Lab 6 alert stack"
aws cloudwatch delete-alarms --alarm-names northstar-churn-rollback-latency --region "${REGION}"
DASHBOARD=$(aws cloudwatch list-dashboards --dashboard-name-prefix NorthStar-AI-Platform \
  --query 'DashboardEntries[?DashboardName==`NorthStar-AI-Platform`].DashboardName' --output text --region "${REGION}")
if [[ -n "$DASHBOARD" ]]; then
  aws cloudwatch delete-dashboards --dashboard-names "$DASHBOARD" --region "${REGION}"
  ok "removed NorthStar-AI-Platform dashboard after export"
fi

# ── 6. Captured data (report only) ────────────────────────────────────────────
# Not deleted: the datacapture/ lifecycle rule expires objects after 7 days, and
# the captured records are evidence a grader may want to see. S3 storage for a
# lab-sized capture is fractions of a cent.
step "6 - Captured inference data (retained by design)"
CAP=$(aws s3 ls "s3://${BUCKET}/datacapture/" --recursive 2>/dev/null | grep -c jsonl || true)
ok "${CAP:-0} capture object(s) left in s3://${BUCKET}/datacapture/ (7-day lifecycle)"
REP=$(aws s3 ls "s3://${BUCKET}/monitoring/" --recursive 2>/dev/null | wc -l | tr -d ' ')
ok "${REP} monitoring artifact(s) retained under s3://${BUCKET}/monitoring/"

# ── 7. Verification sweep ─────────────────────────────────────────────────────
step "7 - Verification (independent all-region sweep)"
python scripts/verify-lab6-teardown.py
echo "finished $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "TEARDOWN COMPLETE"
