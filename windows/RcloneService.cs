using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace GoogleDriveFolderMirrorTool;

public sealed record CommandResult(int ExitCode, string StdOut, string StdErr);

public static partial class RcloneService
{
    private static readonly HttpClient SharedHttp = CreateHttpClient();

    private static HttpClient CreateHttpClient()
    {
        var client = new HttpClient
        {
            Timeout = TimeSpan.FromSeconds(30)
        };
        client.DefaultRequestHeaders.UserAgent.ParseAdd($"Google-Drive-Folder-Mirror-Tool/{AppInfo.Version}");
        return client;
    }

    [GeneratedRegex(@"/folders/([a-zA-Z0-9_-]+)")]
    private static partial Regex FolderPathRegex();

    [GeneratedRegex(@"[\?&]id=([a-zA-Z0-9_-]+)")]
    private static partial Regex FolderQueryRegex();

    [GeneratedRegex(@"^[a-zA-Z0-9_-]{10,}$")]
    private static partial Regex ValidFolderIdRegex();

    [GeneratedRegex(@"^[a-zA-Z0-9_-]+$")]
    private static partial Regex ValidRemoteNameRegex();

    public static bool IsValidRemoteName(string name) =>
        !string.IsNullOrWhiteSpace(name) && ValidRemoteNameRegex().IsMatch(name.Trim());

    public static bool IsValidFolderId(string id) =>
        !string.IsNullOrWhiteSpace(id) && ValidFolderIdRegex().IsMatch(id.Trim());

    /// <summary>
    /// 從資料夾 ID 或完整 Google Drive 網址擷取 Folder ID
    /// </summary>
    public static string ExtractFolderId(string raw)
    {
        var trimmed = (raw ?? string.Empty).Trim();
        var m1 = FolderPathRegex().Match(trimmed);
        if (m1.Success) return m1.Groups[1].Value;

        var m2 = FolderQueryRegex().Match(trimmed);
        if (m2.Success) return m2.Groups[1].Value;

        return trimmed;
    }

    /// <summary>
    /// 清理資料夾名稱，移除 Windows 不允許的檔名字元與尾端空白／句點
    /// </summary>
    public static string SanitizeWindowsFolderName(string raw)
    {
        var trimmed = (raw ?? string.Empty).Trim();
        if (string.IsNullOrEmpty(trimmed)) return string.Empty;

        var invalid = Path.GetInvalidFileNameChars();
        var sb = new StringBuilder(trimmed.Length);
        foreach (var ch in trimmed)
        {
            if (Array.IndexOf(invalid, ch) >= 0 || ch is '<' or '>' or ':' or '"' or '/' or '\\' or '|' or '?' or '*')
            {
                sb.Append('-');
            }
            else
            {
                sb.Append(ch);
            }
        }

        var cleaned = sb.ToString().Trim().TrimEnd('.', ' ');
        if (cleaned is "." or ".." || string.IsNullOrWhiteSpace(cleaned))
            return string.Empty;

        // 避開 Windows 保留裝置名稱
        var upper = cleaned.ToUpperInvariant();
        string[] reserved = ["CON", "PRN", "AUX", "NUL",
            "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
            "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"];
        if (Array.IndexOf(reserved, upper) >= 0)
        {
            cleaned = $"_{cleaned}";
        }

        return cleaned;
    }

    /// <summary>
    /// 依序尋找可用的 rclone.exe：App 同目錄 -> %APPDATA%\...\bin -> winget/常見路徑 -> PATH
    /// </summary>
    public static string? FindRcloneExecutable()
    {
        var appDir = AppContext.BaseDirectory;
        var candidates = new List<string>
        {
            Path.Combine(appDir, "rclone.exe"),
            Path.Combine(NativeHelpers.LocalBinDirectory, "rclone.exe"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "rclone", "rclone.exe"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "rclone", "rclone.exe"),
        };

        var localPackages = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "Microsoft", "WinGet", "Links", "rclone.exe"
        );
        candidates.Add(localPackages);

        foreach (var path in candidates)
        {
            if (File.Exists(path)) return path;
        }

        // 從環境變數 PATH 搜尋
        var envPath = Environment.GetEnvironmentVariable("PATH") ?? string.Empty;
        foreach (var segment in envPath.Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            try
            {
                var full = Path.Combine(segment, "rclone.exe");
                if (File.Exists(full)) return full;
            }
            catch
            {
                // 忽略格式異常的 PATH 項目
            }
        }

