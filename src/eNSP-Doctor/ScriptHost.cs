using System.Diagnostics;
using System.Reflection;
using System.Text;
using System.Text.Json;

namespace EnspDoctor;

/// <summary>脚本释放与 PowerShell 子进程交互（-GuiMode 行协议）。</summary>
internal static class ScriptHost
{
    public static string Version =>
        Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "7.2.0";

    /// <summary>%ProgramData%\eNSP-Doctor\scripts</summary>
    public static string ScriptsDir => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
        "eNSP-Doctor", "scripts");

    /// <summary>把内嵌脚本释放到 ScriptsDir；版本不一致时整体覆盖（旧版升级）。</summary>
    public static void EnsureScriptsExtracted()
    {
        Directory.CreateDirectory(ScriptsDir);
        var versionFile = Path.Combine(ScriptsDir, ".gui-version");
        var current = File.Exists(versionFile) ? File.ReadAllText(versionFile).Trim() : "";
        var asm = Assembly.GetExecutingAssembly();
        foreach (var name in asm.GetManifestResourceNames())
        {
            if (!name.StartsWith("scripts/", StringComparison.Ordinal)) continue;
            var rel = name["scripts/".Length..].Replace('/', Path.DirectorySeparatorChar);
            var dest = Path.Combine(ScriptsDir, rel);
            Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
            using var src = asm.GetManifestResourceStream(name)!;
            using var ms = new MemoryStream();
            src.CopyTo(ms);
            var bytes = ms.ToArray();
            // 版本相同且内容一致则跳过，避免每次启动重写（也保留用户放的 installers）
            if (current == Version && File.Exists(dest) &&
                new FileInfo(dest).Length == bytes.Length &&
                File.ReadAllBytes(dest).AsSpan().SequenceEqual(bytes))
                continue;
            try { File.WriteAllBytes(dest, bytes); }
            catch { /* 单个文件释放失败（如中文名在异常区域设置下）不阻断主流程，
                       核心脚本 Invoke-eNSPAutoFix.ps1/eNSP-Doctor.ps1 为英文名 */ }
        }
        Directory.CreateDirectory(Path.Combine(ScriptsDir, "installers"));
        File.WriteAllText(versionFile, Version);
    }
}

internal sealed record ConfirmRequest(string Level, string Title, string What, string Impact, string Rollback);
internal sealed record CheckItem(string Id, string Name, string Status, string Level, string StatusText, string Evidence, string Action);

internal sealed class ScriptRunner
{
    public event Action<string>? OutputLine;
    public event Func<ConfirmRequest, bool>? ConfirmRequested;   // true=执行
    public event Func<ConfirmRequest, bool>? RestartRequested;   // true=立即重启
    public event Action<int>? TierReported;
    public event Action<string, string>? ReportReady;            // json, html
    public event Action? WaitReboot;

    private Process? _proc;

    public bool IsRunning => _proc is { HasExited: false };

    public async Task<int> RunAsync(bool checkOnly, string route, bool unattended = false)
    {
        var script = Path.Combine(ScriptHost.ScriptsDir, "Invoke-eNSPAutoFix.ps1");
        var args = new StringBuilder("-GuiMode");
        if (checkOnly) args.Append(" -CheckOnly");
        if (route is "Original" or "Shim") args.Append($" -Route {route}");
        if (unattended) args.Append(" -Unattended");
        // 用 -Command 设 UTF-8 输出，避免 PS 5.1 重定向时中文乱码；单引号路径转义
        var command = "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; " +
                      $"& '{script.Replace("'", "''")}' {args}";
        var psi = new ProcessStartInfo
        {
            FileName = "powershell.exe",
            Arguments = $"-NoProfile -ExecutionPolicy Bypass -Command \"{command.Replace("\"", "\\\"")}\"",
            WorkingDirectory = ScriptHost.ScriptsDir,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        _proc = new Process { StartInfo = psi, EnableRaisingEvents = true };
        _proc.Start();
        var stderrTask = Task.Run(async () =>
        {
            string? line;
            while ((line = await _proc.StandardError.ReadLineAsync()) != null)
                OutputLine?.Invoke(line);
        });
        string? line;
        while ((line = await _proc.StandardOutput.ReadLineAsync()) != null)
            HandleLine(line);
        await _proc.WaitForExitAsync();
        await stderrTask;
        return _proc.ExitCode;
    }

    private void HandleLine(string line)
    {
        if (line.StartsWith("@@CONFIRM@@", StringComparison.Ordinal))
        {
            var req = ParseConfirm(line["@@CONFIRM@@".Length..]);
            var yes = req != null && (ConfirmRequested?.Invoke(req) ?? false);
            WriteAnswer(yes ? "YES" : "NO");
            return;
        }
        if (line.StartsWith("@@RESTART@@", StringComparison.Ordinal))
        {
            var req = ParseConfirm(line["@@RESTART@@".Length..]);
            var yes = req != null && (RestartRequested?.Invoke(req) ?? false);
            WriteAnswer(yes ? "RESTART" : "LATER");
            return;
        }
        if (line.StartsWith("@@TIER@@", StringComparison.Ordinal))
        {
            if (int.TryParse(line["@@TIER@@".Length..].Trim(), out var tier))
                TierReported?.Invoke(tier);
            return;
        }
        if (line.StartsWith("@@REPORT@@", StringComparison.Ordinal))
        {
            var parts = line["@@REPORT@@".Length..].Split('|');
            if (parts.Length >= 2) ReportReady?.Invoke(parts[0].Trim(), parts[1].Trim());
            return;
        }
        if (line.StartsWith("@@WAITREBOOT@@", StringComparison.Ordinal))
        {
            WaitReboot?.Invoke();
            return;
        }
        if (line.StartsWith("@@LOG@@", StringComparison.Ordinal)) return;
        OutputLine?.Invoke(line);
    }

    private void WriteAnswer(string answer)
    {
        try
        {
            _proc?.StandardInput.WriteLine(answer);
            _proc?.StandardInput.Flush();
        }
        catch { /* 子进程已退出 */ }
    }

    private static ConfirmRequest? ParseConfirm(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var r = doc.RootElement;
            string Get(string key) =>
                r.TryGetProperty(key, out var v) ? v.GetString() ?? "" : "";
            return new ConfirmRequest(Get("level"), Get("title"), Get("what"), Get("impact"), Get("rollback"));
        }
        catch { return null; }
    }

    /// <summary>解析 autofix JSON 报告的 Checks 数组。</summary>
    public static (int Tier, List<CheckItem> Checks) LoadReport(string jsonPath)
    {
        using var doc = JsonDocument.Parse(File.ReadAllText(jsonPath));
        var root = doc.RootElement;
        var tier = root.TryGetProperty("Tier", out var t) ? t.GetInt32() : 0;
        var checks = new List<CheckItem>();
        if (root.TryGetProperty("Checks", out var arr))
        {
            foreach (var c in arr.EnumerateArray())
            {
                string Get(string key) =>
                    c.TryGetProperty(key, out var v) ? v.GetString() ?? "" : "";
                checks.Add(new CheckItem(Get("Id"), Get("Name"), Get("Status"),
                    Get("Level"), Get("StatusText"), Get("Evidence"), Get("Action")));
            }
        }
        return (tier, checks);
    }
}
