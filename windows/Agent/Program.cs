using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Security.Principal;
using System.ServiceProcess;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Kinwall.Core;
using Kinwall.Interop;

namespace Kinwall.Agent;

internal static class Program
{
    [STAThread]
    public static void Main(string[] args)
    {
        var preview = !args.Contains("--managed");
        var target = args.Contains("--test-target");
        using var singleton = new Mutex(true, target ? $"Local\\KinwallPoC.Target.{Environment.ProcessId}" : $"Local\\KinwallPoC.{(preview ? "Preview" : "Agent")}", out var created);
        if (!created) return;
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        if (target)
        {
            var window = new Window { Title = "Kinwall borderless test target", WindowStyle = WindowStyle.None, WindowState = WindowState.Maximized,
                Background = Brushes.DarkSlateBlue, Foreground = Brushes.White,
                Content = new TextBlock { Text = "Borderless full-screen test\nEscape to close\nThis is not an exclusive DXGI game.", FontSize = 36, TextAlignment = TextAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
            window.KeyDown += (_, e) => { if (e.Key == Key.Escape) app.Shutdown(); };
            app.Run(window); return;
        }
        var mode = args.Contains("--unlocked") ? "unlocked" : args.Contains("--countdown") ? "countdown" : "locked";
        var render = Array.IndexOf(args, "--render");
        var generationIndex = Array.IndexOf(args, "--generation");
        var generation = generationIndex >= 0 && generationIndex + 1 < args.Length ? args[generationIndex + 1] : "";
        using var controller = new Controller(app, preview, preview ? mode : "locked", generation);
        app.Startup += (_, _) =>
        {
            if (!controller.Start()) { app.Shutdown(); return; }
            if (render >= 0 && render + 1 < args.Length && preview)
                app.Dispatcher.InvokeAsync(() => { controller.Render(args[render + 1]); app.Shutdown(); }, DispatcherPriority.ApplicationIdle);
        };
        app.Run();
    }
}

internal sealed class Controller : IDisposable
{
    private readonly Application app;
    private readonly bool preview;
    private readonly string mode;
    private readonly string generation;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly TraceLog log = new(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "KinwallPoC"), $"agent-{Environment.ProcessId}");
    private readonly ShieldPolicy policy = new();
    private readonly Dictionary<nint, Shield> shields = [];
    private readonly Dictionary<nint, (uint Pid, long At)> pendingMinimize = [];
    private readonly Dictionary<nint, long> desktopGaps = [];
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(200) };
    private readonly Native.WinEvent callback;
    private readonly List<nint> hooks = [];
    private VirtualDesktop? desktops;
    private nint lastForeground;
    private long lastAccountCheck = -2000, lastSnapshot = -1000;
    private bool disposed, running;

