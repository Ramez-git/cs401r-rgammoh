# NorthStar churn monitoring and reliability

## Drift detection plan

The champion (registry v2) receives nine tenths of normal traffic. Evaluate it separately from the canary (v3) so a change in routing weights cannot masquerade as a population shift. The baseline is the frozen April 1, 2026 Lab 2 feature snapshot for the 6,999 customers in Lab 3's training split. Rebuild it with `python -m monitoring.export_baseline` from the repository root and the Lab 2 feature parquet files. The 11 columns follow inference order. Keep the baseline fixed until a reviewed model version replaces it.

A holiday promotion can shorten recency and concentrate purchases in a few days without making the model worse. A catalog refresh can shift category diversity and spend. Both are input drift. Concept drift is plausible when a price increase changes the probability of churn *at the same purchase frequency*. Degradation is the resulting loss of ranking quality, which can also follow a stale feature or serving defect. Check ETL freshness, channel and loyalty-tier mix before interpreting a drift alarm as a need to retrain.

| Champion input | Test and breach | Why monitor it |
|---|---|---|
| `days_since_last_purchase` | PSI > 0.20 | The highest-gain input in the saved feature-importance report. A stalled transaction feed moves customers toward older recency bins. |
| `purchase_frequency_180d` | PSI > 0.20 | Second in gain. Its longer window distinguishes a sustained change in buying habits from a weekend promotion. |
| `purchase_frequency_30d` | PSI > 0.20 | Third in gain. Broad shifts in recent activity can appear well before the 180-day feature responds. |
| `category_diversity_score` | KS p-value < 0.05 | Sensitive to movement across the distribution when the assortment changes. Its discrete steps and ties warrant checking the histogram. |
| `total_spend_90d` | KS p-value < 0.05 | Compares cumulative distributions without assuming normally distributed spending. Inspect the tail and promotion mix after a breach. |

Each row uses the same frozen training window and the current UTC day's champion capture. Send one customer per request, remove duplicate vectors from split checks, and require at least 500 distinct vectors. Skip undersized windows and investigate capture coverage. PSI rises with drift and the KS p-value falls. Recheck an isolated KS flag in the next independent window before acting on it. Log each report under the `northstar-drift` MLflow experiment and keep the processing job name with the result.

**Before labels mature.** Churn is observable 90 days after prediction. Once a week, compare the seven-day repurchase rate of the highest-risk decile with that of the other nine deciles in the same scoring cohort. This proxy is available seven days after scoring, plus the next daily ETL refresh. A narrowing or reversed separation in two cohorts triggers review of seasonality and offer exposure. This proxy cannot establish a recall failure. Backfill weekly recall and tier gaps when the original cohorts mature.

### Observed lab window

On November 28 UTC, the synthetic replay sent one CSV request for each of 1,000 distinct customers sampled from the held-out partition (seed 4016). Normal routing sent 899 to champion and 101 to canary. The champion job compared 899 distinct inputs against the 6,999 training rows. All five feature tests stayed within their limits. Across both variants, 98 distinct inputs scored at least 0.64282691, the fixed 90th-percentile cutoff from Lab 3's held-out scores. This daily count measures potential retention alerts. No offers were sent.

The daily-volume alarm requires eight complete UTC-day totals to compare a finished day against seven prior days. A single lab session supplies one observed partial-day count. Sparse alarms can display INSUFFICIENT_DATA after deployment; the capture file shows their actual states. The run generated neither a month of request traffic nor four mature scoring cohorts. The SLO table below defines the operating policy.

## Service-level objectives

Use rolling 30-day windows for requests. Exclude invalid client payloads and count server errors and timeouts as failed predictions. For availability, count one terminal outcome per request ID. For latency, count every eligible request across both variants. A successful response with ModelLatency below 20,000 µs earns a good event. A server error, timeout or missing latency observation consumes the request’s latency budget. Track the p95 of measured ModelLatency alongside this request-level ratio. For weekly model checks, group by scoring week, rank the full cohort once, and evaluate the most recent four mature, non-overlapping weekly samples. A missed or unevaluable weekly check blocks promotion pending investigation.

