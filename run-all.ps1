# Runs the whole dissertation pipeline. Safe to run again:  .\run-all.ps1 -From 4
param([int]$From = 1)
$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot; Set-Location $root
$results = "$root\results"; New-Item -ItemType Directory -Force $results | Out-Null
$env:GIT_TERMINAL_PROMPT = '0'; $env:GCM_INTERACTIVE = 'never'
$repoUrl = 'https://github.com/DivyaPalsingh18/gitops-dissertation.git'

function Log($m) { $l = "$(Get-Date -Format HH:mm:ss) $m"; Add-Content "$results\run.log" $l -Encoding UTF8; Write-Host $l }
function Must([scriptblock]$b) { $o = (& $b 2>&1 | Out-String); if ($LASTEXITCODE -ne 0) { throw $o.Trim() }; return $o }
function Publish($msg) {
  git add -A 2>&1 | Out-Null
  git commit -q -m $msg 2>&1 | Out-Null
  $o = (git push -q origin main 2>&1 | Out-String).Trim()
  if ($LASTEXITCODE -ne 0) { Log "git push failed: $o" }
}
function Phase($n, $name, [scriptblock]$b) {
  if ($n -lt $From) { return }
  Log "START $n $name"
  try { & $b; Log "DONE $n $name" } catch { Log "FAILED $n $name :: $_" }
  Publish "phase $n $name"
}
function Wait-Boutique { Must { kubectl wait deployment --all -n boutique --for=condition=Available --timeout=8m } | Out-Null }
function J($path) { (kubectl get deploy frontend -n boutique -o "jsonpath=$path" 2>$null | Out-String).Trim() }

# ---------- fault trials ----------
function Front-Pod($path) { (kubectl get pods -n boutique -l app=frontend -o "jsonpath=$path" 2>$null | Out-String).Trim() }
function Trial($envName, $sc, $n) {
  Wait-Boutique
  kubectl rollout status deploy/frontend -n boutique --timeout=4m 2>&1 | Out-Null
  $image = J '{.spec.template.spec.containers[0].image}'
  $old = Front-Pod '{.items[0].metadata.name}'
  $cid = (Front-Pod '{.items[0].status.containerStatuses[0].containerID}') -replace '^containerd://', ''
  $restarts = [int](Front-Pod '{.items[0].status.containerStatuses[0].restartCount}')
  $drift = $sc -in 'F3-scale', 'F4-bad-image', 'F5-delete-service'
  $limit = 120; if ($drift -and $envName -eq 'A') { $limit = 30 }
  $since = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  Start-Sleep 1
  $sw = [Diagnostics.Stopwatch]::StartNew()
  switch ($sc) {
    'F1-delete-pod'     { kubectl delete pod $old -n boutique --wait=false 2>&1 | Out-Null }
    'F2-kill-container' { minikube ssh -p gitops -- sudo crictl stop $cid 2>&1 | Out-Null }
    'F3-scale'          { kubectl scale deploy frontend -n boutique --replicas=3 2>&1 | Out-Null }
    'F4-bad-image'      { kubectl set image deploy/frontend -n boutique ("server=" + ($image -replace ':[^:/]+$', ':broken-tag')) 2>&1 | Out-Null }
    'F5-delete-service' { kubectl delete svc frontend -n boutique 2>&1 | Out-Null }
  }
  $restore = $null
  while ($sw.Elapsed.TotalSeconds -lt $limit) {
    $ok = $false
    switch ($sc) {
      'F1-delete-pod' { $ok = @(kubectl get pods -n boutique -l app=frontend --no-headers 2>$null | Where-Object { $_ -notmatch $old -and $_ -match '1/1\s+Running' }).Count -gt 0 }
      'F2-kill-container' { $s = Front-Pod '{.items[0].status.containerStatuses[0].restartCount} {.items[0].status.containerStatuses[0].ready}'; $p = $s -split ' '; $ok = ([int]$p[0] -gt $restarts -and $p[1] -eq 'true') }
      'F3-scale' { $ok = (J '{.spec.replicas}') -eq '1' }
      'F4-bad-image' { $ok = (J '{.spec.template.spec.containers[0].image}') -eq $image }
      'F5-delete-service' { $ok = [bool](kubectl get svc frontend -n boutique --ignore-not-found -o name 2>$null) }
    }
    if ($ok) { $restore = [math]::Round($sw.Elapsed.TotalSeconds, 1); break }
    Start-Sleep -Milliseconds 400
  }
  Start-Sleep 4
  $lines = @(kubectl logs -n probe deploy/prober "--since-time=$since" 2>$null | Where-Object { $_ -match '^PROBE ' })
  $good = @($lines | Where-Object { $_ -match '^PROBE 200' }).Count
  $avail = ''; if ($lines.Count) { $avail = [math]::Round(100 * $good / $lines.Count, 1) }
  # undo anything that was not repaired automatically
  switch ($sc) {
    'F3-scale'     { kubectl scale deploy frontend -n boutique --replicas=1 2>&1 | Out-Null }
    'F4-bad-image' { kubectl set image deploy/frontend -n boutique "server=$image" 2>&1 | Out-Null }
    'F5-delete-service' { if ($null -eq $restore) { kubectl apply -f "$env:TEMP\baseline.yaml" 2>&1 | Out-Null } }
  }
  $rec = [int]($null -ne $restore)
  Add-Content "$results\faults.csv" "$since,$envName,$sc,$n,$rec,$restore,$($lines.Count),$good,$avail" -Encoding ASCII
  Log "  $envName $sc #$n recovered=$rec restore_s=$restore availability=$avail"
}
function Run-Trials($envName) {
  if (-not (Test-Path "$results\faults.csv")) { Set-Content "$results\faults.csv" 'time_utc,env,scenario,trial,recovered,restore_s,probes,probes_ok,availability_pct' -Encoding ASCII }
  kubectl kustomize "$root\kubernetes\overlays\baseline" | Set-Content "$env:TEMP\baseline.yaml" -Encoding ASCII
  foreach ($sc in 'F1-delete-pod', 'F2-kill-container', 'F3-scale', 'F4-bad-image', 'F5-delete-service') {
    foreach ($n in 1..3) { try { Trial $envName $sc $n } catch { Log "  trial $envName $sc #$n error: $_" } }
  }
  Wait-Boutique
}

