param([ValidateSet('win-x64', 'win-arm64')][string]$Rid = 'win-x64')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Push-Location $PSScriptRoot
try {
    dotnet test Tests/Kinwall.Tests.csproj -c Release -p:RestoreLockedMode=true --logger 'trx;LogFileName=policy.trx' --results-directory "out/$Rid/tests"
    if ($LASTEXITCODE -ne 0) { throw 'Unit tests failed' }
    foreach ($project in @('Service', 'Agent')) {
        dotnet publish "$project/Kinwall.$project.csproj" -c Release -r $Rid --self-contained true -p:PublishTrimmed=false -p:RestoreLockedMode=true -o "out/$Rid/payload/$project"
        if ($LASTEXITCODE -ne 0) { throw "$project publish failed" }
    }
    $iscc = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6/ISCC.exe'
    if (!(Test-Path $iscc)) { throw 'Install Inno Setup 6 before packaging' }
    & $iscc "/DRid=$Rid" "/DPayload=$PSScriptRoot/out/$Rid/payload" "/DOutput=$PSScriptRoot/out/$Rid" Packaging/Kinwall.iss
    if ($LASTEXITCODE -ne 0) { throw 'Inno Setup failed' }
    $installer = Get-Item "out/$Rid/Kinwall-*-unsigned.exe"
    if ((Get-AuthenticodeSignature $installer).Status -ne 'NotSigned') { throw 'Expected explicitly unsigned installer' }
    $hash = Get-FileHash $installer -Algorithm SHA256
    "$($hash.Hash.ToLowerInvariant())  $($installer.Name)" | Set-Content "$($installer.FullName).sha256"
    @{ signingMode = 'unsigned'; architecture = $Rid; commit = $env:GITHUB_SHA; runtime = 'net10.0'; phase = 0 } | ConvertTo-Json | Set-Content "out/$Rid/manifest.json"
} finally { Pop-Location }
