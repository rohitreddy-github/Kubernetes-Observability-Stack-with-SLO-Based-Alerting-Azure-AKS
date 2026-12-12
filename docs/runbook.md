# Runbook

One section per alert. Every Slack message links here.

**First, for any alert:** open the Grafana dashboard `urlshort overview` and check the "Fault injection active" panel. If it says ACTIVE, the failure was injected on purpose. `make chaos-reset ENV=kind` (or `ENV=aks`) ends it.

The commands assume `kubectl` points at the right cluster: `kubectl config use-context kind-obs` for kind, `obs-aks` for AKS.

- `page`: users are affected now, act immediately.
- `ticket`: look at it during working hours.

## UrlshortAvailabilityBudgetBurnFast

**Meaning (page):** more than 7.2% of requests failed over the last hour, and they are still failing. At this rate the 30-day error budget is gone in about 2 days.

**Likely causes:** a bad release, the database being down, or fault injection.

**First commands:**
```bash
kubectl -n urlshort get pods
kubectl -n urlshort logs -l app=urlshort-api --tail=50 | grep -v '"status": [234]'
helm -n urlshort history urlshort
```

**Resolve:** if it started with a release, run `helm -n urlshort rollback urlshort`. If the logs show database errors, continue at [PostgresDown](#postgresdown).

## UrlshortAvailabilityBudgetBurnSlow

**Meaning (ticket):** more than 3% of requests failed over the last 6 hours. Not an emergency, but the budget would be gone in 5 days.

**Likely causes:** one broken route, one bad pod, or database timeouts now and then.

**First commands:** in Prometheus, find the route and the pod:
```promql
sum by (route) (rate(http_requests_total{job="urlshort-api",status=~"5.."}[30m]))
sum by (pod) (rate(http_requests_total{job="urlshort-api",status=~"5.."}[30m]))
```

**Resolve:** if it is one pod, delete it and watch whether the errors come back. If it is one route, read the logs for that route and fix the code.

## UrlshortLatencyBudgetBurnFast

**Meaning (page):** more than 14.4% of requests took longer than 300 ms over the last hour, and they are still slow.

**Likely causes:** CPU throttling, a slow database, too much traffic, or latency injection.

**First commands:** compare these dashboard panels: "CPU throttling", "Query p95 by query" and "Requests per second by route".
```bash
kubectl -n urlshort get deploy urlshort-api -o jsonpath='{.spec.template.spec.containers[0].env}'
```

**Resolve:** if pods are throttled, add replicas: `kubectl -n urlshort scale deploy/urlshort-api --replicas=4`. If queries are slow, look at Postgres first, because more API pods would only add load to it.

## UrlshortLatencyBudgetBurnSlow

**Meaning (ticket):** more than 6% of requests were slower than 300 ms over the last 6 hours.

**Likely causes:** traffic that is slowly growing past capacity, or a query that gets slower as the table grows.

**First commands:** in Prometheus, check which query is slow:
```promql
histogram_quantile(0.95, sum by (le, query) (rate(db_query_duration_seconds_bucket[30m])))
```

**Resolve:** raise the CPU limit or the number of replicas in the Helm values, or improve the slow query.

## UrlshortApiDown

**Meaning (page):** Prometheus cannot scrape any API pod. Users get no answer at all. This alert silences the error, latency and burn-rate alerts, because they have the same cause.

**Likely causes:** the deployment was scaled to 0, the image cannot be pulled, or the pods crash at startup because the database is unreachable.

**First commands:**
```bash
kubectl -n urlshort get deploy,pods
kubectl -n urlshort describe pod -l app=urlshort-api | tail -20
kubectl -n urlshort logs -l app=urlshort-api --previous --tail=20
```

**Resolve:** scaled to 0: `kubectl -n urlshort scale deploy/urlshort-api --replicas=2`. Bad image: roll back. Crash at startup: see [PostgresDown](#postgresdown).

## UrlshortHighErrorRate

**Meaning (page):** more than 5% of requests failed in the last 5 minutes. This is the early warning. The burn-rate alert follows if it continues.

**Likely causes, first commands and fixes:** the same as [UrlshortAvailabilityBudgetBurnFast](#urlshortavailabilitybudgetburnfast).

**If it resolves by itself** and the burn-rate alert never fired, it was a short blip. Note it, but nobody needs to get up at night.

## UrlshortHighLatencyP95

**Meaning (ticket):** the slowest 5% of requests take longer than 300 ms.

**Likely causes, first commands and fixes:** the same as [UrlshortLatencyBudgetBurnFast](#urlshortlatencybudgetburnfast).

## PostgresDown

**Meaning (page):** postgres-exporter cannot connect to Postgres, or the exporter itself is gone. Every API route that uses the database fails.

**Likely causes:** the Postgres pod is not running, its volume cannot be attached, its disk is full, or only the exporter is broken.

**First commands:**
```bash
kubectl -n urlshort get sts,pods,pvc
kubectl -n urlshort logs postgres-0 --tail=30
kubectl -n urlshort describe pod postgres-0 | tail -20
kubectl -n urlshort logs deploy/postgres-exporter --tail=10
```

**Resolve:** scaled to 0: `kubectl -n urlshort scale sts/postgres --replicas=1`. PVC `Pending` on AKS: run `kubectl -n urlshort describe pvc` and check that the `managed-csi` StorageClass exists. If Postgres is fine, restart the exporter: `kubectl -n urlshort rollout restart deploy/postgres-exporter`. The API reconnects by itself.

## UrlshortDbErrors

**Meaning (ticket):** the API's own queries are failing, more than 0.1 per second. If [PostgresDown](#postgresdown) is firing too, start there.

**Likely causes:** Postgres is restarting, has no free connections, or the API's connection pool is exhausted.

**First commands:**
```bash
kubectl -n urlshort logs -l app=urlshort-api --tail=200 | grep 'database error'
kubectl -n urlshort exec postgres-0 -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "select state, count(*) from pg_stat_activity group by 1"'
```

**Resolve:** `PoolTimeout` in the logs means requests wait too long for a connection: find the slow query, or raise `api.dbPoolMax`. Keep replicas × pool size below Postgres's `max_connections` (100 by default).

## UrlshortApiReplicasLow

**Meaning (ticket):** fewer API pods are available than configured. Users may not notice yet, but there is less spare capacity.

**Likely causes:** a pod is crashing or cannot be scheduled, a node is down, or the readiness probe fails because the database is down.

**First commands:**
```bash
kubectl -n urlshort get pods -o wide
kubectl -n urlshort get events --sort-by=.lastTimestamp | tail -20
kubectl get nodes
```

**Resolve:** follow the pod's events. `Insufficient cpu`: free capacity or add a node. Readiness failures on all pods: see [PostgresDown](#postgresdown).

## UrlshortPodCrashLooping

**Meaning (ticket):** a container in the namespace restarted more than 2 times in 10 minutes.

**Likely causes:** a configuration error, an unreachable database at startup, or the memory limit (`OOMKilled`).

**First commands** (use the pod name from the alert):
```bash
kubectl -n urlshort describe pod <pod> | grep -A5 'Last State'
kubectl -n urlshort logs <pod> --previous --tail=30
```

**Resolve:** `OOMKilled`: raise the memory limit or find the leak. An exit code 3 from the API means it could not reach the database within 30 seconds of starting.

## UrlshortCpuThrottling

**Meaning (ticket):** an API pod hit its CPU limit in more than 25% of CPU periods. Requests wait for CPU time, so latency rises.

**Likely causes:** more traffic than the pods can handle, or a CPU limit that is too low.

**First commands:** compare "CPU usage vs request and limit" with "Request latency" on the dashboard.
```bash
kubectl -n urlshort get deploy urlshort-api -o jsonpath='{.spec.template.spec.containers[0].resources}'
```

**Resolve:** add replicas or raise the CPU limit. If latency is still fine, this can wait.

## UrlshortMemoryNearLimit

**Meaning (ticket):** an API pod uses more than 90% of its memory limit. At 100%, Kubernetes kills the container.

**Likely causes:** a memory leak, or many requests waiting at once.

**First commands:** look at "Memory working set vs limit". A line that climbs steadily for hours suggests a leak. A jump together with traffic suggests load.

**Resolve:** for quick relief, run `kubectl -n urlshort rollout restart deploy/urlshort-api`. Then raise the limit or fix the leak.