# ---------- load tests ----------
function Prom($q) {
  $u = "/api/v1/namespaces/monitoring/services/monitoring-kube-prometheus-prometheus:9090/proxy/api/v1/query?query=" + [uri]::EscapeDataString($q)
  (kubectl get --raw $u 2>$null | Out-String | ConvertFrom-Json).data.result
}
function Run-Load($envName, $loadName) {
  Wait-Boutique
  kubectl delete job k6 -n load --ignore-not-found 2>&1 | Out-Null
  (Get-Content "$root\load-testing\k6-job.yaml" -Raw).Replace('PROFILE_NAME', $loadName) | kubectl apply -f - | Out-Null
  $since = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); $sw = [Diagnostics.Stopwatch]::StartNew(); $maxRep = @{}
  Log "  k6 $envName $loadName running"
  while ($sw.Elapsed.TotalMinutes -lt 12) {
    Start-Sleep 15
    foreach ($l in @(kubectl get deploy -n boutique --no-headers 2>$null)) { $f = $l -split '\s+'; $r = [int]($f[1] -split '/')[1]; if ($r -gt [int]$maxRep[$f[0]]) { $maxRep[$f[0]] = $r } }
    $s = (kubectl get job k6 -n load -o 'jsonpath={.status.succeeded}{.status.failed}' 2>$null | Out-String).Trim()
    if ($s) { break }
  }
  $log = kubectl logs -n load job/k6 2>$null
  Set-Content "$results\k6-$envName-$loadName.log" $log -Encoding UTF8
  $line = $log | Where-Object { $_ -match 'K6SUMMARY ' } | Select-Object -Last 1
  if (-not $line) { throw "no k6 summary for $envName $loadName" }
  $m = ($line -replace '^.*?K6SUMMARY ', '') | ConvertFrom-Json
  $lines = @(kubectl logs -n probe deploy/prober "--since-time=$since" 2>$null | Where-Object { $_ -match '^PROBE ' })
  $good = @($lines | Where-Object { $_ -match '^PROBE 200' }).Count
  $avail = ''; if ($lines.Count) { $avail = [math]::Round(100 * $good / $lines.Count, 1) }
  if (-not (Test-Path "$results\load.csv")) { Set-Content "$results\load.csv" 'env,profile,requests,req_per_s,error_pct,avg_ms,p95_ms,p99_ms,availability_pct,max_frontend_replicas' -Encoding ASCII }
  $row = @($envName, $loadName, $m.http_reqs.values.count, [math]::Round($m.http_reqs.values.rate, 2), [math]::Round(100 * $m.http_req_failed.values.rate, 2), [math]::Round($m.http_req_duration.values.avg, 1), [math]::Round($m.http_req_duration.values.'p(95)', 1), [math]::Round($m.http_req_duration.values.'p(99)', 1), $avail, $maxRep['frontend']) -join ','
  Add-Content "$results\load.csv" $row -Encoding ASCII
  Log "  result $row"
  $mins = [int][math]::Ceiling($sw.Elapsed.TotalMinutes)
  $q = "sum by (container) (increase(container_cpu_cfs_throttled_periods_total{namespace='boutique',container!=''}[${mins}m])) / sum by (container) (increase(container_cpu_cfs_periods_total{namespace='boutique',container!=''}[${mins}m]))".Replace("'", [string][char]34)
  try {
    if (-not (Test-Path "$results\throttling.csv")) { Set-Content "$results\throttling.csv" 'env,profile,container,throttled_pct' -Encoding ASCII }
    foreach ($r in Prom $q) { Add-Content "$results\throttling.csv" "$envName,$loadName,$($r.metric.container),$([math]::Round(100 * [double]$r.value[1], 1))" -Encoding ASCII }
  } catch { Log "  throttling query failed: $_" }
}
function Argo($replicas) {
  kubectl scale deploy argocd-server argocd-repo-server argocd-redis -n argocd --replicas=$replicas 2>&1 | Out-Null
  kubectl scale statefulset argocd-application-controller -n argocd --replicas=$replicas 2>&1 | Out-Null
}
function Sync-App($path) {
  $app = (Get-Content "$root\argocd\application.yaml" -Raw).Replace('_REPO_URL_', $repoUrl).Replace('_PATH_', $path) -replace 'path: \S+', "path: $path"
  $app | kubectl apply -f - | Out-Null
  kubectl annotate application boutique -n argocd argocd.argoproj.io/refresh=hard --overwrite 2>&1 | Out-Null
  Start-Sleep 20
  Must { kubectl wait application/boutique -n argocd "--for=jsonpath={.status.sync.status}=Synced" --timeout=10m } | Out-Null
  Wait-Boutique
}

