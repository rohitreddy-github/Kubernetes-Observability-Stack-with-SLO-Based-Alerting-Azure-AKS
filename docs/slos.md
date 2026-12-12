# SLOs and burn-rate alerts

## The idea in plain language

- **SLI (service level indicator):** a measurement of what users experience. Here: the share of requests that succeed, and the share that are fast.
- **SLO (service level objective):** the target for that measurement. For example, 99.5% of requests succeed over 30 days.
- **Error budget:** what the target allows to go wrong. A 99.5% target leaves 0.5% of requests that may fail. The budget is there to be spent on releases and experiments, but not all at once.
- **Burn rate:** how fast the budget is being used. At burn rate 1, the budget lasts exactly the 30 days. At burn rate 14.4, 2% of the 30-day budget is used in one hour, and all of it in about 2 days.

CPU alerts tell you a machine is busy. SLO alerts tell you users are being hurt, and how urgent it is.

## Our SLOs

| SLO | SLI | Target (30 days) | Error budget |
|---|---|---|---|
| Availability | share of API requests that are not 5xx | 99.5% | 0.5% |
| Latency | share of API requests served in under 300 ms | 99% | 1% |

Both exclude `/healthz`, `/readyz` and `/metrics`, because probes and scrapes are not users. A 404 counts as a success: the service gave the correct answer for a code that does not exist.

## The alerts

Each SLO has two alerts. Each alert checks a long and a short window, and both must be over the threshold.

| Alert | Windows | Burn rate | Availability threshold | Latency threshold | Budget used when the long window is full |
|---|---|---|---|---|---|
| Fast burn (`page`) | 1 h and 5 m | 14.4 | 7.2% errors | 14.4% slow | 2% |
| Slow burn (`ticket`) | 6 h and 30 m | 6 | 3% errors | 6% slow | 5% |

Why two windows:

- The **long window** shows the problem is significant. A 20-second blip does not move a 1-hour average much, so nobody is paged.
- The **short window** shows the problem is still happening. After a fix, the 1-hour average stays high for up to an hour, but the 5-minute average drops within minutes, so the alert stops.

## How long until the fast-burn alert fires?

If the error ratio jumps from 0 to `r` under constant traffic, the 1-hour ratio after `t` minutes is about `r × t / 60`. The availability threshold is 0.072, so:

| Error ratio `r` | Threshold reached after | Plus `for: 2m` |
|---|---|---|
| 50% | about 9 min | about 11 min |
| 10% | about 43 min | about 45 min |

For latency the threshold is 0.144. If every request is slow, it is also reached after about 9 minutes.

`UrlshortHighErrorRate` uses a plain 5% threshold on 5 minutes, so it reacts much sooner but does not know how much budget is at stake. These are **estimates from the formula**. Measured times are in [experiments.md](experiments.md).

The estimate needs at least one hour of earlier traffic. On a new cluster the 1-hour window only contains the few minutes that exist, so the ratio climbs faster and the alert fires earlier.

## Why there is a traffic generator

An SLI is a ratio: bad requests divided by all requests. Without requests that is 0/0, which Prometheus reports as `NaN`, and a comparison with `NaN` never fires an alert. The traffic generator sends a steady 5 requests per second, so the ratios always mean something.

The same effect creates a blind spot. If the API is completely down, it records no requests, so the SLO alerts see no errors. `UrlshortApiDown` covers that case. A production setup would also measure at the load balancer or with external probes.

## Limits of this project

- **The 30-day window was never observed.** The project ran for about a week and Prometheus keeps 3 days. The dashboard therefore shows 3-day values as a stand-in and labels them "3d". They cover only the data that exists.
- **"Budget left" is calculated on 3 days, not 30.** One bad hour uses a larger share of a 3-day budget, so these panels drop much faster than a real 30-day budget would.
- **The traffic is synthetic.** Real users are less regular.
