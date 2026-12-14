using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Principal;
using Microsoft.Win32.SafeHandles;
using Kinwall.Core;

namespace Kinwall.Interop;

public record AccountReport(string Sid, string Name, AccountKind Kind, string LogonId, string? Error);
public static class AccountProbe
{
    public static AccountReport Read(SafeAccessTokenHandle token)
    {
        using var identity = new WindowsIdentity(token.DangerousGetHandle());
        var sid = identity.User?.Value ?? throw new InvalidOperationException("Missing user SID");
        var adminSid = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
        var hasAdmin = false;
        var groups = Information(token, 2);
        try
        {
            var count = Marshal.ReadInt32(groups);
            var offset = nint.Size == 8 ? 8 : 4;
            for (var i = 0; i < count; i++)
            {
                var group = Marshal.PtrToStructure<Native.SidAndAttributes>(groups + offset + i * Marshal.SizeOf<Native.SidAndAttributes>());
                if (new SecurityIdentifier(group.Sid).Equals(adminSid)) hasAdmin = true; // Includes SE_GROUP_USE_FOR_DENY_ONLY.
            }
        }
        finally { Marshal.FreeHGlobal(groups); }
        var stats = Information(token, 10);
        string logon;
        try { logon = Marshal.PtrToStructure<Native.TokenStats>(stats).AuthenticationId.ToString(); }
        finally { Marshal.FreeHGlobal(stats); }
        // Re-read the live local Administrators group: an existing logon token is stale after promotion.
        // Match all token group SIDs as well as the user to cover local nested membership.
        var membership = identity.Groups?.Select(x => x.Value).Append(sid).ToHashSet(StringComparer.OrdinalIgnoreCase) ?? [sid];
        var liveAdmin = false;
        string? error = null;
        var translated = (NTAccount)adminSid.Translate(typeof(NTAccount));
        var groupName = translated.Value.Split('\\').Last();
        nuint resume = 0;
        int status;
        do
        {
            status = Native.NetLocalGroupGetMembers(null, groupName, 0, out var buffer, -1, out var read, out _, ref resume);
            try
            {
                if (status is not (0 or 234)) { error = $"NetLocalGroupGetMembers: {status}"; break; }
                for (var i = 0; i < read; i++)
                    if (membership.Contains(new SecurityIdentifier(Marshal.ReadIntPtr(buffer, i * nint.Size)).Value)) liveAdmin = true;
            }
            finally { if (buffer != 0) Native.NetApiBufferFree(buffer); }
        } while (status == 234);
        var prefix = identity.Name.Split('\\')[0];
        if (!prefix.Equals(Environment.MachineName, StringComparison.OrdinalIgnoreCase) && !prefix.Equals("MicrosoftAccount", StringComparison.OrdinalIgnoreCase))
            error ??= "Domain/Entra accounts are outside this PoC";
        return new(sid, identity.Name, Accounts.Classify(hasAdmin, liveAdmin, error != null), logon, error);
    }
    private static nint Information(SafeAccessTokenHandle token, int kind)
    {
        Native.GetTokenInformation(token, kind, 0, 0, out var needed);
        var buffer = Marshal.AllocHGlobal(needed);
        if (Native.GetTokenInformation(token, kind, buffer, needed, out _)) return buffer;
        Marshal.FreeHGlobal(buffer);
        throw new Win32Exception(Marshal.GetLastWin32Error());
    }
}
