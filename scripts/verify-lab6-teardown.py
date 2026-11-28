"""Check each enabled commercial AWS region using live APIs; query errors fail the check."""
from concurrent.futures import ThreadPoolExecutor
import os
import sys

import boto3
from botocore.exceptions import ClientError

ENDPOINT = os.getenv("ENDPOINT_NAME", "northstar-churn-prod")


def inventory(region):
    session = boto3.Session(region_name=region)
    sm = session.client("sagemaker")
    cw = session.client("cloudwatch")

    def count(client, operation, key, predicate=None, **kwargs):
        pages = (client.get_paginator(operation).paginate(**kwargs)
                 if client.can_paginate(operation) else [getattr(client, operation)(**kwargs)])
        return sum(1 for page in pages for item in page[key] if not predicate or predicate(item))

    findings = {
        "endpoints": count(sm, "list_endpoints", "Endpoints"),
        "configs": count(sm, "list_endpoint_configs", "EndpointConfigs", NameContains="northstar"),
        "models": count(sm, "list_models", "Models", NameContains="northstar"),
        "processing": count(sm, "list_processing_jobs", "ProcessingJobSummaries", StatusEquals="InProgress"),
        "schedules": count(sm, "list_monitoring_schedules", "MonitoringScheduleSummaries"),
        "alarms": count(cw, "describe_alarms", "MetricAlarms", lambda a: "northstar" in a["AlarmName"]),
        "detectors": count(cw, "describe_anomaly_detectors", "AnomalyDetectors"),
        "scaling": count(session.client("application-autoscaling"), "describe_scalable_targets",
                         "ScalableTargets", lambda t: t["ResourceId"].startswith(f"endpoint/{ENDPOINT}/"),
                         ServiceNamespace="sagemaker"),
        "event_rules": count(session.client("events"), "list_rules", "Rules", NamePrefix="northstar-lab6"),
    }
    try:
        findings["tracking_servers"] = count(sm, "list_mlflow_tracking_servers", "TrackingServerSummaries")
    except ClientError as exc:
        message = exc.response["Error"]["Message"].lower()
        if "not supported in this region" not in message and "not available in this region" not in message:
            raise
    return region, findings


def main():
    session = boto3.Session(region_name="us-east-1")
    regions = sorted(r["RegionName"] for r in session.client("ec2").describe_regions()["Regions"])
    failed = False
    with ThreadPoolExecutor(max_workers=6) as pool:
        results = {r: pool.submit(inventory, r) for r in regions}
        for region, future in results.items():
            try:
                _, counts = future.result()
                live = {k: v for k, v in counts.items() if v}
                if live:
                    failed = True
                print(f"{region}: {live or 'clean'}", flush=True)
            except Exception as exc:
                failed = True
                print(f"{region}: verification failed: {exc}", flush=True)
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
