# NorthStar investment review

## 1. Metric Pyramid

The second system is Track B. The offer generator ran against Bedrock in the lab. Customer delivery and purchases were outside that deployment. Thresholds below are operating proposals unless identified as case targets or existing gates. Marketing means VP of Marketing David Park, Technology means VP of Technology James Wu, Finance means CFO Robert Hess and Privacy means Chief Privacy Officer Sarah Okafor.

|System and layer|Metric and calculation|Owner / cadence|Decision|
|---|---|---|---|
|Churn · system|Share of observed churners in highest-scored tenth, measured after 90 days|Marketing / weekly mature cohort|Below 25% freezes promotion.|
|Churn · system|95th percentile model response time across requests|Technology / daily|At 20 ms, investigate serving capacity.|
|Churn · output|Unique customers selected / eligible scored|Marketing / scoring run|Above 10% blocks audience export.|
|Churn · output|Maximum minus minimum loyalty-tier recall at the global cutoff|Privacy / weekly mature cohort|Above 10 percentage points freezes outreach.|
|Churn · experience|Delivered contacts / assigned eligible customers|Marketing / campaign|Below 95% triggers address and consent audit.|
|Churn · experience|Opt-outs / delivered contacts|Privacy / weekly|Above control by one percentage point pauses sends.|
|Churn · outcome|90-day retained / randomized customers, treatment minus control|Marketing / mature cohort|Lower 95% bound at or below zero holds expansion.|
|Churn · outcome|Incremental retained customers × lifetime value less incentive and operating costs|Finance / quarter|Nonpositive contribution stops expansion.|
|Offers · system|Generated drafts passing policy checks / drafts reviewed|Privacy / batch|Any unsupported benefit blocks the draft.|
|Offers · system|Responses delivered within two seconds / attempts|Technology / daily|Below 95% activates approved generic copy.|
|Offers · output|Grounded benefit claims / claims checked against current policy|Privacy / campaign|Below 100% sends affected template to review.|
|Offers · output|Eligible proposed discounts / proposed discounts|Marketing / batch|Below 100% quarantines the batch.|
|Offers · experience|Unique redeemers / delivered offers|Marketing / campaign|Below the 12% case target keeps expansion on hold.|
|Offers · experience|Offer complaints / delivered offers|Privacy / weekly|An increase of one point over control pauses sends.|
|Offers · outcome|Treatment minus control contribution per assigned customer after discounts and returns|Finance / 90 days|Lower confidence bound at or below zero retains generic offer.|
|Offers · outcome|90-day repeat buyers / assigned customers, difference between arms|Marketing / mature cohort|No positive uplift triggers redesign.|

|Adjacent layers|Churn evidence and validation experiment|Offer evidence and validation experiment|
|---|---|---|
|System → output|Assumed for deployment. Replay two model versions on identical cohorts and join decile selection to mature tier outcomes.|Assumed for live drafts. Blind-review paired generic and generated offers using identical profiles and tally eligible, grounded claims.|
|Output → experience|Assumed. Randomize equal-sized model-ranked and recency-ranked contact lists under identical consent filters and compare delivery and opt-outs.|Assumed. Randomize reviewed personalized vs generic offers at equal incentive value and compare redemption and complaints.|
|Experience → outcome|Assumed. Retain assigned customers, including unreachable ones, in the 90-day intent-to-treat analysis.|Assumed. Link random assignment to margin and repeat orders, including nonredeemers. A redeemer-only comparison selects motivated shoppers.|

The v2 registry record for northstar-churn-models reports AUC 0.7846 against 0.7216 for recency, with a paired lift interval of 0.0434–0.0824. Its 31.4-point loyalty-tier recall gap exceeds the promotion guardrail. Lab 6 measured champion p95 at 18.87 ms and 98 potential alerts across 1,000 synthetic requests. Track B generated policy-grounded examples and logged Bedrock usage, but had no customer rollout. [Lab 5 deployment record](lab5-deployment-output.txt) · [Live monitoring evidence](lab6-monitoring-output.txt) · [Offer evaluation](lab3-track-b-report.md).

