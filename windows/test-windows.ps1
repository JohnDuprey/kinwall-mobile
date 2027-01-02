$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
& "$PSScriptRoot/test-acls.ps1"
$env:KINWALL_TEST_STANDARD = 'KinwallPoCStandard'
$env:KINWALL_TEST_ADMIN = 'KinwallPoCAdmin'
$env:KINWALL_TEST_PASSWORD = 'K!nwall' + [Guid]::NewGuid().ToString('N') + '9a'
$password = ConvertTo-SecureString $env:KINWALL_TEST_PASSWORD -AsPlainText -Force
try {
    New-LocalUser $env:KINWALL_TEST_STANDARD -Password $password | Out-Null
    New-LocalUser $env:KINWALL_TEST_ADMIN -Password $password | Out-Null
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $env:KINWALL_TEST_STANDARD
    Add-LocalGroupMember -SID 'S-1-5-32-544' -Member $env:KINWALL_TEST_ADMIN
    dotnet test "$PSScriptRoot/Tests.Windows/Kinwall.Tests.Windows.csproj" -c Release -p:RestoreLockedMode=true --logger 'trx;LogFileName=accounts.trx' --results-directory "$PSScriptRoot/out/win-x64/tests"
    if ($LASTEXITCODE -ne 0) { throw 'Windows account token tests failed' }
} finally {
    Remove-LocalUser $env:KINWALL_TEST_STANDARD -ErrorAction SilentlyContinue
    Remove-LocalUser $env:KINWALL_TEST_ADMIN -ErrorAction SilentlyContinue
    Remove-Item Env:KINWALL_TEST_PASSWORD
}
