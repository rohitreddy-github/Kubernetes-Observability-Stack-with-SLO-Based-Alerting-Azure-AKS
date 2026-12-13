# Experiments

Six faults were injected on AKS on 2026-12-13 to check one question: **do the right alerts fire, and how fast?** All times are UTC. Every number comes from [results/](results/):

- `chaos-log.csv`: when each alert fired and resolved
- `prometheus-aks-experiments.txt`: queries run against Prometheus afterwards
- `generator-aks-experiment-5.txt`: what the traffic generator saw during the database outage
- `k6-*.txt`: load test output

## Summary

"Time to fire" counts from the start of the experiment. "Time to resolve" counts from the moment the fault was removed. Alerts in **bold** were expected.

| Experiment | Fault | Alert | Time to fire | Time to resolve |
|---|---|---|---|---|
| 1. Kill API pods | both pods deleted at once | none, as expected | – | pods back in 5 s |
| 2. API down | 0 replicas | **UrlshortApiDown** | 93 s | 21 s |
| | | UrlshortApiReplicasLow | 131 s | 16 s |
| 3. Errors | 50% of requests fail | **UrlshortHighErrorRate** | 191 s | 274 s |
| | | UrlshortAvailabilityBudgetBurnSlow | 593 s | 1723 s |
| | | **UrlshortAvailabilityBudgetBurnFast** | 682 s | 286 s |
| 4. Latency | +500 ms on every request | **UrlshortHighLatencyP95** | 346 s | 290 s |
| | | **UrlshortLatencyBudgetBurnFast** | 687 s | 285 s |
| | | UrlshortLatencyBudgetBurnSlow | 750 s | 1724 s |
| 5. Database down | Postgres at 0 replicas | **PostgresDown** | 82 s | 21 s |
| | | UrlshortApiReplicasLow | 150 s | 21 s |
| | | UrlshortDbErrors | 156 s | 232 s |
| | | **UrlshortHighErrorRate** | **did not fire** | – |
| 6. CPU starvation | 200m CPU limit + stress test | UrlshortLatencyBudgetBurnFast | 788 s (see note) | 282 s |
| | | **UrlshortHighLatencyP95** | 910 s | 256 s |
| | | UrlshortLatencyBudgetBurnSlow | 936 s | 1783 s |
| | | **UrlshortCpuThrottling** | 941 s | 271 s |

![Grafana during experiments 2 to 4](screenshots/grafana-aks-errors-and-latency.png)

## Method

Each script in [`chaos/`](../chaos/) waits for a quiet system, applies one fault, polls Prometheus until the expected alerts fire, removes the fault, waits until the alerts resolve, and adds a line per alert to the log. The traffic generator sends 5 requests per second throughout.

The log also records the share of bad requests in the hour **before** each experiment (`errors_1h`, `slow_1h`). This matters because the burn-rate alerts look back over an hour: leftovers from one experiment can make the next alert fire early. Experiments 3 and 4 each started with 0 for the SLO they test, so their times are clean.

## 1. Kill API pods

- **Hypothesis:** Kubernetes replaces both pods before any alert fires.
- **Observed:** recovered in 5 s, with 0 failed requests in the traffic generator and no alert.
- **Explanation:** the pods keep serving for 5 s while they shut down (`preStop` sleep), which probably covered most of the gap. At 5 requests per second a very short gap could also go unnoticed, so this does not prove zero downtime at higher load.

## 2. API down

- **Hypothesis:** `UrlshortApiDown` pages within about 2 minutes.
- **Observed:** it fired after 93 s. Slack received the PAGE, the TICKET for low replicas, and both RESOLVED messages.
- **Explanation:** the alert needs 1 minute of confirmation (`for: 1m`). The rest is scrape and evaluation delay.

Hiding dependent alerts (inhibition) was tested on kind only: while `UrlshortApiDown` was firing, Alertmanager held back `UrlshortHighErrorRate` and `UrlshortAvailabilityBudgetBurnFast`.

![Slack messages](screenshots/slack-aks-api-down.png)

## 3. Error injection

