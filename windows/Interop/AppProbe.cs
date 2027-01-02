using System.Diagnostics;
using System.Text;
using Kinwall.Core;

namespace Kinwall.Interop;

public record WindowReport(nint Hwnd, uint Pid, AppIdentity Identity, bool Visible, bool Minimized);
public static class AppProbe
{
    public static WindowReport Read(nint hwnd)
    {
        Native.GetWindowThreadProcessId(hwnd, out var pid);
        var identity = ProcessIdentity(pid);
        if (System.IO.Path.GetFileName(identity.Path).Equals("ApplicationFrameHost.exe", StringComparison.OrdinalIgnoreCase))
        {
            var candidates = new Dictionary<uint, AppIdentity>();
            Native.EnumWindow callback = (child, _) =>
            {
                Native.GetWindowThreadProcessId(child, out var childPid);
                if (childPid != pid && !candidates.ContainsKey(childPid))
                {
                    var app = ProcessIdentity(childPid);
                    if (app.PackageFamily.Length > 0) candidates[childPid] = app;
                }
                return true;
            };
            Native.EnumChildWindows(hwnd, callback, 0);
            identity = candidates.Count == 1 ? candidates.Values.Single() : identity with { UnresolvedHost = true };
        }
        return new(hwnd, pid, identity, Native.IsWindowVisible(hwnd), Native.IsIconic(hwnd));
    }
    private static AppIdentity ProcessIdentity(uint pid)
    {
        if (!Native.ProcessIdToSessionId(pid, out var session) || session != Process.GetCurrentProcess().SessionId) return new("", "", "", true);
        var handle = Native.OpenProcess(0x1000, false, pid); // PROCESS_QUERY_LIMITED_INFORMATION
        if (handle == 0) return new("", "", "", true);
        try
        {
            var path = new StringBuilder(32768); var length = path.Capacity;
            if (!Native.QueryFullProcessImageName(handle, 0, path, ref length)) return new("", "", "", true);
            uint familyLength = 0, appLength = 0;
            Native.GetPackageFamilyName(handle, ref familyLength, null);
            Native.GetApplicationUserModelId(handle, ref appLength, null);
            var family = new StringBuilder((int)Math.Clamp(familyLength, 1, 32768));
            var app = new StringBuilder((int)Math.Clamp(appLength, 1, 32768));
            var familyOk = familyLength is > 0 and <= 32768 && Native.GetPackageFamilyName(handle, ref familyLength, family) == 0;
            var appOk = appLength is > 0 and <= 32768 && Native.GetApplicationUserModelId(handle, ref appLength, app) == 0;
            return new(path.ToString(), familyOk ? family.ToString() : "", appOk ? app.ToString() : "", false);
        }
        finally { Native.CloseHandle(handle); }
    }
}
