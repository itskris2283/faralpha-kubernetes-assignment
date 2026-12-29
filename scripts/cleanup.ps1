<#
.SYNOPSIS
    Removes assignment workloads in Minikube while preserving MongoDB persistent data by default.
#>
[CmdletBinding()]
param(
    [switch]$DeletePersistentData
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

Write-Host "==> Removing assignment application workloads in namespace '$Namespace'..." -ForegroundColor Cyan
minikube kubectl -- delete hpa flask-hpa -n $Namespace --ignore-not-found=true
minikube kubectl -- delete service flask-service mongodb mongodb-headless -n $Namespace --ignore-not-found=true
minikube kubectl -- delete deployment flask-app -n $Namespace --ignore-not-found=true
minikube kubectl -- delete statefulset mongodb -n $Namespace --ignore-not-found=true
minikube kubectl -- delete configmap mongodb-init-script -n $Namespace --ignore-not-found=true
minikube kubectl -- delete pod faralpha-loadgen -n $Namespace --ignore-not-found=true

if ($DeletePersistentData) {
    $confirm = Read-Host "Type 'DELETE' to confirm deleting PVC, Secret, PV, and namespace '$Namespace'"
    if ($confirm -eq "DELETE") {
        minikube kubectl -- delete pvc mongodb-pvc -n $Namespace --ignore-not-found=true
        minikube kubectl -- delete secret mongodb-secret -n $Namespace --ignore-not-found=true
        minikube kubectl -- delete pv faralpha-mongodb-pv --ignore-not-found=true
        minikube kubectl -- delete namespace $Namespace --ignore-not-found=true
        Write-Host "All assignment resources and persistent claims deleted." -ForegroundColor Yellow
    } else {
        Write-Host "Persistent data deletion cancelled." -ForegroundColor Green
    }
} else {
    Write-Host "Preserved mongodb-pvc, mongodb-secret, and faralpha-mongodb-pv (re-run with -DeletePersistentData to remove)." -ForegroundColor Green
}
