param([ValidateSet('win-x64', 'win-arm64')][string]$Rid = 'win-x64', [switch]$Install)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$out = Join-Path $PSScriptRoot "out/$Rid"
foreach ($project in @('Service', 'Agent')) {
    $exe = Join-Path $out "payload/$project/Kinwall.$project.exe"
    $bytes = [IO.File]::ReadAllBytes($exe)
    $pe = [BitConverter]::ToInt32($bytes, 0x3c)
    $machine = [BitConverter]::ToUInt16($bytes, $pe + 4)
    $expected = if ($Rid -eq 'win-arm64') { 0xaa64 } else { 0x8664 }
    if ($machine -ne $expected) { throw "Wrong PE machine for $exe" }
    if ((Get-AuthenticodeSignature $exe).Status -ne 'NotSigned') { throw "Expected unsigned app: $exe" }
}
if (!$Install) { return }
if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString() -ne 'X64' -or $Rid -ne 'win-x64') { throw 'Native x64 smoke install only; test ARM64 natively in VM' }
$installer = (Get-Item "$out/Kinwall-*-unsigned.exe").FullName
$root = Join-Path $env:ProgramFiles 'KinwallPoC'
function RunInstaller([string]$File, [string[]]$Arguments) {
    $process = Start-Process -FilePath $File -ArgumentList $Arguments -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw "Installer exit $($process.ExitCode)" }
}
try {
    RunInstaller $installer @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$out/install.log")
    $service = Get-CimInstance Win32_Service -Filter "Name='KinwallPoC'"
    if (!$service) { throw 'Installer did not create KinwallPoC service' }
    if ($service.StartName -ne 'LocalSystem' -or $service.State -ne 'Running' -or $service.StartMode -ne 'Auto') { throw 'Incorrect service configuration' }
    if ($service.PathName -ne ('"' + (Join-Path $root 'Service/Kinwall.Service.exe') + '"')) { throw 'Unquoted/wrong service path' }
    $config = 'HKLM:\SOFTWARE\Kinwall\FreeTimePoC'
    if ((Get-ItemPropertyValue $config ServerUrl) -ne 'https://app.kinwall.family') { throw 'Missing default HTTPS PoC server' }
    $configAcl = Get-Acl $config
    $configAcl | Format-List | Out-File "$out/server-config-acl.txt"
    $writeRights = [Security.AccessControl.RegistryRights]::SetValue -bor [Security.AccessControl.RegistryRights]::CreateSubKey -bor [Security.AccessControl.RegistryRights]::Delete -bor [Security.AccessControl.RegistryRights]::ChangePermissions -bor [Security.AccessControl.RegistryRights]::TakeOwnership
    foreach ($rule in $configAcl.Access) {
        $sid = $rule.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value
        if ($sid -in @('S-1-1-0', 'S-1-5-11', 'S-1-5-32-545') -and $rule.AccessControlType -eq 'Allow' -and ($rule.RegistryRights -band $writeRights)) { throw 'Unprivileged users can change server configuration' }
    }
    & "$env:SystemRoot/System32/sc.exe" sdshow KinwallPoC | Set-Content "$out/service-dacl.txt"
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect service DACL' }
    & "$env:SystemRoot/System32/sc.exe" qfailure KinwallPoC | Set-Content "$out/service-recovery.txt"
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect service recovery' }
    foreach ($path in @($root, (Join-Path $env:ProgramData 'KinwallPoC'))) {
        $acl = Get-Acl $path
        if (!$acl.AreAccessRulesProtected) { throw "Unprotected ACL: $path" }
        $userRule = @($acl.Access | Where-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value -eq 'S-1-5-32-545' })
        if ($userRule.Count -ne 1 -or $userRule[0].FileSystemRights -band [Security.AccessControl.FileSystemRights]::Write) { throw "Users can write: $path" }
        $acl | Format-List | Out-File "$out/installed-acls.txt" -Append
    }
    # WPF render smoke: native x64 only. This is not proof of interactive enforcement.
    $preview = Start-Process (Join-Path $root 'Agent/Kinwall.Agent.exe') -ArgumentList @('--preview', '--render', "`"$out/preview.png`"") -PassThru
    if (!$preview.WaitForExit(20000)) { throw 'Preview render did not finish; no forced termination' }
    if ($preview.ExitCode -ne 0 -or !(Test-Path "$out/preview.png")) { throw 'Preview render failed' }
    Set-ItemProperty $config ServerUrl 'https://kinwall.example/poc'
    RunInstaller $installer @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$out/upgrade.log")
    if ((Get-ItemPropertyValue $config ServerUrl) -ne 'https://kinwall.example/poc') { throw 'Upgrade overwrote configured PoC server' }
    if ((Get-Service KinwallPoC).Status -ne 'Running') { throw 'Service did not survive reinstall' }
} finally {
    Get-ChildItem "$env:TEMP/KinwallPoC-*.log" -ErrorAction SilentlyContinue | Copy-Item -Destination $out
    if (Test-Path "$root/unins000.exe") {
        RunInstaller "$root/unins000.exe" @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$out/uninstall.log")
    }
    if (Test-Path "$env:ProgramData/KinwallPoC/service.jsonl") { Copy-Item "$env:ProgramData/KinwallPoC/service.jsonl" "$out/service.jsonl" }
}
if (Get-Service KinwallPoC -ErrorAction SilentlyContinue) { throw 'Service remained after uninstall' }
if (Test-Path 'HKLM:\SOFTWARE\Kinwall\FreeTimePoC') { throw 'PoC server configuration remained after uninstall' }
'Native x64 install, reinstall, service configuration/ACL and uninstall checks passed.' | Set-Content "$out/install-result.txt"
