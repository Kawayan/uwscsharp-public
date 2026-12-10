#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Zip,
    [Parameter(Mandatory)][string]$Setup
)

$ErrorActionPreference = 'Stop'
$wsb = (Get-Command wsb -CommandType Application).Source
$id = [guid]::NewGuid().ToString()
$work = Join-Path $PSScriptRoot "../artifacts/wpf-distribution-tests/$id"
$inputDir = (New-Item -ItemType Directory -Path (Join-Path $work 'input') -Force).FullName
$output = (New-Item -ItemType Directory -Path (Join-Path $work 'output')).FullName
Write-Host "Windows Sandbox test results: $output"
Copy-Item -LiteralPath $Zip -Destination (Join-Path $inputDir 'distribution.zip')
Copy-Item -LiteralPath $Setup -Destination (Join-Path $inputDir 'setup.exe')
foreach ($name in @('wpf-distribution-sandbox.ps1', 'wpf-distribution-smoke.ps1')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $inputDir
}

$inputXml = [Security.SecurityElement]::Escape($inputDir)
$outputXml = [Security.SecurityElement]::Escape($output)
$configuration = @"
<Configuration>
  <Networking>Disable</Networking>
  <ClipboardRedirection>Disable</ClipboardRedirection>
  <MappedFolders>
    <MappedFolder><HostFolder>$inputXml</HostFolder><SandboxFolder>C:\UwscDistributionInput</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder>
    <MappedFolder><HostFolder>$outputXml</HostFolder><SandboxFolder>C:\UwscDistributionOutput</SandboxFolder><ReadOnly>false</ReadOnly></MappedFolder>
  </MappedFolders>
  <LogonCommand><Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\UwscDistributionInput\wpf-distribution-sandbox.ps1</Command></LogonCommand>
</Configuration>
"@

$started = $false
try {
    & $wsb start --id $id --config $configuration --raw
    if ($LASTEXITCODE -ne 0) { throw 'Windows Sandbox could not start.' }
    $started = $true
    & $wsb connect --id $id --raw
    if ($LASTEXITCODE -ne 0) { throw 'Windows Sandbox could not connect.' }

    $result = Join-Path $output 'result.json'
    $guestError = Join-Path $output 'error.txt'
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (!(Test-Path -LiteralPath $result)) {
        if (Test-Path -LiteralPath $guestError) { throw (Get-Content -LiteralPath $guestError -Raw) }
        if ($timer.Elapsed.TotalMinutes -ge 12) { throw "Windows Sandbox timed out. Logs: $output" }
        Start-Sleep -Milliseconds 500
    }
    Get-Content -LiteralPath $result -Raw
}
finally {
    if ($started) {
        & $wsb stop --id $id --raw
        if ($LASTEXITCODE -ne 0) { Write-Warning "Could not stop Windows Sandbox $id." }
    }
}
