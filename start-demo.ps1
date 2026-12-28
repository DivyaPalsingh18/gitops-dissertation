# Opens the shop and Argo CD for the demo. Keep the new windows open.
# Add -Grafana to also start Grafana (it can overload this laptop).
param([switch]$Grafana)
minikube start -p gitops
kubectl config use-context gitops
$forwards = @('port-forward -n boutique svc/frontend 8080:80', 'port-forward -n argocd svc/argocd-server 8443:443')
if ($Grafana) {
  # Grafana is paused by default to save CPU and memory
  kubectl scale deploy monitoring-grafana -n monitoring --replicas=1
  kubectl rollout status deploy/monitoring-grafana -n monitoring --timeout=5m
  $forwards += 'port-forward -n monitoring svc/monitoring-grafana 3000:80'
}
foreach ($c in $forwards) { Start-Process powershell -ArgumentList '-NoExit', '-Command', "kubectl $c" }
function Secret($ns, $name, $key) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((kubectl get secret $name -n $ns -o "jsonpath={.data.$key}"))) }
Write-Host "`nShop     http://localhost:8080"
Write-Host "Argo CD  https://localhost:8443   user: admin   password: $(Secret argocd argocd-initial-admin-secret password)"
if ($Grafana) { Write-Host "Grafana  http://localhost:3000    user: admin   password: $(Secret monitoring monitoring-grafana admin-password)" }
