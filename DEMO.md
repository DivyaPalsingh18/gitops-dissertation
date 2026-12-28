# Demo

1. Open Docker Desktop, then: `powershell -ExecutionPolicy Bypass -File .\start-demo.ps1`
2. Shop: http://localhost:8080
3. Pod recovery (Kubernetes): `kubectl delete pod -n boutique -l app=frontend` then `kubectl get pods -n boutique`
4. Drift correction (Argo CD): `kubectl scale deploy frontend -n boutique --replicas=3` then `kubectl get deploy frontend -n boutique`
5. Deleted service: `kubectl delete svc frontend -n boutique` then `kubectl get svc -n boutique` (restart the 8080 port-forward afterwards)
6. Autoscaling: `kubectl get hpa -n boutique`
7. Grafana dashboard: "Online Boutique - GitOps"
8. Measured results from this laptop: the `results` folder
