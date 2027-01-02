using System.Diagnostics;
using System.Text.Json;

namespace Kinwall.Interop;

public sealed class TraceLog
{
    private readonly string path;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly object gate = new();
    private static readonly JsonSerializerOptions Options = new() { IncludeFields = true };
    public TraceLog(string directory, string name)
    {
        Directory.CreateDirectory(directory);
        path = Path.Combine(directory, name + ".jsonl");
    }
    public void Write(string kind, object? data = null)
    {
        // Diagnostics only, no credentials. Do not let a logging failure crash the service.
        try { lock (gate) File.AppendAllText(path, JsonSerializer.Serialize(new { utc = DateTimeOffset.UtcNow, elapsedMs = clock.Elapsed.TotalMilliseconds, pid = Environment.ProcessId, kind, data }, Options) + Environment.NewLine); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
