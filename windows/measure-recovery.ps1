param([ValidateRange(1, 20)][int]$Trials = 5)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# Run as the standard test user. This intentionally ends only this helper's own agent.
$expected = Join-Path $env:ProgramFiles 'KinwallPoC/Agent/Kinwall.Agent.exe'
$directory = Join-Path $env:LOCALAPPDATA 'KinwallPoC'
$session = (Get-Process -Id $PID).SessionId
$results = @()
for ($trial = 1; $trial -le $Trials; $trial++) {
    $agents = @(Get-Process -Name 'Kinwall.Agent' | Where-Object { $_.SessionId -eq $session -and $_.Path -eq $expected })
    if ($agents.Count -ne 1) { throw 'Close Preview first; expected exactly one installed agent in this session.' }
    $previous = $agents[0].Id
    $started = [DateTimeOffset]::UtcNow
    $clock = [Diagnostics.Stopwatch]::StartNew()
    Stop-Process -Id $previous -ErrorAction Stop
    $ready = $null
    while ($clock.Elapsed.TotalSeconds -lt 15) {
        foreach ($file in @(Get-ChildItem "$directory/agent-*.jsonl" | Where-Object LastWriteTimeUtc -ge $started.UtcDateTime)) {
            foreach ($line in @(Get-Content $file)) {
                try { $entry = $line | ConvertFrom-Json } catch { continue }
                if ($entry.kind -eq 'agent-ready' -and $entry.pid -ne $previous -and [DateTimeOffset]$entry.utc -ge $started) { $ready = $entry; break }
            }
            if ($ready) { break }
        }
        if ($ready) { break }
        Start-Sleep -Milliseconds 50
    }
    $elapsed = if ($ready) { ([DateTimeOffset]$ready.utc - $started).TotalMilliseconds } else { $null }
    $result = [pscustomobject]@{ trial = $trial; previousPid = $previous; newPid = if ($ready) { $ready.pid } else { $null }; recoveryMs = $elapsed; targetMet = $null -ne $elapsed -and $elapsed -le 5000; observedUtc = $started }
    $results += $result
    $result | Format-List
    if (!$ready) { break }
    Start-Sleep -Milliseconds 500
}
$path = Join-Path $directory ('recovery-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '.json')
$results | ConvertTo-Json -AsArray | Set-Content $path
Write-Host "Saved $path. Also record the visible shield gap; agent-ready is not a pixel guarantee."
