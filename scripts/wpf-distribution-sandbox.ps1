# Windows PowerShell 5.1 compatible for Windows Sandbox.
$ErrorActionPreference = 'Stop'
if ($env:USERNAME -ne 'WDAGUtilityAccount') { throw 'Run this script in Windows Sandbox.' }
$output = 'C:\UwscDistributionOutput'
$work = Join-Path $env:TEMP 'UWSCSharp distribution'
. (Join-Path $PSScriptRoot 'wpf-distribution-smoke.ps1')

try {
    $desktopRuntime = Join-Path $env:ProgramFiles 'dotnet\shared\Microsoft.WindowsDesktop.App'
    if (Test-Path -LiteralPath $desktopRuntime) { throw 'Windows Desktop Runtime is already installed.' }
    New-Item -ItemType Directory -Path $work | Out-Null
    $zip = Join-Path $work 'ZIP'
    Expand-Archive -LiteralPath (Join-Path $PSScriptRoot 'distribution.zip') -DestinationPath $zip
    $wpfName = 'UWSCSharp.Wpf.exe'
    $associationName = 'UWSCSharp.Association.exe'
    $zipWpf = Join-Path $zip $wpfName
    $zipResult = [ordered]@{
        window = Test-WpfNormalStartup $zipWpf
        script_exit = Test-WpfDistributionScript $zipWpf $work
        association_exit = Test-WpfDistributionScript (Join-Path $zip $associationName) $work
    }
    $diagnosticReceipt = Join-Path $work 'diagnostics.json'
    $zipResult.diagnostic_exit = Invoke-WpfDistributionProcess $zipWpf $work ('--verify-runtime "{0}"' -f $diagnosticReceipt)
    if ($zipResult.diagnostic_exit -eq 0 -or (Test-Path -LiteralPath $diagnosticReceipt)) {
        throw 'The distribution EXE ran the old verification command.'
    }

    $setup = Join-Path $work 'setup.exe'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'setup.exe') -Destination $setup
    $installLog = Join-Path $work 'install.log'
    $uninstallLog = Join-Path $work 'uninstall.log'
    $install = Join-Path $env:LOCALAPPDATA 'Programs\UWSCSharp'
    # Windows Installer's policy check can take about two minutes in Sandbox.
    $installerTimeout = 300
    $installed = $false
    $installerResult = [ordered]@{}
    try {
        $installerResult.install_exit = Invoke-WpfDistributionProcess $setup $work ('/quiet /norestart /log "{0}"' -f $installLog) -TimeoutSeconds $installerTimeout
        if ($installerResult.install_exit -ne 0) {
            throw "Setup failed with exit $($installerResult.install_exit)."
        }
        $installed = $true
        foreach ($file in Get-ChildItem -LiteralPath $zip -Recurse -File) {
            $relative = $file.FullName.Substring($zip.Length + 1)
            if ((Get-FileHash -LiteralPath (Join-Path $install $relative)).Hash -cne
                (Get-FileHash -LiteralPath $file.FullName).Hash) {
                throw "The installed file differs from the ZIP: $relative"
            }
        }
        $installedWpf = Join-Path $install $wpfName
        $shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'UWSCSharp\UWSC# WPF Preview.lnk'
        if (!(Test-Path -LiteralPath $shortcut -PathType Leaf)) { throw 'The Start menu shortcut is missing.' }
        $shell = New-Object -ComObject WScript.Shell
        $link = $shell.CreateShortcut($shortcut)
        if ($link.TargetPath -ne $installedWpf) { throw "Unexpected shortcut target: $($link.TargetPath)" }
        $installerResult.window = Test-WpfNormalStartup $link.TargetPath
        $installerResult.script_exit = Test-WpfDistributionScript $installedWpf $work
        $installerResult.association_exit = Test-WpfDistributionScript (Join-Path $install $associationName) $work
    }
    finally {
        if ($installed) {
            $installerResult.uninstall_exit = Invoke-WpfDistributionProcess $setup $work ('/uninstall /quiet /norestart /log "{0}"' -f $uninstallLog) -TimeoutSeconds $installerTimeout
        }
        Get-ChildItem -LiteralPath $work -Filter '*.log' -File | Copy-Item -Destination $output
    }
    if ($installerResult.uninstall_exit -ne 0 -or (Test-Path -LiteralPath $installedWpf) -or
        (Test-Path -LiteralPath (Join-Path $install $associationName))) {
        throw "Uninstall failed with exit $($installerResult.uninstall_exit) or left executables behind."
    }

    [ordered]@{
        result = 'PASS'
        windows_build = [Environment]::OSVersion.Version.Build
        wpf_sha256 = (Get-FileHash -LiteralPath $zipWpf).Hash
        zip = $zipResult
        installer = $installerResult
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $output 'result.json.tmp') -Encoding UTF8
    Move-Item -LiteralPath (Join-Path $output 'result.json.tmp') -Destination (Join-Path $output 'result.json')
}
catch {
    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = (Get-Date).AddMinutes(-15) } -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -in @('.NET Runtime', 'Application Error', 'Windows Error Reporting') } |
        Format-List TimeCreated, ProviderName, Message |
        Out-File -LiteralPath (Join-Path $output 'application-events.txt') -Width 200
    $_ | Out-String | Set-Content -LiteralPath (Join-Path $output 'error.txt') -Encoding UTF8
    exit 1
}