- **Hypothesis:** the simple threshold alert fires first, and the budget alert several minutes later. The [formula](slos.md#how-long-until-the-fast-burn-alert-fires) predicts about 11 minutes.
- **Observed:** `UrlshortHighErrorRate` after 191 s and the fast burn after 682 s (11.4 min): a gap of 491 s. The 5-minute error ratio peaked at 50%, the 1-hour ratio at 9.4%. The same experiment on kind gave 190 s and 661 s.
- **Unexpected:** the slow-burn alert fired **before** the fast one. Its 6-hour window contained only the 75 minutes since the cluster started, so it filled up much faster than it would on a long-running cluster.
- **What I would change:** nothing in the rules. On a new cluster, the slow-burn alert should not be trusted until it has 6 hours of data.

## 4. Latency injection

- **Hypothesis:** the p95 alert fires after a little over 5 minutes (`for: 5m`), and the fast burn at about 11 minutes.
- **Observed:** 346 s and 687 s (11.5 min). p95 was reported as 975 ms and p99 as 995 ms.
- **Explanation:** the fault added 500 ms, so the real latency was a little over that. Histograms only know that a request fell between 0.5 and 1 s and interpolate inside that bucket, so the reported percentiles are too high. The SLO is not affected, because it counts requests over exactly 300 ms and that is a bucket boundary.
- **What I would change:** add a bucket between 0.5 and 1 s if exact percentiles in that range mattered.

## 5. Database down

- **Hypothesis:** requests fail with 500, so `PostgresDown` and `UrlshortHighErrorRate` both fire.
- **Observed:** `PostgresDown` fired after 82 s. **`UrlshortHighErrorRate` never fired, although users were completely cut off.**
- **Explanation:** readiness checks the database, so after 14 s no pod was Ready and Kubernetes stopped sending them traffic. The generator logged 1,497 failed requests (867 timeouts and 630 refused connections), but the API recorded **no requests at all** for the next 10 minutes. The error alert was pending for about a minute on the first few 500s. Then its ratio became 0/0 and it was dropped. `UrlshortApiDown` did not fire either, because Prometheus could still scrape both pods.
- **Trade-off:** checking the database in readiness is useful when one pod has a problem, because traffic moves to the others. Here every pod depends on the same database, so it turns an error into a full outage that the API itself cannot see.
- **What I would change:** page when no API replica is available (today that is only a TICKET, at 150 s), and measure availability from outside the API with a probe or at the load balancer.

## 6. CPU starvation

- **Hypothesis:** a low CPU limit causes throttling, and throttling causes the latency.
- **Observed:** with 200m CPU per pod, p99 was 59 ms at 250 requests per second and 2.77 s at 300. Pods were throttled in up to 99% of CPU periods. Only 3 of 173,880 requests failed: the service got slow, it did not break.
- **Note on the fast-burn time:** the hour before already contained 23% slow requests from experiment 4, above the 14.4% threshold. That alert only had to wait for the 5-minute window, so **788 s must not be compared** with the 687 s of experiment 4.
- **Explanation:** latency stays flat until the pods run out of CPU and then jumps, because requests queue. The throttling alert names the cause; the latency alerts only show the symptom.
- **What I would change:** alert before the limit is reached, for example on CPU usage against the limit, and enable the autoscaler.

![Latency alerts in Alertmanager](screenshots/alertmanager-aks-latency.png)

## Load tests

All tests use the traffic generator's mix: 80% redirects, 15% new links, 5% lookups. "Meets the target" means that 99% of requests finish in under 300 ms and fewer than 0.5% fail.

| Test | Load | Requests | Failed | p99 | Meets the target |
|---|---|---|---|---|---|
| Baseline | 50/s for 10 min | 30,021 | 0 | 7 ms | yes |
| Spike | 20/s to 300/s in 10 s, held for 2 min | 42,819 | 0 | 12 ms | yes |
| Stress | 50/s to 400/s in 8 steps | 198,026 | 0 | 19 ms at 400/s | yes, at every step |

The stress test did not reach a limit, so it was repeated with higher rates:

| Planned rate | p99 | Not sent in time | Meets the target |
|---|---|---|---|
| 500/s | 29 ms | 0 | yes |
| 600/s | 56 ms | 72 (0.1%) | yes |
| **700/s** | **146 ms** | 103 (0.1%) | **yes** |
| **800/s** | **1.1 s** | 9,571 (11%) | **no** |
| 900/s to 1,200/s | 1.0 s | 22% to 41% | no |

- **The knee is between 700 and 800 requests per second.** Above it the service still answered only about 700 per second, whatever the planned rate.
- **The bottleneck is the API's CPU limit** (500m per pod, 2 pods). At 800/s both pods used 0.48 to 0.50 cores and were throttled in 85% and 99% of CPU periods. The database used 0.19 of its 0.5 cores, the load generator 0.25 of 1, and the busiest node 69%.
- **It got slow, but did not break:** 1 of 586,629 requests failed.
- **CPU and capacity grow together:** with 200m per pod the knee was between 250 and 300 requests per second, and with 500m between 700 and 800.
- **k6 could not send every request above the knee,** because all 400 of its virtual users were waiting for answers. Real latency with unlimited users would be higher than the p99 shown for 800/s and above.

![Grafana during the load tests](screenshots/grafana-aks-load-tests.png)