The holdout establishes predictive performance. Lab 6 monitored synthetic traffic on a different population and window. Neither pipeline joins actual offer assignment to 90-day outcomes.

## 2. Unit Economics

**Rate pull, November 29, 2026.** The following AWS CLI command was run for each service/usage pair below. Each row records the returned on-demand dimension in US East (N. Virginia).

```sh
aws pricing get-products --region us-east-1 --service-code "$service" --filters Type=TERM_MATCH,Field=regionCode,Value=us-east-1 "Type=TERM_MATCH,Field=usagetype,Value=$usage"
```

|Service|Usage|Dimension|Returned description|
|---|---|---|---|
|AmazonSageMaker|USE1-Host:ml.m5.large|4EXVMHA8CSKDZ59D.JRTCKXETXF.6YS6EN2CT7|$0.115 per Hosting ml.m5.large hour in US East (N. Virginia)|
|AmazonSageMaker|USE1-Train:ml.m5.large|JMCWJEAPVJNFJ5P4.JRTCKXETXF.6YS6EN2CT7|$0.115 per Training ml.m5.large hour in US East (N. Virginia)|
|AmazonSageMaker|USE1-Processing:ml.t3.medium|PKCBR4462JK8YVN4.JRTCKXETXF.6YS6EN2CT7|$0.05 per Processing ml.t3.medium hour in US East (N. Virginia)|
|AWSGlue|USE1-ETL-DPU-Hour|CXGYW3G8GS2SN9UG.JRTCKXETXF.6YS6EN2CT7|$0.44 per Data Processing Unit-Hour for AWS Glue ETL job|
|AWSGlue|USE1-Crawler-DPU-Hour|7TBP5C45D3X75RCH.JRTCKXETXF.6YS6EN2CT7|$0.44 per Data Processing Unit-Hour for AWS Glue crawler|

**Churn unit.** A 30-day production month serves 2.1M × 30 = 63M predictions. Baseline capacity is the two persistent Lab 5/6 instances. This is a capacity-cost scenario, conditional on sustaining roughly 24.3 requests/second on average. The lab replay did not test sustained production load.

Annual orders ≈ 3.2B × (0.72/87 + 0.28/112) = 34,482,759, using revenue shares and channel order values from the case. One day's incoming volume is 0.579 times our **163,255** raw transaction rows. The handout's 19,500-row reference would give 4.84× on its smaller pass. Mixing that multiplier with our observed compute would overstate expense. Assume incremental daily processing, linear scaling and equal allocation across three systems. A historical full rebuild would need separate costing.

Our two Glue job execution times imply (119 + 176) × 2 = 590 allocated DPU-seconds per pass. This is a worker-time estimate, not a billing export. The course reference observed 380–502 on its own data. We have one timed paired pass for this calculation, so cannot infer its run-to-run range. A 30% ETL deviation changes the platform total by 0.01%. Crawler sizing is a separate allowance. Source quantities come from deployment records and token logs.

|Monthly component|Arithmetic|USD|
|---|---|---:|
|Serving|2 × 720 × hosting rate|165.6000|
|Training|One retrain per 30-day model life × 52 Spot billable seconds / 3,600 × training rate|0.001661|
|Online reads|63 million single-unit reads × 0.25 per million|15.7500|
|Pipeline share|(2.84520 ETL DPU-hours + 5 crawler DPU-hours) × 0.44 / 3|1.15063|

Sum the four costs and divide by 63,000 thousands of predictions: **$0.003 per 1,000** (unrounded 0.00289686). Training is small because the observed champion job was short and its cost is spread across 63M scores.

