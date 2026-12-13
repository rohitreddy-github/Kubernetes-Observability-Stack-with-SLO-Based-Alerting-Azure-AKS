# Evidence

Screenshots of the running system on 2026-12-13. Times in Slack and Azure are India time (UTC+5:30); Grafana shows UTC. The subscription ID is hidden.

The same state as text, from the command line: [results/aks-deployment-state.txt](results/aks-deployment-state.txt).

## Azure

**Resource group `rg-obs-slo`:** everything Terraform created.

![Resource group with the cluster, registry and network](screenshots/azure-resource-group.png)

**AKS cluster:** running Kubernetes 1.36.6 in Central India on the Free tier.

![AKS overview](screenshots/azure-aks-overview.png)

**Node pool:** 2 of 2 nodes ready.

![AKS node pool](screenshots/azure-aks-node-pools.png)

**Workloads:** the app (`urlshort`) and the monitoring stack (`monitoring`).

![AKS workloads](screenshots/azure-aks-workloads.png)

**Container registry:** holds the API image.

![Container registry](screenshots/azure-container-registry.png)

**Node resource group:** created by AKS itself. It holds the virtual machines, load balancer, public IP and disks, and it must also be gone after teardown.

![Node resource group](screenshots/azure-node-resource-group.png)

## Grafana

**Experiments 2 to 4:** the outage, the 50% errors and the added latency, with the alerts below them.

![Dashboard during the experiments](screenshots/grafana-aks-errors-and-latency.png)

**Load tests:** CPU reaches its limit and latency rises at the same moment.

![Dashboard during the load tests](screenshots/grafana-aks-load-tests.png)

## Alerts

**Prometheus** at the end of the stress test:

![Prometheus alerts](screenshots/prometheus-aks-alerts.png)

**Alertmanager** during the latency experiment, with each alert routed to the PAGE or TICKET receiver:

![Alertmanager](screenshots/alertmanager-aks-latency.png)

**Slack, API down:**

![Slack messages for the API outage](screenshots/slack-aks-api-down.png)

**Slack, 50% errors:** the PAGE, and the RESOLVED message after the fix. This was an extra run after the six experiments.

![Slack PAGE and RESOLVED](screenshots/slack-aks-page-and-resolved.png)

**Slack, after the stress test:**

![Slack resolved messages](screenshots/slack-aks-resolved.png)