    public Controller(Application app, bool preview, string mode, string generation)
    {
        this.app = app; this.preview = preview; this.mode = mode; this.generation = generation;
        callback = (_, ev, hwnd, _, _, _, eventTime) => app.Dispatcher.BeginInvoke(() =>
        {
            if (!running) return;
            if (ev == 3) log.Write("foreground-event", new { hwnd = hwnd.ToInt64(), eventTime });
            Tick();
        });
        timer.Tick += (_, _) => Tick();
    }
    public bool Start()
    {
        using var identity = WindowsIdentity.GetCurrent();
        var account = AccountProbe.Read(identity.AccessToken);
        log.Write("agent-start", new { preview, mode, account, session = Process.GetCurrentProcess().SessionId });
        if (!preview && account.Kind != AccountKind.Standard) { log.Write("excluded-account"); return false; }
        try { desktops = new VirtualDesktop(); }
        catch (Exception error) { log.Write("virtual-desktop-unavailable", new { error = error.Message }); }
        // OUTOFCONTEXT | SKIPOWNPROCESS. Keep callback rooted and work on the WPF dispatcher.
        foreach (var range in new[] { (3u, 3u), (0x8002u, 0x8002u) })
        {
            var hook = Native.SetWinEventHook(range.Item1, range.Item2, 0, callback, 0, 0, 2);
            if (hook == 0) { log.Write("hook-failed", new { error = System.Runtime.InteropServices.Marshal.GetLastWin32Error() }); return false; }
            hooks.Add(hook);
        }
        running = true; timer.Start(); Tick();
        log.Write("agent-ready", new { startupMs = clock.ElapsedMilliseconds });
        return true;
    }
    private void Tick()
    {
        if (!running || disposed) return;
        try
        {
            if (!preview && clock.ElapsedMilliseconds - lastAccountCheck >= 1000)
            {
                lastAccountCheck = clock.ElapsedMilliseconds;
                using var identity = WindowsIdentity.GetCurrent();
                var account = AccountProbe.Read(identity.AccessToken);
                using var service = new ServiceController("KinwallPoC");
                var liveGeneration = File.ReadAllText(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "KinwallPoC", "generation"));
                if (account.Kind != AccountKind.Standard || service.Status != ServiceControllerStatus.Running || generation.Length != 32 || liveGeneration != generation)
                { log.Write("management-ended", account); app.Shutdown(); return; }
            }
            var state = FakeState.At(mode, clock.Elapsed);
            var foreground = Native.GetForegroundWindow();
            var report = AppProbe.Read(foreground);
            var own = report.Pid == Environment.ProcessId || foreground == 0;
            var allowed = AppPolicy.Allowed(report.Identity, Environment.GetFolderPath(Environment.SpecialFolder.Windows));
            if (foreground != lastForeground)
            {
                lastForeground = foreground;
                log.Write("foreground", new { hwnd = foreground.ToInt64(), report.Pid, report.Identity, report.Visible, report.Minimized, allowed });
            }
            foreach (var (hwnd, request) in pendingMinimize.ToArray())
            {
                if (clock.ElapsedMilliseconds - request.At < 150) continue;
                Native.GetWindowThreadProcessId(hwnd, out var pid);
                log.Write("minimize-result", new { hwnd = hwnd.ToInt64(), request.Pid, samePid = pid == request.Pid, minimized = pid == request.Pid && Native.IsIconic(hwnd), elapsedMs = clock.ElapsedMilliseconds - request.At });
                pendingMinimize.Remove(hwnd);
            }
            if (!preview && state.Locked && !own && !allowed && report.Visible && !report.Minimized)
            {
                // Revalidate ownership immediately before requesting the asynchronous minimize.
                Native.GetWindowThreadProcessId(foreground, out var currentPid);
                if (currentPid == report.Pid && Native.ProcessIdToSessionId(currentPid, out var session) && session == Process.GetCurrentProcess().SessionId && !pendingMinimize.ContainsKey(foreground))
                {
                    var requested = Native.ShowWindowAsync(foreground, 6); // SW_MINIMIZE; never close/kill/suspend.
                    pendingMinimize[foreground] = (currentPid, clock.ElapsedMilliseconds);
                    log.Write("minimize-request", new { hwnd = foreground.ToInt64(), currentPid, requested });
                    foreach (var shield in shields.Values) shield.Raise();
                }
            }
            var visible = preview || policy.Evaluate(state.Locked, own ? Foreground.OwnOrShell : allowed ? Foreground.Allowed : Foreground.Blocked);
            UpdateMonitors(state, visible);
            if (visible) ReconcileDesktop(foreground);
            if (clock.ElapsedMilliseconds - lastSnapshot >= 1000)
            {
                lastSnapshot = clock.ElapsedMilliseconds;
                log.Write("shield-snapshot", new { state, visible, handles = shields.Values.Select(s => s.Handle.ToInt64()).ToArray() });
            }
        }
        catch (Exception error)
        {
            log.Write("agent-error", new { error = error.ToString() });
            // Classification failure must never keep an ambiguous account managed.
            if (!preview) app.Shutdown();
        }
    }
    private void UpdateMonitors(FakeState state, bool visible)
    {
        var monitors = new Dictionary<nint, Native.Rect>();
        Native.EnumMonitor callback = (nint monitor, nint _, ref Native.Rect rect, nint _) => { monitors[monitor] = rect; return true; };
        if (!Native.EnumDisplayMonitors(0, 0, callback, 0)) throw new Win32Exception();
        foreach (var monitor in shields.Keys.Where(m => !monitors.ContainsKey(m)).ToArray())
        { shields[monitor].AllowClose = true; shields[monitor].Close(); shields.Remove(monitor); log.Write("monitor-removed"); }
        foreach (var (monitor, rect) in monitors)
        {
            if (!shields.TryGetValue(monitor, out var shield))
            {
                shield = new Shield(preview, () => app.Shutdown(), () =>
                {
                    policy.OpenAllowed(); foreach (var window in shields.Values) window.Hide();
                    Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe")) { UseShellExecute = true });
                });
                shields[monitor] = shield;
                log.Write("shield-created", new { hwnd = shield.Handle.ToInt64(), monitor = monitor.ToInt64(), rect });
            }
            shield.Update(state);
            shield.Place(rect, visible);
        }
    }
    private void ReconcileDesktop(nint foreground)
    {
        if (desktops == null) return;
        var target = desktops.Desktop(foreground);
        foreach (var shield in shields.Values)
        {
            var current = desktops.Current(shield.Handle);
            if (current.Result < 0) { log.Write("desktop-query-failed", new { current.Result }); continue; }
            if (current.Current)
            {
                if (desktopGaps.Remove(shield.Handle, out var start)) log.Write("desktop-gap-end", new { hwnd = shield.Handle.ToInt64(), observedGapMs = clock.ElapsedMilliseconds - start });
                continue;
            }
            if (desktopGaps.TryAdd(shield.Handle, clock.ElapsedMilliseconds)) log.Write("desktop-gap-start", new { hwnd = shield.Handle.ToInt64() });
            if (target.Result >= 0 && target.Desktop != Guid.Empty)
            {
                var old = desktops.Desktop(shield.Handle);
                if (old.Result >= 0 && old.Desktop == target.Desktop) continue;
                var result = desktops.Move(shield.Handle, target.Desktop);
                log.Write("desktop-move", new { hwnd = shield.Handle.ToInt64(), target.Desktop, result });
            }
        }
    }
    public void Render(string path)
    {
        var shield = shields.Values.First();
        shield.UpdateLayout();
        var bitmap = new RenderTargetBitmap((int)shield.ActualWidth, (int)shield.ActualHeight, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(shield);
        var encoder = new PngBitmapEncoder(); encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var output = File.Create(path); encoder.Save(output);
    }
    public void Dispose()
    {
        disposed = true; running = false; timer.Stop();
        foreach (var hook in hooks) Native.UnhookWinEvent(hook);
        foreach (var shield in shields.Values) { shield.AllowClose = true; shield.Close(); }
        desktops?.Dispose(); log.Write("agent-stop");
    }
}

