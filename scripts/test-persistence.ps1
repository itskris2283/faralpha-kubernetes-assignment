<#
.SYNOPSIS
    Verifies MongoDB persistence across pod deletion and StatefulSet recreation.
#>
[CmdletBinding()]
param(
    [string]$BaseUrl = "http://127.0.0.1:5000"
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

$BaseUrl = $BaseUrl.TrimEnd("/")
$Namespace = "faralpha"
$persistKey = "persist-" + [guid]::NewGuid().ToString("N").Substring(0, 8)

Write-Host "==> Inserting unique persistence test record ($persistKey)..." -ForegroundColor Cyan
$body = @{ persistenceTestId = $persistKey; note = "survives-pod-delete" } | ConvertTo-Json -Compress
$post = Invoke-WebRequest -Uri "$BaseUrl/data" -Method POST -ContentType "application/json" -Body $body -UseBasicParsing
if ($post.StatusCode -ne 201) {
    throw "Failed to insert persistence record: $($post.StatusCode)"
}

Write-Host "==> Deleting MongoDB pod (mongodb-0) while keeping PVC/PV intact..." -ForegroundColor Yellow
minikube kubectl -- delete pod mongodb-0 -n $Namespace

Write-Host "==> Waiting for StatefulSet to recreate mongodb-0..." -ForegroundColor Cyan
minikube kubectl -- wait --for=condition=Ready pod/mongodb-0 -n $Namespace --timeout=180s

Write-Host "==> Waiting for Flask pods to report Ready against recreated MongoDB..." -ForegroundColor Cyan
minikube kubectl -- wait --for=condition=Ready pod -l app=flask-app -n $Namespace --timeout=120s

Write-Host "==> Querying GET /data to confirm record survived..." -ForegroundColor Cyan
$get = Invoke-WebRequest -Uri "$BaseUrl/data" -Method GET -UseBasicParsing
$docs = $get.Content | ConvertFrom-Json
if ($docs -isnot [System.Array]) { $docs = @($docs) }
$match = $docs | Where-Object { $_.persistenceTestId -eq $persistKey }
if (-not $match) {
    throw "Persistence check FAILED: record '$persistKey' missing after pod recreation!"
}

Write-Host "[PASS] Persistence verified: record '$persistKey' survived pod recreation." -ForegroundColor Green
