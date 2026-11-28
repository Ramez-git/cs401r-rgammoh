# NorthStar alert routing

The CloudFormation stack in `alarms.yaml` provisions eleven named alarms and a Glue state-change rule. Both serving variants have their own latency and CPU alarms. Production responders use the following routing specification. The lab records alarm states without connecting a personal pager, Slack workspace or ticket queue.

| Severity | Alerts and condition | Owner, delivery and response |
|---|---|---|
| P1 | `northstar-{champion,canary}-latency-critical` when p95 exceeds 500,000 µs in six consecutive one-minute periods | Page the platform on-call and incident manager immediately. Acknowledge in 5 minutes. ML serving owns recovery. |
| P2 | `northstar-{champion,canary}-latency` when p95 exceeds 200,000 µs in two consecutive minutes | Page ML serving on-call. Acknowledge in 10 minutes. Declare P1 if the critical condition follows. |
| P3 | `northstar-{champion,canary}-cpu` when average CPU exceeds 160 for three consecutive five-minute periods | Notify platform operations in Slack and open a capacity ticket within 30 minutes. CPU is summed across the two cores, so 160 is 80% of the machine. Three periods exclude a single startup spike. |
| P3 | `northstar-glue-failure` on any FAILED, ERROR or TIMEOUT terminal event from either NorthStar job | Notify data engineering in Slack and open a ticket within 15 minutes. Check the run ID and last successful feature timestamp before restarting. |
| P3 | `northstar-model-drift` on any powered window with a feature violation, and `northstar-recency-psi` specifically when recency PSI exceeds 0.20 | Notify ML on-call in Slack and open one investigation ticket within 30 minutes. Attach the report and capture partition. |
| P3 | `northstar-alert-volume-drop` when the previous completed UTC day's high-risk count is more than 30% below the preceding seven observed days' mean | Notify retention operations and open a ticket within 30 minutes. Check inference volume and capture completeness before interpreting customer behavior. |
| P4 | `northstar-offer-throttles` when Bedrock records at least one throttled call in five minutes for the offer generator's inference profile | Open a ticket for the offer service owner by the next business day. Check request IDs and retries in the generator logs. This model-level signal also includes other callers using the same profile. |

**Suppression.** While a variant's critical latency incident is open, route its P2 latency notifications to that incident and suppress repeat pages. Re-enable P2 paging after the critical alarm returns to OK for ten minutes. When recency triggers both drift alarms for the same endpoint and capture window, attach both measurements to one P3 ticket. A distinct feature or subsequent window remains visible.

**Signal ownership.** EventBridge sends Glue terminal states to a dedicated log group. Two metric filters count successful and failed jobs, including driver failures. Missing periods on event-driven metrics mean no observation. The business dashboard uses the daily maximum of cumulative alert volume. After 01:00 UTC the publisher can finalize the preceding day directly from settled capture. It compares that day with seven prior finalized daily counts. A missing day or zero reference mean leaves the drop undefined. In production run the publisher daily after capture settles and investigate missed days. The lab uses an on-demand window.

**Execution identities.** DataEngineer emits Glue metrics. MLEngineer emits endpoint host metrics. ModelMonitor is the observer identity. ModelMonitorExecution is the SageMaker processing identity that pulls the container, reads capture and baseline, and writes reports under `monitoring/`. The workstation publishes the reduced results to CloudWatch.