| Objective | Good events / total | Numeric error budget | Deployment freeze and release |
|---|---|---|---|
| Availability ≥99.5% | Successful predictions / eligible requests | At most 5 failures per 1,000 requests in 30 days (500 per 100,000). | Freeze serving changes when failures exceed 0.5% of rolling requests. Resume after recovery and a window within budget. |
| p95 model latency <20 ms | Successful predictions under 20,000 µs / all eligible prediction requests | Up to 5,000 requests outside the latency target per 100,000 eligible requests. Also check measured p95 stays strictly below 20 ms. | Freeze when the share outside the latency target exceeds 5% or rolling p95 reaches 20,000 µs. Resume when both measures meet target. |
| Weekly Recall@10% ≥0.25 | Mature weekly cohorts meeting recall target / four weekly cohorts | Zero failing weeks per four cohorts. Recall divides churners in the contacted decile by all churners. | A single mature week below 0.25 freezes model promotion. Replay the affected cohort and pass the next mature weekly check before release. |
| Loyalty-tier recall gap ≤10 percentage points | Mature weeks with max tier recall minus min tier recall ≤0.10 / four weekly cohorts | Zero failing weeks per four cohorts. Use the same global contact cutoff for every tier. | Freeze customer-facing promotion if any mature week exceeds 0.10 or a tier has under 100 examples, 20 positives, or 20 negatives. Require reviewed slice results and a subsequent passing week. |

The Lab 5 approval covers a synthetic canary and records a 31.4-point tier gap. Customer outreach remains frozen. A green infrastructure dashboard does not establish fairness or mature-label recall. The operational latency warning at 200 ms pages the on-call for acute trouble. The tighter 20 ms objective catches smaller regressions over the month.

## Runbook: recency drift

### Detection

`northstar-recency-psi` fires when champion PSI for `days_since_last_purchase` exceeds 0.20. Confirm the report has at least 500 distinct rows, the expected baseline size, and the same UTC date and variant as the dashboard. Inspect 30-day and 180-day frequency alongside recency.

### Triage (< 5 minutes)

1. Open the latest completed `nsc-evidently` job. Read `drift_violations.json` from its S3 output and compare the recency distribution against the training baseline.
2. Inspect the two Glue terminal states, last feature event time, capture file timestamps and campaign calendar. A failed transform or stale timestamps point to a data incident. A shift confined to a promotion cohort warrants a merchandising check.

### Containment Options

- If the feed is stale, pause refresh of the retention audience, repair the source and replay from the last complete partition. Keep the last reviewed audience only within its approved freshness window.
- If the shift is genuine or freshness cannot be established, suspend personalized outreach and serve the approved generic offer on request. Keep scoring in shadow mode for diagnosis.

### Escalation

ML on-call owns the P3 investigation and acknowledges within 30 minutes. Page data engineering within 10 minutes if a partition is missing. Page the incident manager and retention owner if an affected audience has already been released or two independent powered windows exceed 0.20.

### Resolution Verification

Require successful transform and feature-engineering runs, advancing feature timestamps, and two independent powered champion windows with recency PSI ≤0.20. Check the recency alarm returns to OK after metric publication. For a persistent legitimate shift, require reviewed model and baseline validation before resuming personalized outreach.

### Post-Incident Actions

Within 24 hours, archive the two reports, affected cohort sizes, pipeline run IDs and campaign decision. Require a postmortem for a missed campaign, customer exposure or drift persisting through two powered windows.

## Runbook: sustained inference latency

### Detection

`northstar-champion-latency-critical` or `northstar-canary-latency-critical` fires after six consecutive one-minute p95 values above 500,000 µs. The earlier warning is 200,000 µs for two minutes. Confirm request count, p50/p99, CPU, memory and 5xx errors for the exact variant.

### Triage (< 5 minutes)

1. In the endpoint description identify the live config and variant weights. Compare model latency and overhead latency against the other variant and note the last deployment time.
2. Compare traffic and resource use with the preceding 15 minutes. Check endpoint logs for worker errors, oversized inputs or restarts. A single startup datapoint cannot meet the six-period trigger.

### Containment Options

- For a canary-only regression with a healthy champion, direct new traffic to the champion using the versioned rollback action. Observe the champion's headroom and latency as its share increases.
- If both variants are slow, pause synchronous personalized offers. Serve the approved generic offer without a model call, bound retries, and queue eligible batch scores for replay after recovery.

### Escalation

Page ML serving on-call and the incident manager immediately and acknowledge within 5 minutes. Engage platform capacity support if both variants remain above 500 ms after containment for 5 minutes. Retention operations owns the fallback message and queue.

### Resolution Verification

Send single-row probes to each restored variant. Require requests to succeed and p95 below 200,000 µs for ten consecutive one-minute periods with traffic. Check both latency alarms return to OK and the replay queue drains. Inspect the separate 20 ms monthly objective before reopening deployment.

### Post-Incident Actions

Within 24 hours, record the config versions, traffic split, latency percentiles, error-budget consumption and fallback duration. Require a postmortem for every P1 page or any customer-visible fallback.
