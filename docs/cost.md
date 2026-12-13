# Cost

**Actual cost: awaiting cost data.** Azure shows it in Cost Management about a day after use.

## Estimate

Prices were read on 2026-12-12 from Azure's official price feed, the [Azure Retail Prices API](https://prices.azure.com/api/retail/prices): USD, pay-as-you-go, Central India. Each **price** is confirmed by that source. The **totals** are estimates: price × planned use.

| Item | Price | Per hour |
|---|---|---|
| 2 nodes `Standard_D2as_v4` (2 vCPU, 8 GB) | $0.0622 per hour each | $0.1244 |
| Load balancer, created by AKS | $0.025 per hour + $0.005 per GB | $0.0250 |
| Public IP address, created by AKS | $0.005 per hour | $0.0050 |
| 2 node disks, 32 GB Premium SSD (P4) | $5.28 per month each | $0.0145 |
| 2 data disks, Standard SSD (E2 and E3) | $0.66 and $1.32 per month | $0.0027 |
| Container registry, Basic | $0.1666 per day | $0.0069 |
| **Total** | | **about $0.18** |
| AKS "FreeTierInfrastructureCost", if charged | $0.05 per hour | $0.0500 |
| **Total with that item** | | **about $0.23** |

The last item is unclear. The AKS documentation says cluster management is free on the Free tier, but the price feed has listed this charge since 2026-10-01. The actual bill will show which is right.

## Cluster time

| | Time (UTC) |
|---|---|
| `terraform apply` started | 2026-12-13 03:18 |
| `terraform destroy` finished | 2026-12-13 08:43 |
| **Total** | **5.4 hours** |

**Estimated total: $0.98 to $1.25** (5.4 hours × $0.18 to $0.23).

After the teardown, nothing of this project was left in the subscription: [results/aks-teardown.txt](results/aks-teardown.txt).

## How the cost was kept low

- The cluster ran only for the tests. Development and the first experiments ran on a local kind cluster for free.
- Two small nodes, the AKS Free tier, and no public load balancer for the app.
- `make tf-apply` and `make tf-destroy` ask for a typed "yes", and `make azure-leftovers` checks that nothing is left behind.
- **There was no budget alert.** Azure rejects budgets on the Azure for Students offer, so the running cost was tracked by hand.

Left running, this cluster would cost about $4.30 to $5.50 per day and use up a $100 credit in about three weeks.
