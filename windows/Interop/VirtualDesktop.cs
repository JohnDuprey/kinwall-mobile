using System.Runtime.InteropServices;

namespace Kinwall.Interop;

[ComImport, Guid("A5CD92FF-29BE-454C-8D04-D82879FB3F1B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IVirtualDesktopManager
{
    [PreserveSig] int IsWindowOnCurrentVirtualDesktop(nint window, [MarshalAs(UnmanagedType.Bool)] out bool current);
    [PreserveSig] int GetWindowDesktopId(nint window, out Guid desktop);
    [PreserveSig] int MoveWindowToDesktop(nint window, ref Guid desktop);
}
public sealed class VirtualDesktop : IDisposable
{
    private readonly IVirtualDesktopManager manager = (IVirtualDesktopManager)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("AA509086-5CA9-4C25-8F95-589D3C07B48A"), true)!)!;
    public (int Result, bool Current) Current(nint hwnd) { var hr = manager.IsWindowOnCurrentVirtualDesktop(hwnd, out var current); return (hr, current); }
    public (int Result, Guid Desktop) Desktop(nint hwnd) { var hr = manager.GetWindowDesktopId(hwnd, out var desktop); return (hr, desktop); }
    public int Move(nint ownWindow, Guid desktop) => manager.MoveWindowToDesktop(ownWindow, ref desktop);
    public void Dispose() { if (Marshal.IsComObject(manager)) Marshal.FinalReleaseComObject(manager); }
}
