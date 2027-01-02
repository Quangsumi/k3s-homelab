using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

const string DefaultOutDir = "/var/lib/node_exporter/textfile_collector";
const string DefaultOutFileName = "docker_containers.prom";

string[] states = ["running", "restarting", "exited", "paused", "dead", "created"];
string[] healths = ["healthy", "unhealthy", "starting", "none"];

bool writeToStdout = false;
string? customOutputPath = null;

for (int i = 0; i < args.Length; i++)
{
    switch (args[i])
    {
        case "--stdout":
            writeToStdout = true;
            break;
        case "--output" or "-o":
            if (i + 1 >= args.Length)
            {
                Console.Error.WriteLine("homelab-docker-metrics failed: --output requires a file path.");
                return 2;
            }
            customOutputPath = args[++i];
            break;
        case "-h" or "--help":
            PrintUsage();
            return 0;
        default:
            Console.Error.WriteLine($"homelab-docker-metrics failed: unknown argument '{args[i]}'.");
            PrintUsage();
            return 2;
    }
}

try
{
    string payload = Collect(states, healths);

    if (writeToStdout)
    {
        Console.Write(payload);
        return 0;
    }

    string outFile = string.IsNullOrWhiteSpace(customOutputPath)
        ? Path.Combine(DefaultOutDir, DefaultOutFileName)
        : Path.GetFullPath(customOutputPath);

    WriteAtomically(outFile, payload);
    return 0;
}
catch (Exception ex)
{
    Console.Error.WriteLine($"homelab-docker-metrics failed: {ex.Message}");
    return 1;
}

static void PrintUsage()
{
    Console.WriteLine(
        """
        homelab-docker-metrics — Emit Docker container state, healthcheck, and restart metrics
        for the Prometheus Node Exporter textfile collector.

        Usage:
          homelab-docker-metrics [options]

        Options:
          -o, --output <path>  Output .prom file path
                               (default: /var/lib/node_exporter/textfile_collector/docker_containers.prom)
          --stdout             Write Prometheus metrics to stdout instead of a file
          -h, --help           Show this help message
        """);
}

static string Collect(string[] states, string[] healths)
{
    string idsRaw = RunDocker(["ps", "-aq"], TimeSpan.FromSeconds(15));
    string[] ids = idsRaw
        .Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    List<DockerContainer> containers = [];
    if (ids.Length > 0)
    {
        string[] inspectArgs = new string[ids.Length + 1];
        inspectArgs[0] = "inspect";
        Array.Copy(ids, 0, inspectArgs, 1, ids.Length);

        string inspectRaw = RunDocker(inspectArgs, TimeSpan.FromSeconds(20));
        containers = JsonSerializer.Deserialize(inspectRaw, DockerJsonContext.Default.ListDockerContainer)
            ?? [];
    }

    var sb = new StringBuilder(4096);
    sb.AppendLine("# HELP lab_docker_container_state Current Docker container lifecycle state (1 for active state).");
    sb.AppendLine("# TYPE lab_docker_container_state gauge");
    sb.AppendLine("# HELP lab_docker_container_health Current Docker container healthcheck status (healthy/unhealthy/starting/none).");
    sb.AppendLine("# TYPE lab_docker_container_health gauge");
    sb.AppendLine("# HELP lab_docker_container_restarts Docker container restart count.");
    sb.AppendLine("# TYPE lab_docker_container_restarts gauge");
    sb.AppendLine("# HELP lab_docker_collector_timestamp_seconds Unix timestamp of last successful Docker textfile collection.");
    sb.AppendLine("# TYPE lab_docker_collector_timestamp_seconds gauge");

    foreach (DockerContainer container in containers)
    {
        string rawName = (container.Name ?? string.Empty).TrimStart('/');
        string id = container.Id ?? string.Empty;
        string name = rawName.Length > 0
            ? rawName
            : (id.Length > 12 ? id[..12] : id);

        string project = string.Empty;
        string service = string.Empty;
        if (container.Config?.Labels is { } labels)
        {
            if (labels.TryGetValue("com.docker.compose.project", out string? p) && p is not null)
                project = p;
            if (labels.TryGetValue("com.docker.compose.service", out string? s) && s is not null)
                service = s;
        }

        string status = string.IsNullOrEmpty(container.State?.Status)
            ? "unknown"
            : container.State.Status.ToLowerInvariant();

        string health = string.IsNullOrEmpty(container.State?.Health?.Status)
            ? "none"
            : container.State.Health.Status.ToLowerInvariant();

        int restarts = container.RestartCount ?? 0;

        string baseLabels = $"container=\"{EscapeLabel(name)}\",project=\"{EscapeLabel(project)}\",service=\"{EscapeLabel(service)}\"";

        foreach (string state in states)
        {
            sb.Append("lab_docker_container_state{")
              .Append(baseLabels)
              .Append(",state=\"")
              .Append(state)
              .Append("\"} ")
              .Append(status == state ? '1' : '0')
              .Append('\n');
        }

        foreach (string h in healths)
        {
            sb.Append("lab_docker_container_health{")
              .Append(baseLabels)
              .Append(",health=\"")
              .Append(h)
              .Append("\"} ")
              .Append(health == h ? '1' : '0')
              .Append('\n');
        }

        sb.Append("lab_docker_container_restarts{")
          .Append(baseLabels)
          .Append("} ")
          .Append(restarts.ToString(CultureInfo.InvariantCulture))
          .Append('\n');
    }

    long unixNow = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
    sb.Append("lab_docker_collector_timestamp_seconds ")
      .Append(unixNow.ToString(CultureInfo.InvariantCulture))
      .Append('\n');

    return sb.ToString();
}

