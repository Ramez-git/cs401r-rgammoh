"""Publish an Evidently result and observed UTC-day churn alert volume from a workstation."""
import argparse
from contextlib import closing
import base64
from datetime import datetime, timedelta, timezone
import json
import math
from pathlib import Path

import boto3

NAMESPACE = "NorthStar/ChurnModel"
# 90th percentile of the saved Lab 3 holdout scores. Freeze the cutoff so a
# shift in scores can change alert volume even if request volume stays flat.
ALERT_SCORE = 0.64282691


def daily_volume(s3, bucket, endpoint, day):
    """Count distinct high-risk vectors across variants for the synthetic lab feed."""
    flagged, observed = set(), set()
    for variant in ("champion", "canary"):
        prefix = f"datacapture/{endpoint}/{variant}/{day:%Y/%m/%d}/"
        for page in s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=prefix):
            for item in page.get("Contents", []):
                if not item["Key"].endswith(".jsonl"):
                    continue
                with closing(s3.get_object(Bucket=bucket, Key=item["Key"])["Body"]) as stream:
                    for line in stream.iter_lines():
                        capture = json.loads(line)["captureData"]
                        values = []
                        for key in ("endpointInput", "endpointOutput"):
                            part = capture[key]
                            raw = part["data"]
                            if part.get("encoding", "").upper() == "BASE64":
                                raw = base64.b64decode(raw, validate=True).decode()
                            values.append(raw.strip())
                        vector = tuple(float(x) for x in values[0].split(","))
                        score = float(values[1])
                        if len(vector) != 11 or not 0 <= score <= 1:
                            raise ValueError("Unexpected captured input or probability")
                        observed.add(vector)
                        if score >= ALERT_SCORE:
                            flagged.add(vector)
    return len(flagged), len(observed)


def prior_day_drop(cw, dimensions, yesterday, volume):
    """Compare the last closed day with seven finalized daily counts."""
    points = cw.get_metric_statistics(
        Namespace=NAMESPACE, MetricName="FinalChurnAlertVolume", Dimensions=dimensions,
        StartTime=yesterday - timedelta(days=7), EndTime=yesterday, Period=86400,
        Statistics=["Maximum"],
    )["Datapoints"]
    values = {p["Timestamp"].date(): p["Maximum"] for p in points}
    dates = [(yesterday - timedelta(days=n)).date() for n in range(1, 8)]
    if all(d in values for d in dates):
        average = sum(values[d] for d in dates) / 7
        if average > 0:
            return 100 * (average - volume) / average
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, required=True)
    parser.add_argument("--bucket", required=True)
    parser.add_argument("--endpoint", default="northstar-churn-prod")
    parser.add_argument("--region", default="us-east-1")
    args = parser.parse_args()
    s = boto3.Session(region_name=args.region)
    summary = json.loads(args.report.read_text(encoding="utf8"))
    if summary["underpowered_window"] or summary["captured_records"] < 500:
        raise ValueError("Insufficient distinct predictions for a drift metric")
    dims = [{"Name": "EndpointName", "Value": args.endpoint}]
    now = datetime.now(timezone.utc)
    volume, count = daily_volume(s.client("s3"), args.bucket, args.endpoint, now)
    if not count:
        raise ValueError("No captured predictions for the current UTC day")
    data = []

    def add(name, value, unit, dimensions=dims, timestamp=now):
        if not math.isfinite(value):
            raise ValueError(f"Invalid {name} measurement")
        data.append(dict(MetricName=name, Value=value, Timestamp=timestamp, Unit=unit,
                         Dimensions=dimensions))

    add("ChurnAlertVolume", volume, "Count")
    add("DriftDetected", int(summary["drift_detected"]), "Count")
    for feature, result in summary["per_feature"].items():
        add(result["method"].upper(), result["value"], "None",
            dims + [{"Name": "Feature", "Value": feature}])
    cw = s.client("cloudwatch")
    drop = None
    yesterday = now.replace(hour=0, minute=0, second=0, microsecond=0) - timedelta(days=1)
    # Allow an hour for asynchronous capture to settle after midnight.
    if now.hour >= 1:
        closed_volume, closed_count = daily_volume(s.client("s3"), args.bucket, args.endpoint, yesterday)
        if closed_count:
            add("FinalChurnAlertVolume", closed_volume, "Count", timestamp=yesterday)
            drop = prior_day_drop(cw, dims, yesterday, closed_volume)
            if drop is not None:
                add("ChurnAlertVolumeDropPct", drop, "Percent")
    cw.put_metric_data(Namespace=NAMESPACE, MetricData=data)
    print(f"UTC-day distinct vectors={count}, high-risk vectors={volume}, "
          f"drift violations={summary['violation_count']}, prior-day drop={drop}")


if __name__ == "__main__":
    main()
