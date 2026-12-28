param(
  [Parameter(Mandatory)]
  [ValidateSet('A', 'B', 'C')]
  [string]$Env,
  [string]$RepoUrl
)

. "$PSScriptRoot\..\cluster-config\settings.ps1"
$root = (Resolve-Path "$PSScriptRoot\..").Path

if ($Env -ne 'A' -and -not $RepoUrl) {
  throw 'Environments B and C need -RepoUrl'
}

kubectl delete application boutique -n argocd --ignore-not-found
kubectl delete namespace $AppNs --ignore-not-found --wait=true

if ($Env -eq 'A') {
  kubectl apply -k "$root\kubernetes\overlays\baseline"
} else {
  $path = @{ B = 'kubernetes/overlays/baseline'; C = 'kubernetes/overlays/optimised' }[$Env]
  $app = (Get-Content "$root\argocd\application.yaml" -Raw).Replace('_REPO_URL_', $RepoUrl).Replace('_PATH_', $path)
  $app | kubectl apply -f -
  if ($LASTEXITCODE -ne 0) { throw 'Could not create the Argo CD application' }
  kubectl wait application/boutique -n argocd --for=jsonpath='{.status.sync.status}'=Synced --timeout=10m
}

kubectl wait deployment --all -n $AppNs --for=condition=Available --timeout=10m
kubectl get pods -n $AppNs -o wide