static string RunDocker(IEnumerable<string> arguments, TimeSpan timeout)
{
    var psi = new ProcessStartInfo
    {
        FileName = "docker",
        RedirectStandardOutput = true,
        RedirectStandardError = true,
        UseShellExecute = false,
        CreateNoWindow = true,
    };

    foreach (string arg in arguments)
    {
        psi.ArgumentList.Add(arg);
    }

    using Process process = Process.Start(psi)
        ?? throw new InvalidOperationException("Failed to start docker CLI.");

    Task<string> stdoutTask = process.StandardOutput.ReadToEndAsync();
    Task<string> stderrTask = process.StandardError.ReadToEndAsync();

    if (!process.WaitForExit((int)timeout.TotalMilliseconds))
    {
        try
        {
            process.Kill(entireProcessTree: true);
        }
        catch
        {
            // Best-effort cleanup on timeout.
        }

        throw new TimeoutException($"docker {string.Join(' ', arguments.Take(2))} timed out after {timeout.TotalSeconds:0}s.");
    }

    string stdout = stdoutTask.GetAwaiter().GetResult();
    string stderr = stderrTask.GetAwaiter().GetResult();

    if (process.ExitCode != 0)
    {
        string detail = string.IsNullOrWhiteSpace(stderr) ? $"exit code {process.ExitCode}" : stderr.Trim();
        throw new InvalidOperationException($"docker command failed: {detail}");
    }

    return stdout;
}

static string EscapeLabel(string value)
{
    return value
        .Replace("\\", "\\\\", StringComparison.Ordinal)
        .Replace("\"", "\\\"", StringComparison.Ordinal)
        .Replace("\r", " ", StringComparison.Ordinal)
        .Replace("\n", " ", StringComparison.Ordinal);
}

static void WriteAtomically(string outFile, string payload)
{
    string outDir = Path.GetDirectoryName(outFile)
        ?? throw new InvalidOperationException($"Invalid output path: {outFile}");

    Directory.CreateDirectory(outDir);

    string tmpFile = Path.Combine(outDir, $".{Path.GetFileName(outFile)}.{Guid.NewGuid():N}.tmp");
    try
    {
        // UTF-8 without BOM: Prometheus textfile collector rejects UTF-8 BOM.
        File.WriteAllText(tmpFile, payload, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));

        if (!RuntimeInformation.IsOSPlatform(OSPlatform.Windows))
        {
            File.SetUnixFileMode(
                tmpFile,
                UnixFileMode.UserRead | UnixFileMode.UserWrite |
                UnixFileMode.GroupRead | UnixFileMode.OtherRead);
        }

        File.Move(tmpFile, outFile, overwrite: true);
    }
    catch
    {
        if (File.Exists(tmpFile))
        {
            try
            {
                File.Delete(tmpFile);
            }
            catch
            {
                // Ignore cleanup errors to preserve original exception.
            }
        }

        throw;
    }
}

sealed class DockerContainer
{
    [JsonPropertyName("Id")]
    public string? Id { get; set; }

    [JsonPropertyName("Name")]
    public string? Name { get; set; }

    [JsonPropertyName("RestartCount")]
    public int? RestartCount { get; set; }

    [JsonPropertyName("Config")]
    public DockerConfig? Config { get; set; }

    [JsonPropertyName("State")]
    public DockerState? State { get; set; }
}

sealed class DockerConfig
{
    [JsonPropertyName("Labels")]
    public Dictionary<string, string>? Labels { get; set; }
}

sealed class DockerState
{
    [JsonPropertyName("Status")]
    public string? Status { get; set; }

    [JsonPropertyName("Health")]
    public DockerHealth? Health { get; set; }
}

sealed class DockerHealth
{
    [JsonPropertyName("Status")]
    public string? Status { get; set; }
}

[JsonSerializable(typeof(List<DockerContainer>))]
internal sealed partial class DockerJsonContext : JsonSerializerContext;