**Three-system monthly plan.** One offer per unique contacted customer annually spreads 210,000 contacts over 12 months. For service, 14,000 daily contacts × 62% routine × 30 enter AI triage, including eventual escalations. Both use the measured Track B pipeline mix per generation: 90,321 input, 3,174 output and 6,462 embedding tokens across 39 Haiku calls. Exclude evaluation judges. Track C traffic and tokens are projections; multi-turn resolution can multiply that cost. Token rates use the Lab 3 US-profile estimate and Titan price dimension. Separate input and output rates are retained in the CSV. [Metered usage](lab3-evidence/rag-cost-summary.csv) · [Rate assumptions](lab3-evidence/rag-cost-assumptions.json) · [AWS Bedrock pricing, consulted November 29](https://aws.amazon.com/bedrock/pricing/).

|Category|Monthly USD|Planning basis|
|---|---:|---|
|Compute (training)|0.00|Monthly Spot retrain|
|Compute (inference)|165.60|Two real-time instances|
|Data pipeline, storage and transfer|98.97|Glue, feature reads/writes, online storage and 90 days of S3 copies; same-region transfer|
|Third-party APIs and services|833.27|Metered offer workload and a service-agent proxy|
|Human labor|3,200.00|40 shared operations and review hours at the handout rate|
|Platform and tooling|4.75|Eleven alarms, twelve custom series, daily drift run and serverless MLflow|

**Total $4,302.59/month**, 5.1% of the **$85,000** budget. Headroom is $80,697.41 under these assumptions. Labor, contacts per customer and agent turns deserve measurement before committing the balance. This run-rate excludes implementation projects and promotional discounts; charge incentives separately to campaign contribution. The CSV sums at full precision. Reconciliation rows carry comparison figures in the rate column and contribute zero additional spend.

**Optimization.** Move the two nonurgent Glue ETL jobs to Flex. At the handout Flex rate of $0.29/DPU-hour, the same 2.84520 DPU-hours fall from $1.2519 to $0.8251, saving $0.4268 monthly (34.1%). Crawler pricing stays standard. Flex can delay or interrupt workers. Reserve an overnight window, monitor the latest complete feature timestamp, and fall back to standard execution if the scoring cutoff is threatened. Serving capacity, availability and latency targets stay in place. Recheck quality and fairness on mature cohorts and block audience exports if features become stale. Keep the existing MLflow App: an always-on tracking server at $0.60/hour would add $432 in a 720-hour month for tracking already provided by the App.

## 3. Executive Value Scorecard

### NorthStar AI Platform — Q4 2026 Value Scorecard

**For Maya Chen, CDO, and Robert Hess, CFO.** NorthStar wants to retain customers before they leave and replace blanket discounts with offers customers can use profitably. The case uses 2.1 million active customers. Current annual exposure is 2.1M customers × 18% leaving × $340 lifetime value, or $128.52M. That figure sizes the problem. Savings require customers who stay because of the intervention.

|System evaluated for production|Business metric|Current performance|Target|Status|
|---|---|---|---|---|
|Churn prediction|Annual share leaving|18% case baseline; incremental customers retained unmeasured|14% in one year|Action Required|
|Offer generation|Share of delivered offers redeemed|6% for generic offers in the case; personalized offers tested in the lab only|12%|Watch|

**Can we hit the stated target?** Four points means saving 84,000 people annually. Only 210,000 unique customers can be contacted, so 40% of *everyone contacted* must stay specifically because of outreach. In the champion test, the contact list found 215 of 660 customers who subsequently left. Assuming that share transfers from the sampled 90-day population (22% leaving) to the annual customer base (18% leaving), the program reaches about 123,136 of 378,000 would-be departures. It must therefore save **68.2% of the otherwise-lost customers it reaches**. Daily rescoring does not create new annual contact slots.

A retail field experiment found 6% fewer churners among treated customers over a six-month campaign. Using that relative reduction as a scenario gives about **7,388 incremental saves**, moving annual departures from 18% to approximately **17.65%**. Transfer across retailers and time windows is uncertain. Even reaching every would-be departure at 6% effectiveness saves only 22,680. The 14% commitment needs a much more effective intervention as well as a test of whom to contact. [Retail retention field experiment, Ringbeck, Smirnov and Huchzermeier](https://papers.ssrn.com/sol3/papers.cfm?abstract_id=3378498).

**Attribution.** Randomize comparable customer pools to the existing recency-based campaign or the proposed ranking with the same contact budget and offer. Compare 90-day retention across all assigned customers. Separately randomize offer content within a common audience. Confidence in incremental business value is low until both groups have observable purchases and incentive costs.

|System|Recommendation|Reason|
|---|---|---|
|Churn prediction|Hold broad rollout|Authorize a controlled pilot after the loyalty-tier disparity is resolved. Set the first commercial milestone using measured incremental saves.|
|Offer generation|Hold broad rollout|Pilot reviewed offers at equal face value. Higher redemption can erode margin if discounts go to customers who would buy anyway.|

**Open questions.** Who changes behavior when contacted? Does additional margin cover discounts, returns and operating costs? Link campaign assignment to transactions and hold an uncontacted comparison group where campaign policy permits.

## 4. Value Methodology Note

|Field|Churn targeting policy|
|---|---|
|1. System name|NorthStar churn prediction and audience selection|
|2. Business objective|Reduce annual departures from 18% to 14% within one year while contacting at most one tenth of eligible customers.|
|3. Value dimension|Revenue retention, checked against contribution after incentives.|
|4. Primary metric|Difference in 90-day retention between randomized policy arms. Retained means at least one qualifying purchase in the forward 90 days. Analyze all assigned customers.|
|5. Guardrails|Freeze if the mature loyalty-tier capture gap exceeds 10 points, or if opt-outs exceed control by one point. Require positive incremental contribution before expansion.|
|6. Attribution method|Stratify by tier, channel and prior spending. Randomize customer IDs into disjoint pools before either policy ranks them. Each pool contacts its own top tenth with identical timing and offer terms.|
|7. Counterfactual|For the proposed control, the marketing desk ranks its pool by days since last purchase, breaks ties on customer ID, and sends the existing generic discount to the highest tenth. This reproducible comparator uses NorthStar's existing recency signal and generic-offer practice.|
|8. Measurement window|Enroll weekly cohorts for four weeks; lock assignments across waves and follow each for a full 90 days. Report the pooled effect after the last cohort matures.|
|9. Time to observe outcome|90 days after each customer's index date plus ETL settlement. Track delivery and opt-outs weekly while retention is pending.|
|10. Confidence level|Low for causal savings today. Pre-register the primary comparison, calculate customer-level 95% intervals and report intention-to-treat results.|
|11. Known confounders|Promotions, seasonality, channel mix, returns, overlapping campaigns and household spillovers. Block on enrollment week, suppress cross-arm sends and group linked households if feasible.|
|12. Financial conversion logic|Eligible customers × incremental retention × $340 gives projected lifetime value preserved. Deduct incremental discounts, service and platform costs. Validate persistence before annualizing a 90-day effect; finance should reconcile LTV gross versus contribution margin before claiming profit.|
|13. Metric owner and review cadence|VP of Marketing reviews mature cohorts monthly. CFO reviews contribution quarterly; CDO authorizes expansion.|

## 5. Measurement Reflection

The first weak link runs from selecting the highest-risk tenth to preventing departures. A customer can be easy to identify and impossible to persuade. The champion found 215 eventual departures in its 300-person holdout contact list, but that observation contains no response to outreach. To isolate responsiveness before changing ranking policy, take eligible customers in the same scored decile and randomly assign a reviewed retention offer or business-as-usual contact. Keep the discount exposure and contact history in the assignment ledger. Measure the difference in purchases over the full 90 days for everyone assigned, even when delivery fails. As a design target, detecting a three-point difference with 80% power and a two-sided 5% test needs about 4,360 customers per arm using the conservative 50% variance assumption. Expand only if the interval excludes zero and incremental contribution covers outreach.

The second weak link runs from grounded offer content to profitable redemption. A policy-correct discount can subsidize a purchase that was already going to happen. Randomize eligible customers to reviewed personalized copy or generic copy with identical terms. Stratify by tier and channel. At the case baseline of 6%, detecting a rise to 8% needs roughly 2,550 per arm at the same power and significance. Enroll for four weeks and follow each customer for 90 days. Require both a positive redemption difference and positive incremental contribution after returns. Increase enrollment if pilot margin variability makes the financial comparison underpowered.

Business outcomes are the least observed layer. Lab 6 recorded 98 potential alerts, while the lab never delivered an offer. The missing record is the join from randomized customer assignment through delivery, discount expense, purchases and returns. Budget one engineering sprint as a planning estimate to build and reconcile that ledger with the CRM and loyalty platform. The first financial review still has to wait for a mature cohort.
