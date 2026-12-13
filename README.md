# Kubernetes observability stack with SLO-based alerting

A URL shortener (FastAPI and PostgreSQL) running on Kubernetes, with monitoring that answers two questions: **are users being hurt, and how urgent is it?** Prometheus measures two service level objectives (SLOs), burn-rate alerts go to Slack through Alertmanager, and Grafana shows it all on one dashboard. The setup was deployed to Azure Kubernetes Service with Terraform and Helm, then tested with k6 load tests and six deliberate failures.

![Grafana dashboard during the experiments](docs/screenshots/grafana-aks-errors-and-latency.png)

## Results

All measured on AKS on 2026-12-13. Details and raw data: [docs/experiments.md](docs/experiments.md).

| Failure | First expected alert | Time to fire |
|---|---|---|
| API down | `UrlshortApiDown` | 93 s |
| 50% of requests fail | `UrlshortHighErrorRate` | 191 s |
| 500 ms added latency | `UrlshortHighLatencyP95` | 346 s |
| Database down | `PostgresDown` | 82 s |
| CPU starvation under load | `UrlshortHighLatencyP95` | 910 s |
| Both API pods killed | none, as expected | recovered in 5 s |

**Load:** two small API pods (0.5 CPU each) handled **700 requests per second** with 99% of requests under 146 ms. At 800 per second, p99 rose to 1.1 s because both pods reached their CPU limit. Only 1 of 586,629 requests failed in that test. [Load test details](docs/experiments.md#load-tests).

**The most useful finding:** when the database went down, users were completely cut off, but the error-rate alert never fired. The pods failed their readiness check, so Kubernetes stopped sending them traffic and the API had no failed requests to count. Only `PostgresDown` paged. [Read the explanation](docs/experiments.md#5-database-down).

## Architecture

```mermaid
flowchart LR
  gen["Traffic generator<br/>k6"] --> api["URL shortener API<br/>2 pods"]
  api --> pg[(PostgreSQL)]
  prom[Prometheus] -. scrapes .-> api
  prom -. "scrapes, via exporter" .-> pg
  prom -->|burn-rate alerts| am[Alertmanager]
  am --> slack[[Slack]]
  graf[Grafana] --> prom
```

- **SLO-based alerts:** they show how fast the error budget is being used, so they tell you how urgent a problem is.
- **Route templates as metric labels:** `/{code}` instead of each short link, which keeps the number of time series small.
- **One process per pod:** metrics stay complete, and Kubernetes does the scaling.
- **No public address for the app:** access is through `kubectl port-forward` only.
- **PostgreSQL in the cluster:** cheap and easy to break on purpose. In production I would use Azure Database for PostgreSQL.

The full diagram and the trade-offs are in [docs/architecture.md](docs/architecture.md). Screenshots from Azure, Grafana and Slack are in [docs/evidence.md](docs/evidence.md).

## SLOs

| SLO | Target (30 days) | Pages when | Opens a ticket when |
|---|---|---|---|
| Availability: requests that are not 5xx | 99.5% | budget burns 14.4x too fast (1 h and 5 min) | 6x (6 h and 30 min) |
| Latency: requests under 300 ms | 99% | 14.4x (1 h and 5 min) | 6x (6 h and 30 min) |

How this works: [docs/slos.md](docs/slos.md). What to do when an alert fires: [docs/runbook.md](docs/runbook.md).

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
| `deploy/helm/urlshort/` | Our Helm chart, including alert rules and the dashboard |
| `deploy/monitoring/` | Settings for the monitoring stack, and unit tests for the alerts |
| `infra/terraform/` | Azure network, AKS and container registry |
| `chaos/`, `loadtest/` | Failure experiments and k6 tests |
| `docs/` | Design, SLOs, runbook, experiments and cost. Raw data is in `docs/results/` |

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
