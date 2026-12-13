# Architecture

```mermaid
flowchart TB
  user([You, via kubectl port-forward])
  subgraph azure["Azure, Central India (Terraform)"]
    acr[(Container Registry)]
    subgraph aks["AKS obs-aks: 2 nodes, 2 vCPU / 8 GB each"]
      subgraph app["namespace urlshort (our Helm chart)"]
        gen["traffic generator<br/>k6, 5 req/s"] --> api["URL shortener API<br/>FastAPI, 2 pods"]
        api --> pg[("PostgreSQL<br/>StatefulSet + disk")]
        exp[postgres-exporter] --> pg
      end
      subgraph mon["namespace monitoring (kube-prometheus-stack)"]
        prom["Prometheus<br/>SLI and alert rules"] --> am[Alertmanager]
        graf[Grafana] --> prom
      end
      prom -. scrapes /metrics .-> api
      prom -. scrapes .-> exp
    end
    acr -. image .-> api
  end
  am --> slack[[Slack: PAGE and TICKET]]
  user --> graf
  user --> api
```

The same Helm charts run on a local [kind](https://kind.sigs.k8s.io/) cluster. Only the values files differ (`values-kind.yaml` and `values-aks.yaml`).

## How an alert reaches Slack

1. The API counts every request and its duration in `/metrics`.
2. Prometheus scrapes the metrics and calculates the share of failed and slow requests over 5 min, 30 min, 1 h and 6 h (recording rules).
3. Alert rules compare those shares with the error budget. See [slos.md](slos.md).
4. Alertmanager groups alerts, hides the ones that are only a consequence of `UrlshortApiDown`, and sends the rest to Slack as PAGE or TICKET.
5. Each message links to its section in the [runbook](runbook.md).

## Design decisions

| Decision | Why | Trade-off |
|---|---|---|
| Alert on SLO burn rate, plus a few cause alerts | It tells how urgent a problem is for users, not just that a machine is busy | Needs steady traffic, and is blind when no request reaches the API ([experiment 5](experiments.md#5-database-down)) |
| Metric labels use the route template (`/{code}`), never the real path | Every short link would otherwise create new time series and fill Prometheus | No per-link metrics |
| One worker process per pod | Metrics live in the memory of one process, so each scrape is complete. Kubernetes scales by adding pods | One pod cannot use more than about one CPU core |
| `kubectl port-forward` only, no public address for the app | Nothing is exposed to the internet, and no ingress is needed | Not reachable by real users. AKS still creates a load balancer and a public IP for outbound traffic, and both cost money |
| Readiness checks the database | A pod that cannot serve requests gets no traffic | When the database is down, all pods become NotReady at once and users get timeouts and refused connections instead of an error page |
| PostgreSQL as our own StatefulSet | Cheap, and it can be broken on purpose | One instance, no backups. In production: Azure Database for PostgreSQL |
| Local Terraform state | One person, short-lived cluster | A team would use an Azure Storage backend with locking |
| Automatic AKS upgrades off | The student quota allows 4 vCPUs of this VM family and the two nodes use all 4, so there is no room for an upgrade node | Upgrades would have to be done by rebuilding the cluster |
