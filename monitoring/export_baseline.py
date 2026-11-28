"""Export the fixed training population using Lab 3's customer split."""
import argparse
from pathlib import Path

import pandas as pd

from models.churn.churn_model import FEATURE_COLUMNS


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--features", type=Path, default=Path("data/features"))
    ap.add_argument("--split", type=Path, default=Path("docs/lab3-evidence/split-membership.csv"))
    ap.add_argument("--output", type=Path, default=Path("monitoring/baseline/baseline.csv"))
    args = ap.parse_args()
    split = pd.read_csv(args.split)
    customers = split.loc[split.partition == "training", ["customer_id"]]
    features = pd.read_parquet(args.features, columns=["customer_id", *FEATURE_COLUMNS])
    joined = customers.merge(features, on="customer_id", how="left", validate="one_to_one", indicator=True)
    if customers.empty or not joined["_merge"].eq("both").all():
        raise ValueError("Training customer missing from the feature snapshot")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    joined.sort_values("customer_id")[FEATURE_COLUMNS].to_csv(args.output, index=False, lineterminator="\n")
    print(f"{len(customers)} training customers, {len(FEATURE_COLUMNS)} model inputs")


if __name__ == "__main__":
    main()
