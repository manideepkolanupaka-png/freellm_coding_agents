<#
  verify.ps1 - check a FreeLLMAPI gateway and see which models you can actually use.

  Reads the key from -ApiKey, then $env:FREELLMAPI_API_KEY, then .codex\.env,
  .claude\settings.json, or the Cline provider file. Calls /v1/models and prints
  what comes back.

  Examples:
    .\verify.ps1
    .\verify.ps1 -Url http://localhost:3001
    .\verify.ps1 -Url http://127.0.0.1:31415 -ApiKey "PASTE-YOUR-KEY"
    .\verify.ps1 -All
#>

[CmdletBinding()]
param(
    # Root URL of the gateway. Do not add /v1.
    [string]$Url = 'http://127.0.0.1:31415',

    # The unified key from the gateway dashboard.
    [string]$ApiKey,

    # Print every model id, not just the coding ones.
    [switch]$All
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Root = $Url.TrimEnd('/')
if ($Root.EndsWith('/v1')) { $Root = $Root.Substring(0, $Root.Length - 3) }
$ModelsUrl = "$Root/v1/models"
$CatalogUrl = "$Root/v1/codex/models"

function Ok($text) { Write-Host "OK   $text" -ForegroundColor Green }
function Bad($text) { Write-Host "FAIL $text" -ForegroundColor Red }
function Info($text) { Write-Host "     $text" }

Write-Host ''
Write-Host "Gateway: $Root" -ForegroundColor Cyan

# ---------------------------------------------------------------- find the key

$key = $ApiKey
$keySource = 'argument'

if (-not $key) { $key = $env:FREELLMAPI_API_KEY; $keySource = 'FREELLMAPI_API_KEY in this session' }

if (-not $key) {
    $envFile = Join-Path $env:USERPROFILE '.codex\.env'
    if (Test-Path -Path $envFile) {
        $line = Get-Content -Path $envFile | Where-Object { $_ -like 'FREELLMAPI_API_KEY=*' } | Select-Object -First 1
        if ($line) {
            $key = ($line -replace 'FREELLMAPI_API_KEY=', '').Trim()
            $keySource = $envFile
        }
    }
}

if (-not $key) {
    $settings = Join-Path $env:USERPROFILE '.claude\settings.json'
    if (Test-Path -Path $settings) {
        $text = [System.IO.File]::ReadAllText($settings)
        if ($text -match '"ANTHROPIC_AUTH_TOKEN"\s*:\s*"([^"]+)"') {
            $key = $Matches[1]
            $keySource = $settings
        }
    }
}

if (-not $key) {
    $clineSettings = Join-Path $env:USERPROFILE '.cline\data\settings\providers.json'
    if (Test-Path -Path $clineSettings) {
        $text = [System.IO.File]::ReadAllText($clineSettings)
        if ($text -match '"apiKey"\s*:\s*"([^"]+)"') {
            $key = $Matches[1]
            $keySource = $clineSettings
        }
    }
}

if (-not $key) {
    Bad 'No key found.'
    Info 'Looked in -ApiKey, $env:FREELLMAPI_API_KEY, .codex\.env, .claude\settings.json and .cline\providers.json.'
    Info 'Copy the unified key from the gateway dashboard and run: .\verify.ps1 -ApiKey <key>'
    exit 1
}

Info "Key source: $keySource"
if ($key.Length -gt 12) { Info "Key looks like: $($key.Substring(0, 8))...$($key.Substring($key.Length - 4))" }

# ---------------------------------------------------------------- call /v1/models

Write-Host ''
Write-Host "Calling $ModelsUrl" -ForegroundColor Cyan

$ids = @()
try {
    $response = Invoke-RestMethod -Uri $ModelsUrl -Headers @{ Authorization = "Bearer $key" } -Method Get -TimeoutSec 20
    $ids = @($response.data | ForEach-Object { $_.id })
}
catch {
    $status = $null
    if ($null -ne $_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }

    if ($status -eq 401) {
        Bad 'The gateway answered 401 Invalid API key.'
        Info 'That means it is running and reachable, but the key is not one it knows.'
        Info 'Grab the unified key again from the dashboard. Do not use a provider key here.'
    }
    elseif ($status -eq 403) {
        Bad 'The gateway answered 403. The key is recognised but not allowed to list models.'
        Info 'Check the key page in the dashboard.'
    }
    elseif ($status -eq 404) {
        Bad "The gateway answered 404. $ModelsUrl is not a route on it."
        Info 'Check the port. Desktop app is 31415, a self-hosted server is usually 3001.'
    }
    elseif ($null -ne $status) {
        Bad "The gateway answered HTTP $status."
        Info "Message: $($_.Exception.Message)"
    }
    else {
        Bad "Nothing answered at $ModelsUrl"
        Info 'FreeLLMAPI is probably not running. Start the desktop app or the server, then try again.'
        Info "Message: $($_.Exception.Message)"
    }
    exit 1
}

Ok "The gateway serves $($ids.Count) model ids"

# ---------------------------------------------------------------- what is useful

$groups = [ordered]@{
    'Strong for real coding work' = @(
        'claude-opus-4-5', 'claude-sonnet-4-5', 'glm-5', 'qwen3-coder-plus',
        'qwen3-coder-480b-a35b-instruct', 'kimi-k3-nvidia-direct', 'devstral-2', 'mistral-code'
    )
    'Solid and fast, good for small edits' = @(
        'claude-haiku-4-5', 'glm-5-turbo', 'qwen3-coder', 'minimax-m2.5',
        'gpt-oss-120b', 'deepseek-v4-flash-thinking', 'gemini-3.8-flash'
    )
    'Sees images, use for screenshots and UI work' = @(
        'claude-sonnet-4-5', 'gemini-3.8-flash', 'qwen-3-vl-235b-a22b-instruct', 'command-a-vision'
    )
}

Write-Host ''
foreach ($groupName in $groups.Keys) {
    Write-Host $groupName -ForegroundColor Cyan
    foreach ($candidate in $groups[$groupName]) {
        if ($ids -contains $candidate) { Write-Host "  [x] $candidate" -ForegroundColor Green }
        else { Write-Host "  [ ] $candidate" }
    }
    Write-Host ''
}

$found = 0
foreach ($groupName in $groups.Keys) {
    foreach ($candidate in $groups[$groupName]) { if ($ids -contains $candidate) { $found++ } }
}
Write-Host "You have $found of these ids on your gateway right now." -ForegroundColor Cyan
Info '[ ] does not mean the model is missing. Ids differ per gateway and per provider key.'
Info 'Any id in the full list works in the client even when it is not in the groups above.'

if ($All) {
    Write-Host ''
    Write-Host 'All ids:' -ForegroundColor Cyan
    foreach ($id in ($ids | Sort-Object)) { Write-Host "  $id" }
}
else {
    Info 'Run .\verify.ps1 -All to print every id.'
}

# ---------------------------------------------------------------- codex catalog

Write-Host ''
Write-Host 'Codex model catalog' -ForegroundColor Cyan
try {
    $catalog = Invoke-RestMethod -Uri $CatalogUrl -Headers @{ Authorization = "Bearer $key" } -Method Get -TimeoutSec 15
    Ok "$CatalogUrl answers, so model_catalog_url will work for Codex."
}
catch {
    $status = $null
    if ($null -ne $_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
    if ($status -eq 404) {
        Info "$CatalogUrl returns 404 on this gateway version."
        Info 'Codex will still work, it just prints "Model metadata for auto not found" on startup.'
    }
    elseif ($status -eq 401) {
        Info 'The catalog endpoint rejected the key, same reason as above.'
    }
    else {
        Info "Could not check the catalog endpoint: $($_.Exception.Message)"
    }
}

Write-Host ''
Write-Host 'Remember: the model name a client shows you is a label it was configured with.' -ForegroundColor Yellow
Write-Host 'A free gateway proxies requests to whatever provider answered. Read the gateway' -ForegroundColor Yellow
Write-Host 'logs to see the model that really served a request.' -ForegroundColor Yellow
Write-Host ''
