param(
    [Parameter(Mandatory)][ValidateSet('Stop', 'Install', 'Remove')][string]$Action,
    [Parameter(Mandatory)][string]$InstallRoot
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# The installer uses inbox Windows PowerShell 5.1. A pwsh/CI parent can export its
# PowerShell 7 module path, which causes incompatible Security type data to autoload.
# Use only the inbox modules, also avoiding same-named modules in a user's profile.
$env:PSModulePath = Join-Path $PSHOME 'Modules'
Start-Transcript -Path (Join-Path $env:TEMP "KinwallPoC-$Action.log") -Append | Out-Null
$serviceName = 'KinwallPoC'
$exe = Join-Path $InstallRoot 'Service\Kinwall.Service.exe'
$expected = '"' + $exe + '"'
function Invoke-ServiceControl([string[]]$Arguments) {
    & "$env:SystemRoot\System32\sc.exe" @Arguments
    if ($LASTEXITCODE -ne 0) { throw "sc.exe failed ($LASTEXITCODE): $Arguments" }
}
$existing = Get-CimInstance Win32_Service -Filter "Name='$serviceName'"
if ($existing -and $existing.PathName -ne $expected) { throw 'Service name already belongs to another installation; refusing to change it.' }
if ($existing -and $existing.State -ne 'Stopped') {
    Stop-Service $serviceName
    (Get-Service $serviceName).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(15))
}
# Agents exit cooperatively when the service stops/generation changes. Never kill them.
$deadline = [DateTime]::UtcNow.AddSeconds(10)
do {
    $agents = @(Get-Process -Name 'Kinwall.Agent' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $InstallRoot 'Agent\Kinwall.Agent.exe') })
    if ($agents.Count -eq 0) { break }
    Start-Sleep -Milliseconds 200
} while ([DateTime]::UtcNow -lt $deadline)
if ($agents.Count -gt 0) { throw 'Close Preview or wait for the session agents to exit before updating/removing this PoC.' }
if ($Action -eq 'Stop') { exit 0 }
if ($Action -eq 'Remove') {
    if ($existing) { Invoke-ServiceControl @('delete', $serviceName) }
    exit 0
}

function ProtectDirectory([string]$Path) {
    if (!(Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path | Out-Null }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Reparse directory refused: $Path" }
    $acl = Get-Acl -LiteralPath $Path
    $owner = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($owner -notin @('S-1-5-18', 'S-1-5-32-544') -and $owner -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) {
        throw "Untrusted directory owner: $Path"
    }
    # Program Files payload and ProgramData service diagnostics are never child-writable.
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($rule in @($acl.Access)) { $acl.RemoveAccessRuleSpecific($rule) }
    foreach ($entry in @(@('S-1-5-18', 'FullControl'), @('S-1-5-32-544', 'FullControl'), @('S-1-5-32-545', 'ReadAndExecute'))) {
        $rule = [Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($entry[0]), [Security.AccessControl.FileSystemRights]$entry[1], 'ContainerInherit,ObjectInherit', 'None', 'Allow')
        $acl.AddAccessRule($rule)
    }
    Set-Acl -LiteralPath $Path -AclObject $acl
}
ProtectDirectory $InstallRoot
ProtectDirectory (Join-Path $env:ProgramData 'KinwallPoC')
if (!$existing) {
    # New-Service preserves the quoted binary path without legacy native-argument escaping.
    # Its documented default service account is LocalSystem; CI asserts the installed identity.
    New-Service -Name $serviceName -BinaryPathName $expected -StartupType Automatic -DisplayName 'Kinwall Free time (proof of concept)' | Out-Null
}
Invoke-ServiceControl @('failure', $serviceName, 'reset=', '60', 'actions=', 'restart/1000/restart/1000/restart/5000')
# SYSTEM/admin can manage; authenticated users can query, never stop/configure/delete.
Invoke-ServiceControl @('sdset', $serviceName, 'D:(A;;GA;;;SY)(A;;GA;;;BA)(A;;CCLCSWLORC;;;AU)')
Start-Service $serviceName
(Get-Service $serviceName).WaitForStatus('Running', [TimeSpan]::FromSeconds(15))
