# Kubernetes Observability Stack with SLO-Based Alerting on Azure AKS

![Kubernetes 1.36](https://img.shields.io/badge/Kubernetes-1.36-326CE5?logo=kubernetes&logoColor=white)
![Azure AKS](https://img.shields.io/badge/Azure-AKS-0078D4)
![Terraform](https://img.shields.io/badge/Terraform-azurerm%205-7B42BC?logo=terraform&logoColor=white)
![Prometheus](https://img.shields.io/badge/Prometheus-E6522C?logo=prometheus&logoColor=white)
![Grafana](https://img.shields.io/badge/Grafana-F46800?logo=grafana&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-009688?logo=fastapi&logoColor=white)

An end-to-end reliability engineering project: an instrumented FastAPI and PostgreSQL service on Azure Kubernetes Service, with service level objectives (SLOs), **multi-window burn-rate alerting**, Slack paging, load tests and fault injection. Infrastructure, deployment, dashboards, alert rules and experiments are all code.

Most monitoring tells you that a machine is busy. This stack answers the questions that matter during an incident: **are users being hurt, how fast is the error budget burning, and does someone need to wake up?** Every alert was then tested by breaking the running system on purpose.

![Grafana dashboard during the fault injection experiments](docs/screenshots/grafana-aks-errors-and-latency.png)

## Highlights

| | Measured on AKS |
|---|---|
| **Capacity** | 700 requests per second at 146 ms p99, on two pods with 0.5 CPU each |
| **Detection** | API outage paged in 93 s, database outage in 82 s, 50% error rate in 191 s |
| **Self-healing** | Both API pods killed at once: recovered in 5 s, no failed requests seen at 5 requests per second |
| **Under overload** | Slowed down instead of failing: 1 failed request out of 586,629 |
| **Alerting as code** | 13 alert rules and 12 recording rules, unit-tested with `promtool`, each alert with a runbook section |
| **Cost** | About $0.20 per hour (estimate), created and destroyed with Terraform |

## Architecture

```mermaid
flowchart LR
  subgraph azure["Azure, Central India (Terraform)"]
    acr[(Container Registry)]
    subgraph aks["AKS: 2 nodes, Azure CNI Overlay"]
      subgraph app["namespace: urlshort (own Helm chart)"]
        gen["Traffic generator<br/>k6, 5 req/s"] --> api["URL shortener API<br/>FastAPI, 2 pods"]
        api --> pg[("PostgreSQL 16<br/>StatefulSet + Azure disk")]
        exp[postgres-exporter] --> pg
      end
      subgraph mon["namespace: monitoring (kube-prometheus-stack)"]
        prom["Prometheus<br/>SLI and alert rules"] --> am[Alertmanager]
        graf[Grafana] --> prom
      end
      prom -. "scrape, 15 s" .-> api
      prom -. scrape .-> exp
    end
    acr -. image .-> api
  end
  am --> slack[[Slack: PAGE / TICKET]]
```

| Layer | Technology | Role |
|---|---|---|
| Application | Python 3.12, FastAPI, psycopg 3 | URL shortener with hand-written Prometheus metrics and built-in fault injection |
| Data | PostgreSQL 16 | StatefulSet with a persistent Azure disk |
| Platform | AKS 1.36, kind for local work | The same charts run in both; only the values files differ |
| Infrastructure | Terraform (azurerm) | Resource group, virtual network, AKS, container registry, and the role that lets AKS pull images |
| Packaging | Helm, Docker multi-stage build | Own chart for the app, pinned upstream charts for monitoring |
| Monitoring | Prometheus, Grafana, Alertmanager | Metrics, dashboard as code, alert routing |
| Testing | k6, pytest, promtool, Bash | Load tests, 56 app tests, alert unit tests, automated fault experiments |

The design decisions and their trade-offs are in [docs/architecture.md](docs/architecture.md).

## How it works

### 1. The service measures what users experience

A middleware records the rate, errors and duration of every request. Three details make the numbers trustworthy:

- **Bounded cardinality.** Labels use the route template (`/{code}`), never the real path. Otherwise every short link would create new time series.
- **The SLO threshold is a histogram bucket.** 300 ms is an exact bucket boundary, so "share of requests under 300 ms" is counted, not interpolated.
- **Probes are excluded.** Health checks and scrapes are not users, and would make the service look better than it is.

### 2. Prometheus turns metrics into error budgets

Recording rules calculate the share of failed and slow requests over 5 minutes, 30 minutes, 1 hour, 6 hours and 3 days. The burn rate compares that share with the budget:

```text
burn rate = bad request ratio / error budget

Availability SLO 99.5%  ->  budget 0.5%
7.2% errors             ->  burn rate 14.4  ->  a 30-day budget is gone in about 2 days
```

| SLO | Target (30 days) | Page | Ticket |
|---|---|---|---|
| Availability: requests that are not 5xx | 99.5% | 14.4x over 1 h **and** 5 min | 6x over 6 h **and** 30 min |
| Latency: requests under 300 ms | 99% | 14.4x over 1 h **and** 5 min | 6x over 6 h **and** 30 min |

The long window ignores short blips. The short window makes the alert stop soon after the fix. The full derivation is in [docs/slos.md](docs/slos.md).

### 3. Alertmanager decides who hears about it

Alerts are grouped and sent to Slack as **PAGE** (act now) or **TICKET** (act today), and each message links to its [runbook](docs/runbook.md) section. When the whole API is down, its error, latency and burn-rate alerts are inhibited, so one outage does not cause a flood of messages.

![Slack PAGE followed by RESOLVED](docs/screenshots/slack-aks-page-and-resolved.png)

### 4. Fault injection proves that it works

Each script in [`chaos/`](chaos/) applies one fault, waits for the expected alerts, removes the fault, waits for recovery, and logs every timestamp. Injected errors and latency run *inside* the metrics middleware, so they are measured exactly like real failures.

### Built for safe operation

- **API containers:** non-root, read-only file system, all Linux capabilities dropped, no service account token.
- **Rollouts:** no pod is removed before its replacement is ready, and a `preStop` delay lets traffic drain. Anti-affinity and a disruption budget protect availability.
- **Secrets:** generated in the cluster or kept in git-ignored files, never committed.
- **Exposure:** the app has no public address. Access is through `kubectl port-forward`.
- **Cost:** creating and destroying infrastructure needs a typed "yes", and `make azure-leftovers` verifies that nothing is left behind.

## Results

All measured on AKS on 2026-12-13. Method and raw data: [docs/experiments.md](docs/experiments.md).

### Fault injection

| Failure | First expected alert | Time to fire |
|---|---|---|
| API down | `UrlshortApiDown` | 93 s |
| 50% of requests fail | `UrlshortHighErrorRate` | 191 s |
| 500 ms added latency | `UrlshortHighLatencyP95` | 346 s |
| Database down | `PostgresDown` | 82 s |
| CPU starvation under load | `UrlshortHighLatencyP95` | 910 s |
| Both API pods killed | none, as expected | recovered in 5 s |

### Load tests

| Load | p99 latency | Meets the SLO |
|---|---|---|
| 50 requests per second for 10 min | 7 ms | yes |
| Spike from 20 to 300 per second | 12 ms | yes |
| 400 per second | 19 ms | yes |
| **700 per second** | **146 ms** | **yes** |
| 800 per second | 1.1 s | no |

The limit is the CPU quota of the API pods: at 800 per second they were throttled in 85% and 99% of CPU periods, while the database used less than half of its CPU limit.

![Grafana during the load tests](docs/screenshots/grafana-aks-load-tests.png)

### What the experiments taught me

**The error-rate alert missed a full outage.** When the database went down, both pods failed their readiness check and Kubernetes stopped sending them traffic. The traffic generator logged 1,497 failed requests, but the API received none, so there were no errors to count. Only `PostgresDown` paged. The fix is to measure availability from outside the API as well, and to page when no replica is available. [Full analysis](docs/experiments.md#5-database-down).

## Run it locally

You need Linux or WSL2 with Docker, kind, kubectl, Helm and make. `make check-tools` lists every tool, including the ones that only Azure needs, and `scripts/install-tools-ubuntu.sh` installs them on Ubuntu.

```bash
git clone https://github.com/rohitreddy-github/Kubernetes-Observability-Stack-with-SLO-Based-Alerting-Azure-AKS.git k8s-observability-slo
cd k8s-observability-slo
cp .env.example .env           # optional: add a Slack webhook URL
make kind-up kind-load
make deploy-monitoring ENV=kind
make deploy-app ENV=kind
make port-forward ENV=kind     # API 8080, Grafana 3000, Prometheus 9090, Alertmanager 9093
make grafana-password ENV=kind # user: admin
```

Try it out:

```bash
curl -X POST localhost:8080/api/v1/urls -H 'Content-Type: application/json' -d '{"url":"https://example.com"}'
make chaos-errors RATE=0.5 ENV=kind             # break it and watch the alerts
make chaos-reset ENV=kind                       # fix it
make loadtest SCRIPT=baseline ENV=kind          # or stress, spike
make clean                                      # remove everything
```

## Run it on Azure

> **This costs money** for as long as it runs: an estimated $0.18–0.23 per hour. See [docs/cost.md](docs/cost.md).

```bash
az login
cp infra/terraform/terraform.tfvars.example infra/terraform/terraform.tfvars   # then fill it in
make tf-plan
make tf-apply                  # asks for "yes"
make aks-bootstrap acr-push
make deploy-monitoring ENV=aks
make deploy-app ENV=aks
make port-forward ENV=aks
```

**Delete everything afterwards**, in this order, so that no disk is left behind:

```bash
helm --kube-context obs-aks uninstall urlshort postgres-exporter -n urlshort
helm --kube-context obs-aks uninstall kps -n monitoring
kubectl --context obs-aks delete pvc --all -n urlshort
kubectl --context obs-aks delete pvc --all -n monitoring
kubectl --context obs-aks get pv   # wait until this is empty
make tf-destroy                    # asks for "yes"
make azure-leftovers               # must report that nothing is left
```

## Repository layout

| Folder | Content |
|---|---|
| `app/` | FastAPI service, tests and Dockerfile |
| `deploy/helm/urlshort/` | Own Helm chart, including alert rules and the Grafana dashboard |
| `deploy/monitoring/` | Monitoring stack settings and alert unit tests |
| `infra/terraform/` | Azure network, AKS and container registry |
| `chaos/`, `loadtest/` | Fault experiments and k6 tests |
| `docs/` | Documentation. Raw measurements are in `docs/results/` |

## Documentation

| Document | Content |
|---|---|
| [Architecture](docs/architecture.md) | Design decisions and trade-offs |
| [SLOs](docs/slos.md) | Error budgets and the burn-rate calculation |
| [Runbook](docs/runbook.md) | What to do for each alert |
| [Experiments](docs/experiments.md) | Hypothesis, result and explanation for every test |
| [Evidence](docs/evidence.md) | Screenshots from Azure, Grafana, Prometheus and Slack |
| [Cost](docs/cost.md) | Prices and total cost |

## Limitations and next steps

- **The 30-day SLO window was never observed.** The cluster ran for hours, so the dashboard shows a 3-day window instead.
- **Synthetic traffic only:** 5 requests per second, more regular than real users.
- **A total outage is invisible to the SLO alerts,** because they are measured inside the API. Next: an external probe, and a page when no API replica is available.
- **PostgreSQL is a single instance** with no backups.
- **Terraform state is local.** A team would keep it in Azure Storage with locking.
- **Azure for Students limits the setup:** the credit is limited, so the cluster only ran for a short time. The quota is used up by two nodes, so there is no room for upgrades or a third node of this type. Azure also rejected the budget alert for this subscription type.
- **No logs or traces.** Next: Loki, and OpenTelemetry with Tempo.
- **No CI/CD.** Next: GitHub Actions that runs `make lint test` and builds and pushes the image.

## Cost

Estimated at $0.18–0.23 per hour. The cluster ran for 5.4 hours, so about **$1.00–1.25** in total (estimate; the actual bill is not available yet). Details: [docs/cost.md](docs/cost.md).
