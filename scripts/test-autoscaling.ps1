<#
.SYNOPSIS
    Runs a bounded in-cluster HTTP load test to exercise Flask HPA scaling and observes downscaling.
#>
[CmdletBinding()]
param(
    [int]$LoadDurationSeconds = 90,
    [int]$Concurrency = 16,
    [int]$DownscaleWaitSeconds = 180
)

$ErrorActionPreference = "Stop"
if (-not $env:MINIKUBE_HOME -and (Test-Path "D:\Kubernetes\data")) {
    $env:MINIKUBE_HOME = "D:\Kubernetes\data"
}
foreach ($toolPath in @("D:\Kubernetes\bin", "D:\Docker\Desktop\resources\bin")) {
    if ((Test-Path $toolPath) -and ($env:PATH -notlike "*$toolPath*")) {
        $env:PATH = "$toolPath;$env:PATH"
    }
}

$Namespace = "faralpha"
$LoadPod = "faralpha-loadgen"

Write-Host "==> Verifying Metrics Server..." -ForegroundColor Cyan
minikube kubectl -- top nodes
minikube kubectl -- top pods -n $Namespace

# Clean up any leftover loadgen pod from a prior interrupted run
minikube kubectl -- delete pod $LoadPod -n $Namespace --ignore-not-found=true | Out-Null

$pythonScript = @"
import concurrent.futures
import time
import urllib.request

URL = "http://flask-service.faralpha.svc.cluster.local:5000/"
END = time.time() + $LoadDurationSeconds

def worker():
    ok = 0
    err = 0
    while time.time() < END:
        try:
            with urllib.request.urlopen(URL, timeout=3) as resp:
                resp.read()
                if resp.status == 200:
                    ok += 1
                else:
                    err += 1
        except Exception:
            err += 1
    return ok, err

with concurrent.futures.ThreadPoolExecutor(max_workers=$Concurrency) as pool:
    results = list(pool.map(lambda _: worker(), range($Concurrency)))

total_ok = sum(r[0] for r in results)
total_err = sum(r[1] for r in results)
print(f"Load complete: ok={total_ok}, err={total_err}")
"@

$pythonB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($pythonScript))

try {
    Write-Host "==> Starting bounded in-cluster load generator ($Concurrency threads for ${LoadDurationSeconds}s)..." -ForegroundColor Yellow
    minikube kubectl -- run $LoadPod -n $Namespace `
        --image=faralpha-flask:1.0.0 `
        --image-pull-policy=IfNotPresent `
        --restart=Never `
        --command -- python -c "import base64; exec(base64.b64decode('$pythonB64').decode())" | Out-Null

    $iterations = [Math]::Ceiling($LoadDurationSeconds / 15) + 2
    for ($i = 1; $i -le $iterations; $i++) {
        Start-Sleep -Seconds 15
        Write-Host "`n--- Load Observation #$i ($(Get-Date -Format 'HH:mm:ss')) ---" -ForegroundColor Cyan
        minikube kubectl -- get hpa -n $Namespace
        minikube kubectl -- top pods -n $Namespace 2>$null
        minikube kubectl -- get pods -n $Namespace -l app=flask-app
    }
} finally {
    Write-Host "`n==> Cleaning up load-generator pod..." -ForegroundColor Yellow
    minikube kubectl -- delete pod $LoadPod -n $Namespace --ignore-not-found=true | Out-Null
}

Write-Host "==> Observing downscaling window (up to ${DownscaleWaitSeconds}s)..." -ForegroundColor Cyan
$checks = [Math]::Ceiling($DownscaleWaitSeconds / 30)
for ($j = 1; $j -le $checks; $j++) {
    Start-Sleep -Seconds 30
    Write-Host "`n--- Cooldown Observation #$j ($(Get-Date -Format 'HH:mm:ss')) ---" -ForegroundColor Cyan
    minikube kubectl -- get hpa -n $Namespace
    minikube kubectl -- get pods -n $Namespace -l app=flask-app
}
