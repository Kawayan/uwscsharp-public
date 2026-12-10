# Windows PowerShell 5.1 compatible for Windows Sandbox.
function Invoke-WpfDistributionProcess {
    param(
        [Parameter(Mandatory)][string]$Executable,
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [string]$Arguments,
        [int]$TimeoutSeconds = 60
    )

    $start = [Diagnostics.ProcessStartInfo]::new($Executable, $Arguments)
    $start.WorkingDirectory = $WorkingDirectory
    $start.UseShellExecute = $false
    $process = [Diagnostics.Process]::Start($start)
    try {
        if (!$process.WaitForExit($TimeoutSeconds * 1000)) {
            throw "Timed out waiting for $Executable."
        }
        $process.ExitCode
    }
    finally {
        if (!$process.HasExited) { $process.Kill() }
        $process.Dispose()
    }
}

function Test-WpfNormalStartup {
    param([Parameter(Mandatory)][string]$Executable)

    $process = Start-Process -FilePath $Executable -WorkingDirectory (Split-Path $Executable) -PassThru
    try {
        if (!$process.WaitForInputIdle(30000)) {
            throw "The application did not become idle: $Executable"
        }
        $timer = [Diagnostics.Stopwatch]::StartNew()
        do {
            $process.Refresh()
            if ($process.HasExited) {
                throw "The application exited during startup: $Executable (exit $($process.ExitCode))"
            }
            if ($process.MainWindowHandle -ne 0 -and $process.Responding) { break }
            Start-Sleep -Milliseconds 100
        } while ($timer.Elapsed.TotalSeconds -lt 30)

        if ($process.MainWindowHandle -eq 0 -or !$process.Responding) {
            throw "No responsive main window: $Executable"
        }
        $title = $process.MainWindowTitle
        if (!$process.CloseMainWindow() -or !$process.WaitForExit(15000) -or $process.ExitCode -ne 0) {
            throw "The application did not close normally: $Executable"
        }
        $title
    }
    finally {
        if (!$process.HasExited) { $process.Kill() }
        $process.Dispose()
    }
}

function Test-WpfDistributionScript {
    param(
        [Parameter(Mandatory)][string]$Executable,
        [Parameter(Mandatory)][string]$WorkDirectory
    )

    $script = Join-Path $WorkDirectory 'distribution probe.uws'
    $receipt = Join-Path $WorkDirectory 'script result.txt'
    if (Test-Path -LiteralPath $receipt) { Remove-Item -LiteralPath $receipt }
    @'
DIM id=FOPEN(PARAM_STR[0],F_WRITE8)
FPUT(id,PARAM_STR[1])
FCLOSE(id)
'@ | Set-Content -LiteralPath $script -Encoding ascii

    $token = [guid]::NewGuid().ToString('N')
    $arguments = '"{0}" "{1}" "{2}"' -f $script, $receipt, $token
    $exitCode = Invoke-WpfDistributionProcess $Executable $WorkDirectory $arguments
    if ($exitCode -ne 0 -or !(Test-Path -LiteralPath $receipt -PathType Leaf) -or
        (Get-Content -LiteralPath $receipt -Raw -Encoding UTF8).Trim() -cne $token) {
        throw "The .uws script did not write the expected result: $Executable (exit $exitCode)"
    }
    $exitCode
}
