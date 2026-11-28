"""Record a completed Evidently window and its HTML in the Lab 3 MLflow App."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

import boto3
import mlflow


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--job", required=True)
    parser.add_argument("--tracking-uri", required=True)
    parser.add_argument("--region", default="us-east-1")
    parser.add_argument("--evidence", type=Path, default=Path("docs/lab6-mlflow-runs.txt"))
    args = parser.parse_args()
    session = boto3.Session(region_name=args.region)
    job = session.client("sagemaker").describe_processing_job(ProcessingJobName=args.job)
    if job["ProcessingJobStatus"] != "Completed":
        raise ValueError("Log drift only after the processing job completes")
    output = next(o["S3Output"]["S3Uri"] for o in job["ProcessingOutputConfig"]["Outputs"]
                  if o["OutputName"] == "report")
    capture = next(i["S3Input"]["S3Uri"] for i in job["ProcessingInputs"] if i["InputName"] == "capture")
    bucket, prefix = output.removeprefix("s3://").rstrip("/").split("/", 1)
    mlflow.set_tracking_uri(args.tracking_uri)
    experiment = mlflow.set_experiment("northstar-drift")
    existing = mlflow.search_runs(experiment_ids=[experiment.experiment_id],
                                  filter_string=f"tags.mlflow.runName = '{args.job}'")
    run_id = None if existing.empty else existing.iloc[0]["run_id"]
    with TemporaryDirectory() as tmp, mlflow.start_run(run_name=args.job, run_id=run_id) as run:
        for name in ("drift_violations.json", "drift_report.html"):
            path = Path(tmp, name)
            session.client("s3").download_file(bucket, f"{prefix}/{name}", str(path))
            mlflow.log_artifact(str(path))
        summary = json.loads(Path(tmp, "drift_violations.json").read_text(encoding="utf8"))
        mlflow.log_params({"job": args.job, "capture_uri": capture,
                           "variant": capture.split("/datacapture/")[1].split("/")[1],
                           "baseline_records": summary["baseline_records"],
                           "captured_records": summary["captured_records"]})
        mlflow.log_metrics({f"{spec['method']}_{feature}": spec["value"]
                            for feature, spec in summary["per_feature"].items()})
        mlflow.log_metric("violation_count", summary["violation_count"])
    runs = mlflow.search_runs(experiment_ids=[experiment.experiment_id])
    cols = ["run_id", "status", "start_time", "tags.mlflow.runName"] + [
        key for key in runs if key.startswith(("params.", "metrics."))]
    artifacts = mlflow.MlflowClient().list_artifacts(run.info.run_id)
    args.evidence.write_text(
        f"Tracking URI: {args.tracking_uri}\nExperiment: northstar-drift\n"
        + runs[cols].to_string(index=False) + "\nArtifacts: "
        + ", ".join(a.path for a in artifacts) + "\n", encoding="utf8")
    print(f"Logged {args.job} as {run.info.run_id}")


if __name__ == "__main__":
    main()
