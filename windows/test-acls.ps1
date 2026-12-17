$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot/Packaging/acl.ps1"

# A deleted/unresolvable local account must not require NTAccount translation.
# Keep both explicit and inherited rules visible, and still reject writable broad groups.
$acl = [Security.AccessControl.RegistrySecurity]::new()
$unknown = 'S-1-5-21-111111111-222222222-333333333-12345'
$acl.SetSecurityDescriptorSddlForm("D:(A;;KR;;;$unknown)(A;;KR;;;BU)(A;ID;KR;;;AU)")
Assert-PocServerAcl $acl
foreach ($sid in @('WD', 'AU', 'BU')) {
    foreach ($flags in @('', 'ID')) {
        $acl.SetSecurityDescriptorSddlForm("D:(A;;KR;;;$unknown)(A;$flags;KA;;;$sid)")
        $rejected = $false
        try { Assert-PocServerAcl $acl }
        catch {
            if ($_.Exception.Message -ne 'Unprivileged users can change server configuration') { throw }
            $rejected = $true
        }
        if (!$rejected) { throw "Writable $sid registry ACL was accepted (flags: $flags)" }
    }
}
'Registry ACL regression passed: unknown SID allowed, broad-group writes rejected.'
