# Opens the shop, Argo CD and Grafana for the demo. Keep the three new windows open.
minikube start -p gitops
kubectl config use-context gitops
# Grafana is paused during measurements to save memory
kubectl scale deploy monitoring-grafana -n monitoring --replicas=1
kubectl rollout status deploy/monitoring-grafana -n monitoring --timeout=5m
foreach ($c in 'port-forward -n boutique svc/frontend 8080:80', 'port-forward -n argocd svc/argocd-server 8443:443', 'port-forward -n monitoring svc/monitoring-grafana 3000:80') {
  Start-Process powershell -ArgumentList '-NoExit', '-Command', "kubectl $c"
}
function Secret($ns, $name, $key) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((kubectl get secret $name -n $ns -o "jsonpath={.data.$key}"))) }
Write-Host "`nShop     http://localhost:8080"
Write-Host "Argo CD  https://localhost:8443   user: admin   password: $(Secret argocd argocd-initial-admin-secret password)"
Write-Host "Grafana  http://localhost:3000    user: admin   password: $(Secret monitoring monitoring-grafana admin-password)"
