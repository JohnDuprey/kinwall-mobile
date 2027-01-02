namespace Kinwall.Core;

public enum AccountKind { Standard, Admin, Unknown }
public static class Accounts
{
    // A deny-only Administrators SID still identifies an administrator account.
    public static AccountKind Classify(bool tokenHasAdminSid, bool liveAdminMember, bool lookupFailed)
        => tokenHasAdminSid || liveAdminMember ? AccountKind.Admin : lookupFailed ? AccountKind.Unknown : AccountKind.Standard;
}
public enum Foreground { OwnOrShell, Kinwall, Explorer, Allowed, Blocked }
public sealed class ShieldPolicy
{
    public bool Visible { get; private set; }
    public bool BehindKinwall { get; private set; }
    public bool Evaluate(bool locked, Foreground foreground)
    {
        if (!locked) OpenAllowed();
        else if (foreground == Foreground.Blocked) { Visible = true; BehindKinwall = false; }
        else if (BehindKinwall && foreground == Foreground.Allowed) OpenAllowed();
        return Visible;
    }
    public void OpenAllowed() { Visible = false; BehindKinwall = false; }
    public void OpenKinwall(bool locked)
    {
        if (!locked) return;
        Visible = true; BehindKinwall = true;
    }
}
public static class KinwallAccess
{
    public const string BrowserUnavailable = "Open Kinwall is unavailable: this proof of concept cannot verify an Edge app window and its current site. File Explorer is still available.";
    public static Uri? ServerUrl(string? value)
        => Uri.TryCreate(value, UriKind.Absolute, out var url) && url.Scheme == Uri.UriSchemeHttps &&
           url.Host.Length > 0 && url.UserInfo.Length == 0 ? url : null;
}
public record FakeState(bool Locked, int Seconds)
{
    public static FakeState At(string mode, TimeSpan elapsed)
    {
        var seconds = Math.Max(0, 15 - (int)elapsed.TotalSeconds);
        return new(mode != "unlocked" && (mode != "countdown" || seconds == 0), mode == "countdown" ? seconds : 0);
    }
}
public record AppIdentity(string Path, string PackageFamily, string Aumid, bool UnresolvedHost);
public static class AppPolicy
{
    // PoC only: no editable allowlist, basename exceptions, publisher trust or server data.
    public static bool Allowed(AppIdentity app, string windowsDirectory)
        => !app.UnresolvedHost && app.PackageFamily.Length == 0 && app.Aumid.Length == 0 &&
           string.Equals(app.Path, windowsDirectory.TrimEnd('\\') + "\\explorer.exe", StringComparison.OrdinalIgnoreCase);
}
