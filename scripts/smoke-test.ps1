<#
.SYNOPSIS
    Runs API smoke tests against a reachable Flask endpoint.
#>
[CmdletBinding()]
param(
    [string]$BaseUrl = "http://127.0.0.1:5000"
)

$ErrorActionPreference = "Stop"
$BaseUrl = $BaseUrl.TrimEnd("/")

Write-Host "==> Running smoke tests against $BaseUrl" -ForegroundColor Cyan

# 1. GET /
$rootResp = Invoke-WebRequest -Uri "$BaseUrl/" -Method GET -UseBasicParsing
if ($rootResp.StatusCode -ne 200) {
    throw "GET / returned $($rootResp.StatusCode), expected 200"
}
if ($rootResp.Content -notlike "Welcome to the Flask app! The current time is:*") {
    throw "Unexpected GET / body: $($rootResp.Content)"
}
Write-Host "[PASS] GET / -> 200: $($rootResp.Content)" -ForegroundColor Green

# 2. GET /healthz & /readyz
$health = Invoke-WebRequest -Uri "$BaseUrl/healthz" -Method GET -UseBasicParsing
$ready = Invoke-WebRequest -Uri "$BaseUrl/readyz" -Method GET -UseBasicParsing
if ($health.StatusCode -ne 200 -or $ready.StatusCode -ne 200) {
    throw "Health/Readiness check failed: health=$($health.StatusCode), ready=$($ready.StatusCode)"
}
Write-Host "[PASS] GET /healthz -> 200, GET /readyz -> 200" -ForegroundColor Green

# 3. POST /data
$testId = "smoke-" + [guid]::NewGuid().ToString("N").Substring(0, 8)
$payload = @{ sampleKey = "sampleValue"; testId = $testId } | ConvertTo-Json -Compress
$postResp = Invoke-WebRequest -Uri "$BaseUrl/data" -Method POST -ContentType "application/json" -Body $payload -UseBasicParsing
if ($postResp.StatusCode -ne 201) {
    throw "POST /data returned $($postResp.StatusCode), expected 201"
}
$postJson = $postResp.Content | ConvertFrom-Json
if ($postJson.status -ne "Data inserted") {
    throw "Unexpected POST /data response: $($postResp.Content)"
}
Write-Host "[PASS] POST /data -> 201: $($postResp.Content)" -ForegroundColor Green

# 4. GET /data
$getResp = Invoke-WebRequest -Uri "$BaseUrl/data" -Method GET -UseBasicParsing
if ($getResp.StatusCode -ne 200) {
    throw "GET /data returned $($getResp.StatusCode), expected 200"
}
$docs = $getResp.Content | ConvertFrom-Json
if ($docs -isnot [System.Array]) {
    $docs = @($docs)
}
$found = $docs | Where-Object { $_.testId -eq $testId }
if (-not $found) {
    throw "Inserted test document ($testId) was not found in GET /data response."
}
if ($null -ne $found._id) {
    throw "MongoDB internal _id field leaked in GET /data response!"
}
Write-Host "[PASS] GET /data -> 200 (found $testId, _id excluded)" -ForegroundColor Green