        return null;
    }

    /// <summary>
    /// 自動從官方下載最新版 rclone.exe 並解壓至 %APPDATA%\GoogleDriveFolderMirrorTool\bin\
    /// </summary>
    public static async Task<string> DownloadAndInstallRcloneAsync(Action<string> log, CancellationToken ct = default)
    {
        log($"▶ 正在從官方下載 rclone：{AppInfo.RcloneWindowsZipUrl}");
        var tempZip = Path.Combine(Path.GetTempPath(), $"rclone_{Guid.NewGuid():N}.zip");
        var tempExtract = Path.Combine(Path.GetTempPath(), $"rclone_extract_{Guid.NewGuid():N}");

        try
        {
            using (var resp = await SharedHttp.GetAsync(AppInfo.RcloneWindowsZipUrl, HttpCompletionOption.ResponseHeadersRead, ct))
            {
                resp.EnsureSuccessStatusCode();
                await using var netStream = await resp.Content.ReadAsStreamAsync(ct);
                await using var fs = File.Create(tempZip);
                await netStream.CopyToAsync(fs, ct);
            }

            log("▶ 下載完成，正在解壓縮 rclone.exe…");
            Directory.CreateDirectory(tempExtract);
            ZipFile.ExtractToDirectory(tempZip, tempExtract, overwriteFiles: true);

            var foundExe = Directory.EnumerateFiles(tempExtract, "rclone.exe", SearchOption.AllDirectories).FirstOrDefault()
                ?? throw new FileNotFoundException("壓縮檔內找不到 rclone.exe");

            var destExe = Path.Combine(NativeHelpers.LocalBinDirectory, "rclone.exe");
            File.Copy(foundExe, destExe, overwrite: true);
            log($"✅ 已安裝 rclone.exe 至：{destExe}");
            return destExe;
        }
        finally
        {
            try { if (File.Exists(tempZip)) File.Delete(tempZip); } catch { }
            try { if (Directory.Exists(tempExtract)) Directory.Delete(tempExtract, true); } catch { }
        }
    }

    /// <summary>
    /// 執行快速命令（隱藏 CMD 黑視窗）
    /// </summary>
    public static async Task<CommandResult> RunQuickCommandAsync(
        string executable,
        IEnumerable<string> arguments,
        CancellationToken ct = default)
    {
        var psi = new ProcessStartInfo
        {
            FileName = executable,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8
        };
        foreach (var arg in arguments)
        {
            psi.ArgumentList.Add(arg);
        }

        using var proc = new Process { StartInfo = psi };
        proc.Start();

        var stdOutTask = proc.StandardOutput.ReadToEndAsync(ct);
        var stdErrTask = proc.StandardError.ReadToEndAsync(ct);

        await proc.WaitForExitAsync(ct);
        var stdOut = await stdOutTask;
        var stdErr = await stdErrTask;
        return new CommandResult(proc.ExitCode, stdOut, stdErr);
    }

    /// <summary>
    /// 透過 rclone config dump 取得最新 OAuth token，呼叫 Google Drive API v3 查詢資料夾真實名稱（含 403/429/5xx 退避重試）
    /// </summary>
    public static async Task<(string? Name, string? ErrorReason)> FetchGoogleDriveFolderNameAsync(
        string rclonePath,
        string remote,
        string folderId,
        CancellationToken ct = default)
    {
        string? accessToken;
        try
        {
            var dump = await RunQuickCommandAsync(rclonePath, ["config", "dump"], ct);
            if (dump.ExitCode != 0 || string.IsNullOrWhiteSpace(dump.StdOut))
                return (null, "無法讀取 OAuth Token");

            using var dumpDoc = JsonDocument.Parse(dump.StdOut);
            if (!dumpDoc.RootElement.TryGetProperty(remote, out var remoteCfg))
                return (null, "無法讀取帳號設定");
            if (!remoteCfg.TryGetProperty("token", out var tokenProp))
                return (null, "無法讀取 OAuth Token");

            var tokenStr = tokenProp.GetString();
            if (string.IsNullOrWhiteSpace(tokenStr))
                return (null, "無法讀取 OAuth Token");

            using var tokenDoc = JsonDocument.Parse(tokenStr);
            if (!tokenDoc.RootElement.TryGetProperty("access_token", out var accessTokenProp))
                return (null, "無法讀取 OAuth Token");

            accessToken = accessTokenProp.GetString();
            if (string.IsNullOrWhiteSpace(accessToken))
                return (null, "無法讀取 OAuth Token");
        }
        catch (Exception ex)
        {
            return (null, ex.Message);
        }

        var encodedId = Uri.EscapeDataString(folderId);
        var url = $"https://www.googleapis.com/drive/v3/files/{encodedId}?fields=id,name&supportsAllDrives=true";
        string? lastReason = null;

        for (int attempt = 1; attempt <= 3; attempt++)
        {
            bool shouldRetry = false;
            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Get, url);
                req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", accessToken);

                using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                cts.CancelAfter(TimeSpan.FromSeconds(10));

                using var resp = await SharedHttp.SendAsync(req, cts.Token);
                if (resp.IsSuccessStatusCode)
                {
                    var json = await resp.Content.ReadAsStringAsync(cts.Token);
                    using var fileDoc = JsonDocument.Parse(json);
                    if (fileDoc.RootElement.TryGetProperty("name", out var nameProp))
                    {
                        var safe = SanitizeWindowsFolderName(nameProp.GetString() ?? string.Empty);
                        if (!string.IsNullOrWhiteSpace(safe))
                            return (safe, null);
                    }
                    return (null, "API 未回傳資料夾名稱");
                }

                int code = (int)resp.StatusCode;
                if (code == 403 || code == 429 || code >= 500)
                {
                    shouldRetry = true;
                    lastReason = (code == 403 || code == 429)
                        ? $"Google Drive API 限速（HTTP {code}），建議於「進階傳輸參數」設定專屬 Client ID"
                        : $"Google Drive API 暫時異常（HTTP {code}）";
                }
                else
                {
                    lastReason = $"Google Drive API 回應 HTTP {code}";
                }
            }
            catch (Exception ex)
            {
                shouldRetry = true;
                lastReason = ex.Message;
            }

            if (shouldRetry && attempt < 3)
            {
                await Task.Delay(TimeSpan.FromSeconds(attempt), ct);
            }
            else
            {
                break;
            }
        }

        return (null, lastReason);
    }

    /// <summary>
    /// 檢查 GitHub Tags 是否有比目前版本更新的語意化版本
    /// </summary>
    public static async Task<string?> CheckLatestGitHubVersionAsync(CancellationToken ct = default)
    {
        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromSeconds(8));

            using var resp = await SharedHttp.GetAsync(AppInfo.TagsApiUrl, cts.Token);
            if (!resp.IsSuccessStatusCode) return null;

            var body = await resp.Content.ReadAsStringAsync(cts.Token);
            using var doc = JsonDocument.Parse(body);
            if (doc.RootElement.ValueKind != JsonValueKind.Array) return null;

            string? bestTag = null;
            foreach (var item in doc.RootElement.EnumerateArray())
            {
                if (!item.TryGetProperty("name", out var nameEl)) continue;
                var rawName = nameEl.GetString();
                if (string.IsNullOrWhiteSpace(rawName)) continue;

                // 同一個 repo 內共存 macOS (vX.Y.Z) 與 Windows (vX.Y.Z(win)) 的 Tags，僅比對尾端為 (win) 的 Windows Tag
                if (!rawName.EndsWith(AppInfo.TagSuffix, StringComparison.OrdinalIgnoreCase)) continue;
                var verPart = rawName[..^AppInfo.TagSuffix.Length];
                if (ParseSemVer(verPart) is null) continue;

                if (bestTag is null || IsVersionNewer(verPart, bestTag))
                {
                    bestTag = verPart;
                }
            }

            var currentNumeric = AppInfo.Version.EndsWith(AppInfo.TagSuffix, StringComparison.OrdinalIgnoreCase)
                ? AppInfo.Version[..^AppInfo.TagSuffix.Length]
                : AppInfo.Version;

            if (bestTag is not null && IsVersionNewer(bestTag, currentNumeric))
                return $"{bestTag}{AppInfo.TagSuffix}";

            return null;
        }
        catch
        {
            return null;
        }
    }

    public static int[]? ParseSemVer(string version)
    {
        var cleaned = (version ?? string.Empty).Trim().ToLowerInvariant();
        if (cleaned.StartsWith('v')) cleaned = cleaned[1..];
        var parts = cleaned.Split('.');
        if (parts.Length is < 2 or > 3) return null;

        var nums = new int[3];
        for (int i = 0; i < parts.Length; i++)
        {
            if (!int.TryParse(parts[i], out nums[i])) return null;
        }
        return nums;
    }

    public static bool IsVersionNewer(string lhs, string rhs)
    {
        var a = ParseSemVer(lhs);
        var b = ParseSemVer(rhs);
        if (a is null || b is null) return false;
        for (int i = 0; i < 3; i++)
        {
            if (a[i] != b[i]) return a[i] > b[i];
        }
        return false;
    }

    public static string FormatBytes(double bytes)
    {
        if (bytes < 1024) return $"{bytes:0} B";
        string[] units = ["KB", "MB", "GB", "TB", "PB"];
        double val = bytes / 1024.0;
        int idx = 0;
        while (val >= 1024.0 && idx < units.Length - 1)
        {
            val /= 1024.0;
            idx++;
        }
        return $"{val:0.0} {units[idx]}";
    }

    public static string FormatDuration(double seconds)
    {
        if (double.IsNaN(seconds) || double.IsInfinity(seconds) || seconds < 0) return "—";
        var ts = TimeSpan.FromSeconds(seconds);
        if (ts.TotalHours >= 1)
            return $"{(int)ts.TotalHours} 時 {ts.Minutes} 分";
        if (ts.TotalMinutes >= 1)
            return $"{ts.Minutes} 分 {ts.Seconds} 秒";
        return $"{ts.Seconds} 秒";
    }
}
