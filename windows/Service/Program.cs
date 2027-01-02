using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.ServiceProcess;
using System.Text;
using System.Text.Json;
using Kinwall.Core;
using Kinwall.Interop;

if (args.Contains("--account"))
{
    using var me = WindowsIdentity.GetCurrent();
    Console.WriteLine(JsonSerializer.Serialize(AccountProbe.Read(me.AccessToken)));
    return;
}
ServiceBase.Run(new Supervisor());

sealed class Supervisor : ServiceBase
{
    private readonly ManualResetEventSlim stopping = new(false);
    private Thread? worker;
    private readonly string generation = Guid.NewGuid().ToString("N");
    private static string GenerationPath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "KinwallPoC", "generation");
    private readonly Dictionary<int, Child> children = [];
    private readonly Dictionary<int, string> classifications = [];
    private readonly TraceLog log = new(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "KinwallPoC"), "service");
    private sealed record Child(nint Handle, uint Pid, string Sid, string Logon);
    public Supervisor() { ServiceName = "KinwallPoC"; CanHandleSessionChangeEvent = true; }
    protected override void OnStart(string[] args)
    {
        File.WriteAllText(GenerationPath, generation);
        log.Write("service-start", new { identity = WindowsIdentity.GetCurrent().Name });
        worker = new Thread(Run) { IsBackground = true, Name = "Session supervisor" }; worker.Start();
    }
    protected override void OnSessionChange(SessionChangeDescription change) => log.Write("session-change", new { change.SessionId, reason = change.Reason.ToString() });
    protected override void OnStop()
    {
        File.WriteAllText(GenerationPath, "stopped");
        stopping.Set(); worker?.Join(TimeSpan.FromSeconds(10));
        log.Write("service-stop");
    }
    private void Run()
    {
        try
        {
            while (!stopping.IsSet)
            {
                try { Reconcile(); }
                catch (Exception error) { log.Write("reconcile-error", new { error = error.ToString() }); }
                stopping.Wait(TimeSpan.FromSeconds(1));
            }
        }
        finally { foreach (var child in children.Values) Native.CloseHandle(child.Handle); children.Clear(); }
    }
    private void Reconcile()
    {
        if (!Native.WTSEnumerateSessions(0, 0, 1, out var buffer, out var count)) throw new Win32Exception();
        var present = new HashSet<int>();
        try
        {
            for (var i = 0; i < count; i++)
            {
                var session = Marshal.PtrToStructure<Native.Session>(buffer + i * Marshal.SizeOf<Native.Session>());
                if (session.Id == 0 || session.State is not (0 or 1 or 4)) continue; // active, connected, disconnected
                present.Add(session.Id);
                if (!Native.WTSQueryUserToken((uint)session.Id, out var token)) { log.Write("token-unavailable", new { session.Id, error = Marshal.GetLastWin32Error() }); continue; }
                using (token)
                {
                    var account = AccountProbe.Read(token);
                    var classification = JsonSerializer.Serialize(account);
                    if (classifications.GetValueOrDefault(session.Id) != classification)
                    { classifications[session.Id] = classification; log.Write("account", new { session.Id, account }); }
                    if (children.TryGetValue(session.Id, out var child))
                    {
                        if (Native.WaitForSingleObject(child.Handle, 0) == 0x102)
                        {
                            // Never terminate an agent or an app. Agent self-check handles promotion/service stop.
                            if (child.Sid == account.Sid && child.Logon == account.LogonId) continue;
                            log.Write("session-identity-changed", new { session.Id });
                        }
                        else log.Write("agent-exit-observed", new { session.Id, child.Pid });
                        Native.CloseHandle(child.Handle); children.Remove(session.Id);
                    }
                    if (account.Kind != AccountKind.Standard) continue;
                    var exe = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "Agent", "Kinwall.Agent.exe"));
                    if (!File.Exists(exe)) throw new FileNotFoundException("Installed agent missing", exe);
                    if (!Native.CreateEnvironmentBlock(out var environment, token, false)) throw new Win32Exception();
                    try
                    {
                        var startup = new Native.StartupInfo { Size = Marshal.SizeOf<Native.StartupInfo>(), Desktop = @"winsta0\default" };
                        if (!Native.CreateProcessAsUser(token, exe, new StringBuilder($"\"{exe}\" --managed --generation {generation}"), 0, 0, false, 0x400, environment, Path.GetDirectoryName(exe)!, ref startup, out var process)) throw new Win32Exception();
                        Native.CloseHandle(process.Thread);
                        children[session.Id] = new(process.Process, process.Pid, account.Sid, account.LogonId);
                        log.Write("agent-launch", new { session.Id, process.Pid, account.Sid, account.LogonId });
                    }
                    finally { Native.DestroyEnvironmentBlock(environment); }
                }
            }
        }
        finally { Native.WTSFreeMemory(buffer); }
        foreach (var id in children.Keys.Where(id => !present.Contains(id)).ToArray())
        { Native.CloseHandle(children[id].Handle); children.Remove(id); classifications.Remove(id); }
    }
}
