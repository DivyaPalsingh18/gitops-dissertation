# Measured results (this laptop, 28 Dec 2026)

A = baseline without Argo CD. B = same manifests with Argo CD. C = optimised (autoscaling, more frontend CPU).

## Fault trials (3 per scenario)

| Scenario | A recovered | A mean restore (s) | B recovered | B mean restore (s) |
|---|---|---|---|---|
| Delete pod | 3/3 | 12.2 | 3/3 | 12.6 |
| Kill container | 3/3 | 23.5 | 3/3 | 24.2 |
| Scale drift | 0/3 | not restored | 3/3 | 1.6 |
| Bad image | 0/3 | not restored | 3/3 | 1.8 |
| Delete service | 0/3 | not restored | 3/3 | 2.4 |

"Not restored" in A means not within the 30 s observation limit; the script then undid the fault.

## Load tests

| Env | Profile | Requests | Req/s | HTTP errors % | p95 ms | p99 ms | Probe availability % | Max frontend replicas |
|---|---|---|---|---|---|---|---|---|
| A | smoke | 166 | 2.74 | 0 | 193 | 1684 | 100 | 1 |
| A | load | 9576 | 28.99 | 0 | 1132 | 1462 | 99.6 | 1 |
| A | stress | 16337 | 41.80 | 0 | 3102 | 3697 | 77.8 | 1 |
| C | load | 10563 | 31.91 | 0 | 1010 | 1375 | 99.7 | 4 |
| C | stress | 33353 | 85.41 | 0 | 1891 | 3613 | 97.0 | 5 |

## Limits to state

- One run of each load test and three trials per fault: indicative, not statistically strong.
- Availability in fault trials covers only the short window around each fault.
- C changes two things at once (autoscaling and frontend CPU/memory limit), so their effects are not separated.
- `throttling.csv` groups by container name, so "server" combines all services.
- `hpa.txt` was captured just after sync, before any scaling; use the replica column above.
- After the C stress test the node overloaded: recommendation pods crash-looped and the node had to be restarted. The laptop could not sustain environment C.
- Node limits changed before Phase 4; see `environment.txt`.
