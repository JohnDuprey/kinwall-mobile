using System.Runtime.InteropServices;

namespace Kinwall.Interop;

// Diagnostic only. An explicit window AUMID is taskbar grouping metadata, not an
// authenticated web origin. It must not turn into a browser allowance by itself.
public static class WindowIdentity
{
    [StructLayout(LayoutKind.Sequential)]
    private struct PropertyKey { public Guid Format; public uint Id; }
    // Both supported native targets (x64/arm64) use the 64-bit PROPVARIANT layout.
    [StructLayout(LayoutKind.Explicit, Size = 24)]
    private struct PropVariant
    {
        [FieldOffset(0)] public ushort Type;
        [FieldOffset(8)] public nint Pointer;
    }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPropertyStore
    {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int GetAt(uint index, out PropertyKey key);
        [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant value);
        [PreserveSig] int SetValue(ref PropertyKey key, ref PropVariant value);
        [PreserveSig] int Commit();
    }
    [DllImport("shell32.dll", PreserveSig = true)]
    private static extern int SHGetPropertyStoreForWindow(nint hwnd, ref Guid iid, out IPropertyStore? store);
    [DllImport("ole32.dll")] private static extern int PropVariantClear(ref PropVariant value);

    public static (string Aumid, int Result) Read(nint hwnd)
    {
        var iid = typeof(IPropertyStore).GUID;
        var result = SHGetPropertyStoreForWindow(hwnd, ref iid, out var store);
        if (result < 0 || store == null) return ("", result);
        try
        {
            var key = new PropertyKey { Format = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), Id = 5 };
            result = store.GetValue(ref key, out var value);
            try { return (result >= 0 && value.Type == 31 ? Marshal.PtrToStringUni(value.Pointer) ?? "" : "", result); }
            finally { PropVariantClear(ref value); }
        }
        finally { Marshal.ReleaseComObject(store); }
    }
}
