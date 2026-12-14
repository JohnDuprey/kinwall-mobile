using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Kinwall.Interop;

// Only documented Windows SDK APIs; no injected hooks or private shell interfaces.
public static class Native
{
    public delegate void WinEvent(nint hook, uint ev, nint hwnd, int obj, int child, uint thread, uint time);
    public delegate bool EnumWindow(nint hwnd, nint data);
    public delegate bool EnumMonitor(nint monitor, nint dc, ref Rect rect, nint data);
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct SidAndAttributes { public nint Sid; public uint Attributes; }
    [StructLayout(LayoutKind.Sequential)] public struct Luid { public uint Low; public int High; public override string ToString() => $"{High:x8}{Low:x8}"; }
    [StructLayout(LayoutKind.Sequential)] public struct TokenStats { public Luid TokenId, AuthenticationId; public long Expiration; public int Type, Impersonation; public uint DynamicCharged, DynamicAvailable, GroupCount, PrivilegeCount; public Luid Modified; }
    [StructLayout(LayoutKind.Sequential)] public struct Session { public int Id; public nint Station; public int State; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct StartupInfo
    {
        public int Size; public string? Reserved, Desktop, Title; public int X, Y, XSize, YSize, XChars, YChars, Fill; public int Flags; public short Show, Reserved2; public nint ReservedPtr, Input, Output, Error;
    }
    [StructLayout(LayoutKind.Sequential)] public struct ProcessInfo { public nint Process, Thread; public uint Pid, Tid; }
    [DllImport("advapi32.dll", SetLastError = true)] public static extern bool GetTokenInformation(SafeAccessTokenHandle token, int info, nint buffer, int size, out int needed);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool CreateProcessAsUser(SafeAccessTokenHandle token, string app, StringBuilder command, nint processAttributes, nint threadAttributes, bool inherit, uint flags, nint environment, string directory, ref StartupInfo startup, out ProcessInfo process);
    [DllImport("userenv.dll", SetLastError = true)] public static extern bool CreateEnvironmentBlock(out nint environment, SafeAccessTokenHandle token, bool inherit);
    [DllImport("userenv.dll")] public static extern bool DestroyEnvironmentBlock(nint environment);
    [DllImport("wtsapi32.dll", SetLastError = true)] public static extern bool WTSQueryUserToken(uint session, out SafeAccessTokenHandle token);
    [DllImport("wtsapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool WTSEnumerateSessions(nint server, int reserved, int version, out nint sessions, out int count);
    [DllImport("wtsapi32.dll")] public static extern void WTSFreeMemory(nint pointer);
    [DllImport("netapi32.dll", CharSet = CharSet.Unicode)] public static extern int NetLocalGroupGetMembers(string? server, string group, int level, out nint buffer, int preferred, out int read, out int total, ref nuint resume);
    [DllImport("netapi32.dll")] public static extern int NetApiBufferFree(nint buffer);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool CloseHandle(nint handle);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern uint WaitForSingleObject(nint handle, uint milliseconds);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern nint OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool QueryFullProcessImageName(nint process, int flags, StringBuilder path, ref int length);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern int GetPackageFamilyName(nint process, ref uint length, StringBuilder? family);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern int GetApplicationUserModelId(nint process, ref uint length, StringBuilder? appId);
    [DllImport("user32.dll")] public static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(nint hwnd, EnumWindow callback, nint data);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindow callback, nint data);
    [DllImport("user32.dll")] public static extern nint GetShellWindow();
    [DllImport("user32.dll")] public static extern bool IsWindow(nint hwnd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(nint hwnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(nint hwnd, StringBuilder name, int count);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern nint GetWindowLongPtr(nint hwnd, int index);
    [DllImport("user32.dll")] public static extern nint SetWinEventHook(uint min, uint max, nint module, WinEvent callback, uint process, uint thread, uint flags);
    [DllImport("user32.dll")] public static extern bool UnhookWinEvent(nint hook);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(nint hwnd, int command);
    [DllImport("user32.dll")] public static extern bool IsIconic(nint hwnd);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(nint hwnd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll")] public static extern bool EnumDisplayMonitors(nint dc, nint clip, EnumMonitor callback, nint data);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(nint hwnd, out Rect rect);
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(nint context);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool ProcessIdToSessionId(uint pid, out uint session);
}
