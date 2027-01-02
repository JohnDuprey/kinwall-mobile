using System.Runtime.InteropServices;
using System.Security.Principal;
using Kinwall.Core;
using Kinwall.Interop;
using Microsoft.Win32.SafeHandles;
using Xunit;

public class AccountsTests
{
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool LogonUser(string user, string domain, string password, int type, int provider, out SafeAccessTokenHandle token);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetTokenInformation(SafeAccessTokenHandle token, int kind, out int value, int size, out int needed);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetTokenInformation(SafeAccessTokenHandle token, int kind, out nint value, int size, out int needed);
    [DllImport("netapi32.dll", CharSet = CharSet.Unicode)]
    private static extern int NetLocalGroupAddMembers(string? server, string group, int level, ref nint member, int count);
    [DllImport("netapi32.dll", CharSet = CharSet.Unicode)]
    private static extern int NetLocalGroupDelMembers(string? server, string group, int level, ref nint member, int count);

    [Theory]
    [InlineData("KINWALL_TEST_STANDARD", AccountKind.Standard)]
    [InlineData("KINWALL_TEST_ADMIN", AccountKind.Admin)]
    public void RealLocalAccountTokens(string variable, AccountKind expected)
    {
        var user = Environment.GetEnvironmentVariable(variable);
        var password = Environment.GetEnvironmentVariable("KINWALL_TEST_PASSWORD");
        Assert.False(string.IsNullOrEmpty(user)); Assert.False(string.IsNullOrEmpty(password));
        Assert.True(LogonUser(user!, Environment.MachineName, password!, 2, 0, out var token), $"LogonUser: {Marshal.GetLastWin32Error()}");
        using (token)
        {
            var report = AccountProbe.Read(token);
            Assert.Equal(expected, report.Kind); Assert.StartsWith("S-1-5-21-", report.Sid); Assert.Null(report.Error);
            if (expected == AccountKind.Admin)
            {
                Assert.True(GetTokenInformation(token, 18, out int elevationType, sizeof(int), out _));
                // Where UAC supplies a linked token, explicitly check its unelevated admin account too.
                if (elevationType is 2 or 3)
                {
                    Assert.True(GetTokenInformation(token, 19, out nint linked, nint.Size, out _));
                    using var linkedToken = new SafeAccessTokenHandle(linked);
                    Assert.Equal(AccountKind.Admin, AccountProbe.Read(linkedToken).Kind);
                }
            }
        }
    }

    [Fact]
    public void PromotionIsDetectedWithAnExistingStandardToken()
    {
        var user = Environment.GetEnvironmentVariable("KINWALL_TEST_STANDARD")!;
        var password = Environment.GetEnvironmentVariable("KINWALL_TEST_PASSWORD")!;
        Assert.True(LogonUser(user, Environment.MachineName, password, 2, 0, out var token));
        using (token)
        using (var identity = new WindowsIdentity(token.DangerousGetHandle()))
        {
            Assert.Equal(AccountKind.Standard, AccountProbe.Read(token).Kind);
            var userSid = identity.User!;
            var bytes = new byte[userSid.BinaryLength]; userSid.GetBinaryForm(bytes, 0);
            var pointer = Marshal.AllocHGlobal(bytes.Length);
            var group = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null).Translate(typeof(NTAccount)).Value.Split('\\').Last();
            try
            {
                Marshal.Copy(bytes, 0, pointer, bytes.Length);
                Assert.Equal(0, NetLocalGroupAddMembers(null, group, 0, ref pointer, 1));
                try { Assert.Equal(AccountKind.Admin, AccountProbe.Read(token).Kind); }
                finally { Assert.Equal(0, NetLocalGroupDelMembers(null, group, 0, ref pointer, 1)); }
            }
            finally { Marshal.FreeHGlobal(pointer); }
        }
    }
}