internal sealed class Shield : Window
{
    private readonly TextBlock heading, detail;
    private readonly bool preview;
    private Native.Rect? bounds;
    public nint Handle { get; }
    public bool AllowClose { get; set; }
    public Shield(bool preview, Action close, Action explorer)
    {
        this.preview = preview;
        Title = preview ? "Kinwall Preview" : "Kinwall Free time";
        WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize; ShowInTaskbar = preview; Topmost = true;
        Background = SystemColors.WindowBrush; Foreground = SystemColors.WindowTextBrush;
        var root = new Grid();
        root.RowDefinitions.Add(new() { Height = GridLength.Auto }); root.RowDefinitions.Add(new());
        if (preview)
        {
            var bar = new DockPanel { Margin = new Thickness(24, 16, 24, 16), LastChildFill = true };
            var button = Button("Close preview (Esc)", close); DockPanel.SetDock(button, Dock.Right); bar.Children.Add(button);
            bar.Children.Add(new TextBlock { Text = "Preview · Nothing is locked", VerticalAlignment = VerticalAlignment.Center, FontSize = 16 });
            root.Children.Add(bar);
            KeyDown += (_, e) => { if (e.Key == Key.Escape) close(); };
        }
        var content = new StackPanel { MaxWidth = 580, Margin = new Thickness(32), VerticalAlignment = VerticalAlignment.Center };
        content.Children.Add(new TextBlock { Text = "Kinwall", FontSize = 22, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 28) });
        heading = new TextBlock { FontSize = 36, FontWeight = FontWeights.SemiBold, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap };
        detail = new TextBlock { FontSize = 18, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 20, 0, 24) };
        content.Children.Add(heading); content.Children.Add(detail);
        if (!preview) content.Children.Add(Button("Open File Explorer", explorer));
        content.Children.Add(new TextBlock { Text = "Proof of concept · Not connected to a family", TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 28, 0, 0), FontSize = 14 });
        var scroll = new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroll, 1); root.Children.Add(scroll); Content = root;
        Closing += (_, e) => { if (!AllowClose && !preview) e.Cancel = true; };
        if (preview) Closed += (_, _) => close();
        Handle = new WindowInteropHelper(this).EnsureHandle();
    }
    private static Button Button(string text, Action action)
    {
        var button = new Button { Content = text, MinHeight = 44, Padding = new Thickness(20, 10, 20, 10), FontSize = 16, Cursor = Cursors.Hand, HorizontalAlignment = HorizontalAlignment.Center };
        button.Click += (_, _) => action(); return button;
    }
    public void Update(FakeState state)
    {
        var title = state.Locked ? "Free time is over" : "Free time is available";
        var message = state.Locked ? "Your allowed apps are still available." : state.Seconds > 0 ? $"{state.Seconds} seconds left in this test." : "This test stays unlocked.";
        if (heading.Text != title) heading.Text = title;
        if (detail.Text != message) detail.Text = message;
    }
    public void Place(Native.Rect rect, bool visible)
    {
        var changed = bounds == null || !bounds.Value.Equals(rect);
        bounds = rect;
        if (visible && !IsVisible) { Show(); changed = true; }
        if (!visible && IsVisible) Hide();
        if (changed) Native.SetWindowPos(Handle, new nint(-1), rect.Left, rect.Top, rect.Right - rect.Left, rect.Bottom - rect.Top, 0x0010); // NOACTIVATE, physical monitor bounds
    }
    public void Raise() => Native.SetWindowPos(Handle, new nint(-1), 0, 0, 0, 0, 0x0013); // NOACTIVATE | NOMOVE | NOSIZE
}
