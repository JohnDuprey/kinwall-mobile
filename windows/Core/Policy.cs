namespace Kinwall.Core;

public enum AccountKind { Standard, Admin, Unknown }
public static class Accounts
{
    // A deny-only Administrators SID still identifies an administrator account.
    public static AccountKind Classify(bool tokenHasAdminSid, bool liveAdminMember, bool lookupFailed)
        => tokenHasAdminSid || liveAdminMember ? AccountKind.Admin : lookupFailed ? AccountKind.Unknown : AccountKind.Standard;
}
public enum Foreground { OwnOrShell, Allowed, Blocked }
public sealed class ShieldPolicy
{
    public bool Visible { get; private set; }
    public bool Evaluate(bool locked, Foreground foreground)
    {
        if (!locked) Visible = false;
        else if (foreground == Foreground.Blocked) Visible = true;
        return Visible;
    }
    public void OpenAllowed() => Visible = false;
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
