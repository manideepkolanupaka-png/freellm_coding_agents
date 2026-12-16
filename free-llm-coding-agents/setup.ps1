<#
  setup.ps1 - point a coding agent at a FreeLLMAPI gateway on Windows.

  Written for Windows PowerShell 5.1: no newer syntax is used anywhere.
  No admin rights needed. Nothing here touches your provider keys; it only
  writes the agent's config.

  Examples:
    .\setup.ps1 -Agent codex  -Url http://127.0.0.1:31415 -ApiKey "PASTE-YOUR-KEY"
    .\setup.ps1 -Agent codex  -Url http://127.0.0.1:31415 -CacheDir D:\npm-cache
    .\setup.ps1 -Agent claude -Url http://127.0.0.1:31415
    .\setup.ps1 -Agent codex  -Url http://127.0.0.1:31415 -DryRun
#>

[CmdletBinding()]
param(
    # Which client to configure.
    [Parameter(Mandatory = $true)]
    [ValidateSet('claude', 'codex', 'cline')]
    [string]$Agent,

    # Root URL of your gateway. The desktop app is http://127.0.0.1:31415,
    # a self-hosted server is usually http://localhost:3001. Do not add /v1.
    [string]$Url = 'http://127.0.0.1:31415',

    # Where npm should keep its cache. Use this when C: is nearly full.
    [string]$CacheDir,

    # The unified key from the gateway dashboard. Optional when it is already
    # in the environment, in .codex\.env or in .claude\settings.json.
    [string]$ApiKey,

    # Only show what the generator would change, then stop.
    [switch]$DryRun,

    # Skip the generator. Useful when it already ran and you only want the
    # Codex catalog line and the gateway check.
    [switch]$SkipGenerator
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$script:KeySource = ''

function Step($text) { Write-Host ''; Write-Host "==> $text" -ForegroundColor Cyan }
function Ok($text) { Write-Host "    OK   $text" -ForegroundColor Green }
function Warn($text) { Write-Host "    WARN $text" -ForegroundColor Yellow }
function Fail($text) { Write-Host "    FAIL $text" -ForegroundColor Red }

function Get-FreeSpaceGb($folder) {
    $letter = $folder.Substring(0, 1)
    $drive = Get-PSDrive -Name $letter -ErrorAction SilentlyContinue
    if ($null -eq $drive) { return $null }
    return [math]::Round($drive.Free / 1GB, 1)
}

$CodexHome = $env:CODEX_HOME
if (-not $CodexHome) { $CodexHome = Join-Path $env:USERPROFILE '.codex' }
$ConfigPath = Join-Path $CodexHome 'config.toml'

# ---------------------------------------------------------------- 0. gateway URL

$Root = $Url.TrimEnd('/')
if ($Root.EndsWith('/v1')) {
    Warn "You passed a URL ending in /v1. Using $($Root.Substring(0, $Root.Length - 3)) instead, because the generator adds /v1 itself."
    $Root = $Root.Substring(0, $Root.Length - 3)
}
$ModelsUrl = "$Root/v1/models"

Step "Gateway: $Root"

# ---------------------------------------------------------------- 1. Node and npx

Step 'Checking Node and npx'

$node = Get-Command node -ErrorAction SilentlyContinue
$npx = Get-Command npx -ErrorAction SilentlyContinue

if ($null -eq $node -or $null -eq $npx) {
    Fail 'Node.js or npx is not on PATH, so nothing can be generated.'
    Write-Host ''
    Write-Host '    Install Node.js LTS, then close and reopen PowerShell:'
    Write-Host '        winget install OpenJS.NodeJS.LTS'
    Write-Host '    Or download it from https://nodejs.org/en/download'
    Write-Host ''
    exit 1
}

$nodeVersion = (& $node.Source --version) 2>&1
Ok "node $nodeVersion"

$major = 0
if ("$nodeVersion" -match 'v(\d+)') { $major = [int]$Matches[1] }
if ($major -lt 18) {
    Warn "Node $nodeVersion is old. npx freellmapi expects Node 18 or newer. Upgrade with: winget upgrade OpenJS.NodeJS.LTS"
}

# ---------------------------------------------------------------- 2. npm cache

Step 'npm cache'

if ($CacheDir) {
    if (-not (Test-Path -Path $CacheDir)) {
        New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null
        Ok "Created $CacheDir"
    }
    $env:npm_config_cache = $CacheDir
    Ok "This session uses cache $CacheDir"

    $free = Get-FreeSpaceGb $CacheDir
    if ($null -ne $free) { Ok ("{0} GB free on {1}:" -f $free, $CacheDir.Substring(0, 1)) }

    Write-Host '    To make that stick in future sessions, run this once:'
    Write-Host "        npm config set cache `"$CacheDir`""
}
else {
    $cFree = Get-FreeSpaceGb 'C:\'
    if ($null -ne $cFree) {
        Ok ("{0} GB free on C:" -f $cFree)
        if ($cFree -lt 3) {
            Warn 'C: is short on space. npx downloads packages into the npm cache on C: by default.'
            Warn 'Re-run with -CacheDir D:\npm-cache (or any folder with room) to keep it off C:.'
        }
    }
    Warn 'No -CacheDir given, so npm uses its default cache location.'
}

# ---------------------------------------------------------------- 3. the client itself

Step "Checking the $Agent client"

$clientHint = @{
    claude = @{ cmd = 'claude'; install = 'npm install -g @anthropic-ai/claude-code'; doc = 'https://docs.claude.com/en/docs/claude-code/setup' }
    codex  = @{ cmd = 'codex';  install = 'npm install -g @openai/codex';              doc = 'https://github.com/openai/codex' }
    cline  = @{ cmd = 'code';   install = 'Install the Cline extension in VS Code';     doc = 'https://cline.bot' }
}

$hint = $clientHint[$Agent]
$cmdName = $hint.cmd
$client = Get-Command $cmdName -ErrorAction SilentlyContinue
if ($null -eq $client) {
    Warn "$cmdName is not on PATH. The config will still be written, but you cannot run it yet."
    Write-Host "    Install it with: $($hint.install)"
    Write-Host "    Details: $($hint.doc)"
}
else {
    $clientVersion = (& $client.Source --version) 2>&1 | Select-Object -First 1
    Ok "$cmdName $clientVersion"
}

# ---------------------------------------------------------------- 4. the key

Step 'Finding the unified key'

$key = $ApiKey
if ($key) { $script:KeySource = 'the -ApiKey argument' }

if (-not $key -and $env:FREELLMAPI_API_KEY) {
    $key = $env:FREELLMAPI_API_KEY
    $script:KeySource = 'FREELLMAPI_API_KEY in this session'
}

if (-not $key) {
    $envFile = Join-Path $CodexHome '.env'
    if (Test-Path -Path $envFile) {
        $line = Get-Content -Path $envFile | Where-Object { $_ -like 'FREELLMAPI_API_KEY=*' } | Select-Object -First 1
        if ($line) {
            $key = ($line -replace 'FREELLMAPI_API_KEY=', '').Trim()
            $script:KeySource = $envFile
        }
    }
}

if (-not $key) {
    $claudeSettings = Join-Path $env:USERPROFILE '.claude\settings.json'
    if (Test-Path -Path $claudeSettings) {
        $text = [System.IO.File]::ReadAllText($claudeSettings)
        if ($text -match '"ANTHROPIC_AUTH_TOKEN"\s*:\s*"([^"]+)"') {
            $key = $Matches[1]
            $script:KeySource = $claudeSettings
        }
    }
}

if (-not $key) {
    $clineSettings = Join-Path $env:USERPROFILE '.cline\data\settings\providers.json'
    if (Test-Path -Path $clineSettings) {
        $text = [System.IO.File]::ReadAllText($clineSettings)
        if ($text -match '"apiKey"\s*:\s*"([^"]+)"') {
            $key = $Matches[1]
            $script:KeySource = $clineSettings
        }
    }
}

if ($key) {
    Ok "Key found in $($script:KeySource)"
}
else {
    Warn 'No key found in -ApiKey, $env:FREELLMAPI_API_KEY, .codex\.env, .claude\settings.json or .cline\providers.json.'
    Warn 'The generator needs it. Copy the unified key from the gateway dashboard and re-run with -ApiKey <key>.'
    if (-not $SkipGenerator) {
        Fail 'Stopping before the generator, because it cannot write a config without a key.'
        exit 1
    }
}

# ---------------------------------------------------------------- 5. generate config

if ($SkipGenerator) {
    Step 'Skipping the generator (-SkipGenerator)'
}
else {
    Step "Running: npx freellmapi setup-$Agent --url $Root"

    # The generator reads the key from this variable, so it never appears on
    # the command line or in your PowerShell history.
    if ($key) {
        if (-not $env:FREELLMAPI_API_KEY -or $script:KeySource -eq 'the -ApiKey argument') {
            $env:FREELLMAPI_API_KEY = $key
            Ok 'Passed the key to the generator through FREELLMAPI_API_KEY, not on the command line'
        }
    }

    $genArgs = @('--yes', 'freellmapi', "setup-$Agent", '--url', $Root)
    if ($DryRun) { $genArgs += '--dry-run' }

    if ($DryRun) { Write-Host '    (dry run: the generator prints a diff and writes nothing)' }

    & $npx.Source @genArgs
    if ($LASTEXITCODE -ne 0) {
        Fail "The generator exited with code $LASTEXITCODE. Nothing was written for this step."
        Write-Host '    If it said "No API key supplied", re-run with -ApiKey and your unified key in quotes.'
        Write-Host '    Otherwise check that the URL is right and that the gateway is running.'
        exit 1
    }
    Ok 'Generator finished'

    if ($DryRun) {
        Step 'Dry run complete'
        Write-Host '    Run the same command without -DryRun to write the config.'
        exit 0
    }
}

# ---------------------------------------------------------------- 6. Codex model catalog

if ($Agent -eq 'codex') {
    Step "Checking $ConfigPath for model_catalog_url"

    if (-not (Test-Path -Path $ConfigPath)) {
        Fail "No config.toml at $ConfigPath. The generator did not write it, so there is nothing to patch."
        Write-Host '    Re-run this script and read the generator output above for the reason.'
        exit 1
    }

    $raw = [System.IO.File]::ReadAllText($ConfigPath)

    if ($raw -match 'model_catalog_url') {
        Ok 'model_catalog_url is already set, leaving it alone'
    }
    else {
        $lines = @([System.IO.File]::ReadAllLines($ConfigPath))
        $blockStart = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i].Trim() -eq '[model_providers.freellmapi]') { $blockStart = $i; break }
        }

        if ($blockStart -lt 0) {
            Warn 'No [model_providers.freellmapi] section found, so the catalog line was not added.'
            Warn 'Run the generator first, then run this script again.'
        }
        else {
            # Put the line inside the freellmapi block, just before the block's end
            # marker or the next table header, so it stays under the right table.
            $insertAt = -1
            for ($j = $blockStart + 1; $j -lt $lines.Count; $j++) {
                $trimmed = $lines[$j].Trim()
                if ($trimmed.StartsWith('[') -or $trimmed -eq '# freellmapi:end') { $insertAt = $j; break }
            }
            if ($insertAt -lt 0) { $insertAt = $lines.Count }

            $catalogLine = "model_catalog_url = `"$Root/v1/codex/models`""
            $newLines = New-Object System.Collections.Generic.List[string]
            for ($k = 0; $k -lt $lines.Count; $k++) {
                if ($k -eq $insertAt) { $newLines.Add($catalogLine) }
                $newLines.Add($lines[$k])
            }
            if ($insertAt -ge $lines.Count) { $newLines.Add($catalogLine) }

            $backup = "$ConfigPath.bak-" + (Get-Date -Format 'yyyyMMdd-HHmmss')
            Copy-Item -Path $ConfigPath -Destination $backup -Force
            Ok "Backup written to $backup"

            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllLines($ConfigPath, $newLines.ToArray(), $utf8NoBom)
            Ok "Added: $catalogLine"
            Write-Host '    This stops the "Model metadata for auto not found" warning.'
        }
    }
}

