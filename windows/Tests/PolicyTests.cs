using Kinwall.Core;
using Xunit;

public class PolicyTests
{
    [Theory]
    [InlineData(true, false, false, AccountKind.Admin)]
    [InlineData(false, true, false, AccountKind.Admin)]
    [InlineData(false, false, true, AccountKind.Unknown)]
    [InlineData(false, false, false, AccountKind.Standard)]
    public void AdministratorsAreExcludedEvenWithDenyOnlyGroup(bool tokenAdmin, bool liveAdmin, bool failure, AccountKind expected)
        => Assert.Equal(expected, Accounts.Classify(tokenAdmin, liveAdmin, failure));

    [Fact]
    public void ShieldPersistsAcrossTicksAndShellActivation()
    {
        var shield = new ShieldPolicy();
        Assert.True(shield.Evaluate(true, Foreground.Blocked));
        for (var i = 0; i < 100; i++) Assert.True(shield.Evaluate(true, Foreground.OwnOrShell));
        Assert.True(shield.Evaluate(true, Foreground.Allowed));
        shield.OpenAllowed();
        Assert.False(shield.Evaluate(true, Foreground.Allowed));
        Assert.True(shield.Evaluate(true, Foreground.Blocked));
        Assert.False(shield.Evaluate(false, Foreground.Blocked));
    }

    [Fact]
    public void FakeCountdownUsesElapsedTimeAndEndsLocked()
    {
        Assert.False(FakeState.At("countdown", TimeSpan.FromSeconds(14)).Locked);
        Assert.Equal(1, FakeState.At("countdown", TimeSpan.FromSeconds(14)).Seconds);
        Assert.True(FakeState.At("countdown", TimeSpan.FromSeconds(15)).Locked);
        Assert.False(FakeState.At("unlocked", TimeSpan.FromDays(1)).Locked);
    }

    [Fact]
    public void UnknownAndHostedIdentityCannotMatchHostAllowlist()
    {
        Assert.False(AppPolicy.Allowed(new("", "", "", true), "C:\\Windows"));
        Assert.False(AppPolicy.Allowed(new("C:\\Windows\\System32\\ApplicationFrameHost.exe", "", "", true), "C:\\Windows"));
        Assert.True(AppPolicy.Allowed(new("C:\\Windows\\explorer.exe", "", "", false), "C:\\Windows"));
        Assert.False(AppPolicy.Allowed(new("C:\\Users\\Maya\\explorer.exe", "", "", false), "C:\\Windows"));
        Assert.False(AppPolicy.Allowed(new("C:\\Windows\\explorer.exe", "package", "aumid", false), "C:\\Windows"));
    }
}
