<#
.SYNOPSIS
    Idempotently builds and deploys the FarAlpha Flask + MongoDB stack to Minikube.
#>
[CmdletBinding()]
param(
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"

# Ensure local Docker / Minikube paths and MINIKUBE_HOME are available if not already in PATH
if (-not $env:MINIKUBE_HOME -and (Test-Path "D:\Kubernetes\data")) {
    $env:MINIKUBE_HOME = "D:\Kubernetes\data"
}
foreach ($toolPath in @("D:\Kubernetes\bin", "D:\Docker\Desktop\resources\bin")) {
    if ((Test-Path $toolPath) -and ($env:PATH -notlike "*$toolPath*")) {
        $env:PATH = "$toolPath;$env:PATH"
    }
}

$RepoRoot = Split-Path -Parent $PSScriptRoot
$K8sDir = Join-Path $RepoRoot "k8s"
$Namespace = "faralpha"
$ImageTag = "faralpha-flask:1.0.0"

function New-RandomPassword {
    param([int]$Length = 20)
    $chars = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789".ToCharArray()
    $bytes = New-Object byte[] $Length
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $result = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
    return $result
}

Write-Host "==> Checking Docker availability..." -ForegroundColor Cyan
docker info | Out-Null

Write-Host "==> Checking Minikube cluster status..." -ForegroundColor Cyan
$statusOutput = minikube status 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host "Minikube is not running. Starting existing Minikube cluster..." -ForegroundColor Yellow
    minikube start
}

Write-Host "==> Checking metrics-server addon..." -ForegroundColor Cyan
$addons = minikube addons list
if ($addons -notmatch "metrics-server.*enabled") {
    $metricsReady = minikube kubectl -- get deployment metrics-server -n kube-system --ignore-not-found -o name
    if (-not $metricsReady) {
        Write-Host "Enabling metrics-server addon..." -ForegroundColor Yellow
        minikube addons enable metrics-server
    }
}

if (-not $SkipBuild) {
    Write-Host "==> Building Flask Docker image ($ImageTag)..." -ForegroundColor Cyan
    Push-Location $RepoRoot
    try {
        docker build -t $ImageTag .
    } finally {
        Pop-Location
    }

    Write-Host "==> Loading image into Minikube..." -ForegroundColor Cyan
    minikube image load $ImageTag
}

Write-Host "==> Applying namespace..." -ForegroundColor Cyan
minikube kubectl -- apply -f (Join-Path $K8sDir "namespace.yaml")

Write-Host "==> Checking Kubernetes Secret (mongodb-secret)..." -ForegroundColor Cyan
$secretExists = $true
try {
    minikube kubectl -- get secret mongodb-secret -n $Namespace 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { $secretExists = $false }
} catch {
    $secretExists = $false
}

if ($secretExists) {
    Write-Host "Secret 'mongodb-secret' already exists; preserving existing credentials." -ForegroundColor Green
} else {
    Write-Host "Creating 'mongodb-secret' with generated development credentials..." -ForegroundColor Yellow
    $rootUser = "mongoadmin"
    $rootPass = New-RandomPassword -Length 24
    $appUser = "flask_app"
    $appPass = New-RandomPassword -Length 24
    $encodedUser = [System.Uri]::EscapeDataString($appUser)
    $encodedPass = [System.Uri]::EscapeDataString($appPass)
    $mongoUri = "mongodb://${encodedUser}:${encodedPass}@mongodb.faralpha.svc.cluster.local:27017/flask_db?authSource=flask_db"

    minikube kubectl -- create secret generic mongodb-secret `
        -n $Namespace `
        --from-literal="MONGO_INITDB_ROOT_USERNAME=$rootUser" `
        --from-literal="MONGO_INITDB_ROOT_PASSWORD=$rootPass" `
        --from-literal="MONGO_APP_USERNAME=$appUser" `
        --from-literal="MONGO_APP_PASSWORD=$appPass" `
        --from-literal="MONGODB_URI=$mongoUri" | Out-Null
    Write-Host "Secret 'mongodb-secret' created securely (credentials not printed)." -ForegroundColor Green
}

Write-Host "==> Applying MongoDB storage, config, service, and StatefulSet..." -ForegroundColor Cyan
minikube kubectl -- apply -f (Join-Path $K8sDir "mongodb-init-configmap.yaml")
minikube kubectl -- apply -f (Join-Path $K8sDir "mongodb-pv.yaml")
minikube kubectl -- apply -f (Join-Path $K8sDir "mongodb-pvc.yaml")
minikube kubectl -- apply -f (Join-Path $K8sDir "mongodb-service.yaml")
minikube kubectl -- apply -f (Join-Path $K8sDir "mongodb-statefulset.yaml")

Write-Host "==> Waiting for MongoDB StatefulSet readiness..." -ForegroundColor Cyan
minikube kubectl -- rollout status statefulset/mongodb -n $Namespace --timeout=180s

Write-Host "==> Applying Flask Deployment, Service, and HPA..." -ForegroundColor Cyan
minikube kubectl -- apply -f (Join-Path $K8sDir "flask-deployment.yaml")
minikube kubectl -- apply -f (Join-Path $K8sDir "flask-service.yaml")
minikube kubectl -- apply -f (Join-Path $K8sDir "flask-hpa.yaml")

Write-Host "==> Waiting for Flask Deployment availability..." -ForegroundColor Cyan
minikube kubectl -- rollout status deployment/flask-app -n $Namespace --timeout=180s

Write-Host "`n==> Current deployment status in namespace '$Namespace':" -ForegroundColor Cyan
minikube kubectl -- get pods,svc,pvc,hpa -n $Namespace
minikube kubectl -- get pv faralpha-mongodb-pv

Write-Host "`n==> How to access the Flask API from Windows:" -ForegroundColor Green
Write-Host "Option 1 (Minikube tunnel URL - keep terminal open):"
Write-Host "  minikube service flask-service -n faralpha --url"
Write-Host "Option 2 (Port-forward - keep terminal open):"
Write-Host "  minikube kubectl -- port-forward -n faralpha svc/flask-service 5000:5000"