# ---------------------------------------------------------------- 7. verify the gateway

Step "Calling $ModelsUrl"

if (-not $key) {
    Warn 'Skipping the check, there is no key to send.'
    Step 'Setup finished with one step unverified'
    exit 0
}

$ids = @()
try {
    $response = Invoke-RestMethod -Uri $ModelsUrl -Headers @{ Authorization = "Bearer $key" } -Method Get -TimeoutSec 20
    $ids = @($response.data | ForEach-Object { $_.id })
}
catch {
    $status = $null
    if ($null -ne $_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }

    if ($status -eq 401) {
        Fail 'The gateway answered 401 Invalid API key.'
        Write-Host '    The key in your config is not the unified key this gateway knows.'
        Write-Host '    Copy the unified key again from the dashboard, then re-run with -ApiKey <key>.'
    }
    elseif ($status -eq 404) {
        Fail "The gateway answered 404 for $ModelsUrl."
        Write-Host '    The port is probably right but the path is not. Check that -Url is the gateway root.'
    }
    elseif ($null -ne $status) {
        Fail "The gateway answered HTTP $status."
        Write-Host "    Full message: $($_.Exception.Message)"
    }
    else {
        Fail "Could not reach $ModelsUrl"
        Write-Host '    Nothing is listening there. Start FreeLLMAPI (desktop app or server) first.'
        Write-Host "    Message: $($_.Exception.Message)"
    }
    Step 'Setup finished with the gateway check failing'
    exit 1
}

Ok "The gateway serves $($ids.Count) model ids"
Write-Host ''
$show = $ids | Select-Object -First 15
foreach ($id in $show) { Write-Host "    $id" }
if ($ids.Count -gt 15) { Write-Host "    ... and $($ids.Count - 15) more. Run .\verify.ps1 to see them all." }

# ---------------------------------------------------------------- 8. what to run next

Step 'Next'

switch ($Agent) {
    'codex' {
        Write-Host '    Run: codex'
        Write-Host '    Leave the model on auto, or pick an id from the list above with /model.'
    }
    'claude' {
        Write-Host '    Run: claude'
        Write-Host '    Then use /model inside Claude Code to pick an id from the list above.'
    }
    'cline' {
        Write-Host '    Open VS Code, open the Cline panel, and pick the FreeLLMAPI provider it was given.'
        Write-Host '    The model list comes from the gateway, same ids as above.'
    }
}

Write-Host ''
Write-Host '    The id a client shows you is a label. To see what really answered a request,'
Write-Host '    read the gateway logs, not the client window.'