# keep the laptop awake while this runs
Add-Type -Name P -Namespace W -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
[W.P]::SetThreadExecutionState([uint32]2147483649) | Out-Null

Phase 1 'cluster and clean start' {
  Must { minikube start -p gitops } | Out-Null
  Must { kubectl config use-context gitops } | Out-Null
  Must { minikube addons enable metrics-server -p gitops } | Out-Null
  Remove-Item "$env:USERPROFILE\gitops-full", "$env:USERPROFILE\gitops-project.zip" -Recurse -Force -ErrorAction SilentlyContinue
  Log "  removed copied folder: $(-not (Test-Path "$env:USERPROFILE\gitops-full"))"
  Must { kubectl delete namespace boutique --ignore-not-found --wait=true } | Out-Null
  Log "  $((docker info --format '{{.NCPU}} CPUs, {{.MemTotal}} bytes') 2>&1)"
}
Phase 2 'baseline from this repository' {
  Must { kubectl apply -k "$root\kubernetes\overlays\baseline" } | Out-Null
  Must { kubectl apply -f "$root\monitoring\prober.yaml" } | Out-Null
  Wait-Boutique
  Set-Content "$results\pods-baseline.txt" (kubectl get pods -n boutique) -Encoding UTF8
}
Phase 3 'prometheus and grafana' {
  helm repo add prometheus-community https://prometheus-community.github.io/helm-charts 2>&1 | Out-Null
  helm repo add argo https://argoproj.github.io/argo-helm 2>&1 | Out-Null
  Must { helm repo update } | Out-Null
  Must { helm upgrade --install monitoring prometheus-community/kube-prometheus-stack -n monitoring --create-namespace --version 96.2.0 -f "$root\monitoring\values.yaml" --wait --timeout 12m } | Out-Null
  Must { kubectl apply -f "$root\prometheus\rules.yaml" } | Out-Null
  kubectl create configmap boutique-dashboard -n monitoring --from-file="$root\dashboards\boutique.json" --dry-run=client -o yaml | kubectl apply -f - | Out-Null
  Must { kubectl label configmap boutique-dashboard -n monitoring grafana_dashboard=1 --overwrite } | Out-Null
  Set-Content "$results\pods-monitoring.txt" (kubectl get pods -n monitoring) -Encoding UTF8
}
Phase 4 'fault trials without GitOps (A)' { Run-Trials 'A' }
Phase 5 'load tests baseline (A)' {
  kubectl create namespace load 2>&1 | Out-Null
  kubectl create configmap k6-script -n load --from-file="$root\load-testing\boutique.js" --dry-run=client -o yaml | kubectl apply -f - | Out-Null
  foreach ($p in 'smoke', 'load', 'stress') { try { Run-Load 'A' $p } catch { Log "  $_" }; Publish "load A $p" }
}
Phase 6 'argo cd and first sync (B)' {
  Must { helm upgrade --install argocd argo/argo-cd -n argocd --create-namespace --version 10.20.9 -f "$root\argocd\values.yaml" --set applicationSet.replicas=0 --wait --timeout 12m } | Out-Null
  Publish 'before sync'
  Sync-App 'kubernetes/overlays/baseline'
  Set-Content "$results\argocd-application.txt" (kubectl get application boutique -n argocd) -Encoding UTF8
}
Phase 7 'fault trials with GitOps (B)' {
  $sync = (kubectl get application boutique -n argocd -o 'jsonpath={.status.sync.status}' 2>$null | Out-String).Trim()
  if ($sync -ne 'Synced') { throw "Argo CD application is not Synced ('$sync'), so B trials were not run" }
  Run-Trials 'B'
}
Phase 8 'optimised environment and load tests (C)' {
  Argo 1
  Sync-App 'kubernetes/overlays/optimised'
  Set-Content "$results\hpa.txt" (kubectl get hpa -n boutique) -Encoding UTF8
  Argo 0
  try { foreach ($p in 'load', 'stress') { try { Run-Load 'C' $p } catch { Log "  $_" }; Publish "load C $p" } } finally { Argo 1 }
}
Phase 9 'final state' {
  Argo 1
  Set-Content "$results\final-pods.txt" (kubectl get pods -A) -Encoding UTF8
  Set-Content "$results\final-hpa.txt" (kubectl get hpa -n boutique) -Encoding UTF8
}
Log 'ALL FINISHED'; Publish 'run finished'
