#!/usr/bin/env bash
set -euo pipefail
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"
export AWS_PAGER=""
# Git Bash passes slash-prefixed namespaces to the Windows CLI verbatim.
export MSYS2_ARG_CONV_EXCL='*'
aws() { command aws "$@" | tr -d '\r'; }
OUT=docs/lab6-monitoring-output.txt
EP=northstar-churn-prod
ACCT=$(aws sts get-caller-identity --query Account --output text)
B=northstar-dev-data-$ACCT
NS=NorthStar/ChurnModel
S=$(python -c 'import datetime as d; print((d.datetime.now(d.timezone.utc)-d.timedelta(hours=12)).strftime("%Y-%m-%dT%H:%M:%SZ"))')
E=$(date -u +%Y-%m-%dT%H:%M:%SZ)
cap () { echo; echo "===== $1  ($(date -u +%Y-%m-%dT%H:%M:%SZ)) ====="; }

case "${1:-}" in
live)
{
  echo "Lab 6 monitoring evidence - account $ACCT"
  cap "1. Endpoint, variants, data capture"
  aws sagemaker describe-endpoint --endpoint-name $EP \
    --query '{Status:EndpointStatus,Config:EndpointConfigName,Variants:ProductionVariants[].{Name:VariantName,Weight:CurrentWeight},Capture:DataCaptureConfig}'
  CONFIG=$(aws sagemaker describe-endpoint --endpoint-name "$EP" --query EndpointConfigName --output text)
  aws sagemaker describe-endpoint-config --endpoint-config-name "$CONFIG" \
    --query '{Variants:ProductionVariants[].[VariantName,ModelName,InstanceType],Capture:DataCaptureConfig}'
  cap "2. Captured objects per variant"
  for v in champion canary; do
    echo "$v: $(aws s3 ls s3://$B/datacapture/$EP/$v/ --recursive | wc -l | tr -d ' ') files"
  done
  cap "3. Baseline in S3"
  aws s3 ls s3://$B/monitoring/baseline/
  cap "4. Drift jobs"
  for j in $(aws sagemaker list-processing-jobs --name-contains nsc-evidently \
               --query 'ProcessingJobSummaries[].ProcessingJobName' --output text); do
    aws sagemaker describe-processing-job --processing-job-name $j \
      --query '{Job:ProcessingJobName,Status:ProcessingJobStatus,Role:RoleArn,Instance:ProcessingResources.ClusterConfig.InstanceType,Start:ProcessingStartTime,End:ProcessingEndTime}'
  done
  cat monitoring/reports/drift_violations.json
  echo
  cap "5. Business layer: custom metric"
  aws cloudwatch get-metric-statistics --namespace $NS --metric-name ChurnAlertVolume \
    --dimensions Name=EndpointName,Value=$EP \
    --start-time $S --end-time $E --period 3600 --statistics Maximum
  cap "6. Model layer: drift metric"
  aws cloudwatch get-metric-statistics --namespace $NS --metric-name DriftDetected \
    --dimensions Name=EndpointName,Value=$EP \
    --start-time $S --end-time $E --period 300 --statistics Maximum \
    --query 'Datapoints[].[Timestamp,Maximum]' --output text
  for feature in days_since_last_purchase purchase_frequency_180d purchase_frequency_30d; do
    echo "$feature PSI"
    aws cloudwatch get-metric-statistics --namespace "$NS" --metric-name PSI \
      --dimensions Name=EndpointName,Value="$EP" Name=Feature,Value="$feature" \
      --start-time "$S" --end-time "$E" --period 300 --statistics Maximum \
      --query 'Datapoints[].[Timestamp,Maximum]' --output text
  done
  cap "7. Pipeline layer: recent Glue job runs"
  for j in northstar-dev-transform northstar-dev-feature-engineer; do
    aws glue get-job-runs --job-name $j \
      --query 'JobRuns[:3].[JobName,StartedOn,JobRunState,ExecutionTime]' --output text
    echo "$j completed Spark tasks"
    aws cloudwatch get-metric-statistics --namespace Glue --metric-name glue.driver.aggregate.numCompletedTasks \
      --dimensions Name=JobName,Value="$j" Name=JobRunId,Value=ALL Name=Type,Value=count \
      --start-time "$S" --end-time "$E" --period 300 --statistics Sum \
      --query 'sort_by(Datapoints,&Timestamp)[].[Timestamp,Sum]' --output text
  done
  for name in JobsSucceeded JobsFailed; do
    echo "$name terminal events"
    aws cloudwatch get-metric-statistics --namespace NorthStar/Pipeline --metric-name "$name" \
      --start-time "$S" --end-time "$E" --period 60 --statistics Sum \
      --query 'sort_by(Datapoints,&Timestamp)[].[Timestamp,Sum]' --output text
  done
  cap "8. Application layer: ModelLatency p50/p95/p99 on champion (MICROSECONDS)"
  aws cloudwatch get-metric-statistics --namespace AWS/SageMaker --metric-name ModelLatency \
    --dimensions Name=EndpointName,Value=$EP Name=VariantName,Value=champion \
    --start-time $S --end-time $E --period 3600 --extended-statistics p50 p95 p99 \
    --query 'Datapoints[].[Timestamp,ExtendedStatistics.p50,ExtendedStatistics.p95,ExtendedStatistics.p99]' --output text
  cap "9. Infrastructure layer: CPU and memory on champion (last 30 min, 5-min averages)"
  for m in CPUUtilization MemoryUtilization; do
    echo "-- $m"
    aws cloudwatch get-metric-statistics --namespace /aws/sagemaker/Endpoints --metric-name $m \
      --dimensions Name=EndpointName,Value=$EP Name=VariantName,Value=champion \
      --start-time $S --end-time $E --period 300 --statistics Average \
      --query 'sort_by(Datapoints,&Timestamp)[-6:].[Timestamp,Average]' --output text
  done
  cap "10. Alarms: threshold and state"
  aws cloudwatch describe-alarms \
    --query 'MetricAlarms[?contains(AlarmName,`northstar`)].[AlarmName,MetricName,Threshold,StateValue]' --output text
  cap "11. Dashboard"
  aws cloudwatch list-dashboards --dashboard-name-prefix NorthStar-AI-Platform \
    --query 'DashboardEntries[].[DashboardName,LastModified]' --output text
} 2>&1 | tee "$OUT"
;;
after)
[[ $(grep -c '^===== ' "$OUT") == 11 ]] || { echo "Expected eleven live sections" >&2; exit 1; }
{
  cap "12. After teardown: live API"
  endpoints=$(aws sagemaker list-endpoints --query 'Endpoints[].EndpointName' --output text | wc -w)
  echo "endpoints: $endpoints"
  jobs=$(aws sagemaker list-processing-jobs --status-equals InProgress --query 'ProcessingJobSummaries[].ProcessingJobName' --output text | wc -w)
  echo "running processing jobs: $jobs"
  alarms=$(aws cloudwatch describe-alarms --query 'MetricAlarms[?contains(AlarmName,`northstar`)].AlarmName' --output text | wc -w)
  echo "northstar alarms: $alarms"
  (( endpoints == 0 && jobs == 0 && alarms == 0 ))
} 2>&1 | tee -a "$OUT"
;;
*) echo "Usage: bash scripts/capture-lab6.sh live|after" >&2; exit 2 ;;
esac
