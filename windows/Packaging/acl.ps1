function Assert-PocServerAcl([Security.AccessControl.RegistrySecurity]$Acl) {
    $writeRights = [Security.AccessControl.RegistryRights]::SetValue -bor [Security.AccessControl.RegistryRights]::CreateSubKey -bor [Security.AccessControl.RegistryRights]::Delete -bor [Security.AccessControl.RegistryRights]::ChangePermissions -bor [Security.AccessControl.RegistryRights]::TakeOwnership
    # Request SIDs directly: NTAccount round trips can fail for deleted accounts,
    # capability SIDs and other identities that have no resolvable account name.
    foreach ($rule in $Acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        $sid = $rule.IdentityReference.Value
        if ($sid -in @('S-1-1-0', 'S-1-5-11', 'S-1-5-32-545') -and $rule.AccessControlType -eq 'Allow' -and ($rule.RegistryRights -band $writeRights)) {
            throw 'Unprivileged users can change server configuration'
        }
    }
}
