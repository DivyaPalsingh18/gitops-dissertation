# Demo

Close other apps first: this laptop has little spare memory. The demo runs the baseline (one replica of each service) under Argo CD.

1. Open Docker Desktop, then: `powershell -ExecutionPolicy Bypass -File .\start-demo.ps1`
2. Shop: http://localhost:8080 (Argo CD: https://localhost:8443)
3. Drift correction (Argo CD): `kubectl scale deploy frontend -n boutique --replicas=3` then `kubectl get deploy frontend -n boutique` (back to 1 within seconds)
4. Deleted service: `kubectl delete svc frontend -n boutique` then `kubectl get svc -n boutique` (restart the 8080 port-forward afterwards)
5. Pod recovery (Kubernetes): `kubectl delete pod -n boutique -l app=frontend` then `kubectl get pods -n boutique` (about 12 s in the tests; restart the 8080 port-forward afterwards)
6. Autoscaling: show the replica columns in `results/SUMMARY.md`. Do not run it live: the node overloaded after the stress test.
7. Measured results from this laptop: `results/SUMMARY.md`
