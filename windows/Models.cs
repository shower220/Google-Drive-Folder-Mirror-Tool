using System.Text.Json.Serialization;

namespace GoogleDriveFolderMirrorTool;

public static class AppInfo
{
    public const string Name = "Google Drive Folder Mirror Tool";
    public const string Version = "v2.14.0(win)";
    public const string RepoUrl = "https://github.com/shower220/Google-Drive-Folder-Mirror-Tool";
    public const string TagsApiUrl = "https://api.github.com/repos/shower220/Google-Drive-Folder-Mirror-Tool/tags?per_page=30";
    public const string TagSuffix = "(win)";
    public const string RcloneWindowsZipUrl = "https://downloads.rclone.org/rclone-current-windows-amd64.zip";
    public const string GoogleApiGuideUrl = "https://rclone.org/drive/#making-your-own-client-id";
}

public sealed class SharedOAuthClient
{
    [JsonPropertyName("clientID")]
    public string ClientId { get; set; } = string.Empty;

    [JsonPropertyName("clientSecret")]
    public string ClientSecret { get; set; } = string.Empty;
}

public enum TaskMode
{
    DryRun,
    Download,
    Check,
    Install,
    AddRemote
}

public static class TaskModeExtensions
{
    public static string ToDisplayName(this TaskMode mode) => mode switch
    {
        TaskMode.DryRun => "空跑測試",
        TaskMode.Download => "正式下載",
        TaskMode.Check => "漏檔驗證",
        TaskMode.Install => "安裝 rclone",
        TaskMode.AddRemote => "新增連線",
        _ => mode.ToString()
    };
}

public enum ValidationStatus
{
    Idle,
    Validating,
    Valid,
    Invalid
}

public sealed record ValidationResultState(
    ValidationStatus Status,
    string FolderId = "",
    string? FolderName = null,
    bool ClearTeamDrive = false,
    string ErrorMessage = ""
);

public sealed class MirrorHistoryItem
{
    [JsonPropertyName("folderID")]
    public string FolderId { get; set; } = string.Empty;

    [JsonPropertyName("folderName")]
    public string? FolderName { get; set; }

    [JsonPropertyName("remote")]
    public string Remote { get; set; } = string.Empty;

    [JsonPropertyName("localPath")]
    public string LocalPath { get; set; } = string.Empty;

    [JsonPropertyName("lastSuccessAt")]
    public DateTimeOffset LastSuccessAt { get; set; } = DateTimeOffset.Now;

    [JsonPropertyName("lastFileCount")]
    public int LastFileCount { get; set; }

    [JsonPropertyName("lastTotalBytesText")]
    public string LastTotalBytesText { get; set; } = "—";

    [JsonIgnore]
    public string DisplayTitle => string.IsNullOrWhiteSpace(FolderName)
        ? FolderId
        : $"{FolderName}  ({FolderId})";

    [JsonIgnore]
    public string FormattedDate => LastSuccessAt.ToLocalTime().ToString("yyyy/MM/dd HH:mm");

    [JsonIgnore]
    public string SummaryLine =>
        $"上次成功：{FormattedDate}  |  連線：{Remote}  |  {LastFileCount} 個檔案（{LastTotalBytesText}）";
}

public sealed class PendingDownloadJob
{
    [JsonPropertyName("folderID")]
    public string FolderId { get; set; } = string.Empty;

    [JsonPropertyName("folderName")]
    public string? FolderName { get; set; }

    [JsonPropertyName("remote")]
    public string Remote { get; set; } = string.Empty;

    [JsonPropertyName("localPath")]
    public string LocalPath { get; set; } = string.Empty;

    [JsonPropertyName("startedAt")]
    public DateTimeOffset StartedAt { get; set; } = DateTimeOffset.Now;

    [JsonPropertyName("lastUpdatedAt")]
    public DateTimeOffset LastUpdatedAt { get; set; } = DateTimeOffset.Now;

    [JsonPropertyName("lastFileCount")]
    public int LastFileCount { get; set; }

    [JsonPropertyName("lastTotalFiles")]
    public int LastTotalFiles { get; set; }

    [JsonPropertyName("lastTransferredBytesText")]
    public string LastTransferredBytesText { get; set; } = "0 B";

    [JsonPropertyName("lastTotalBytesText")]
    public string LastTotalBytesText { get; set; } = "—";

    [JsonPropertyName("autoCheckAfterDownload")]
    public bool AutoCheckAfterDownload { get; set; } = true;

    [JsonPropertyName("transfers")]
    public int Transfers { get; set; } = 6;

    [JsonPropertyName("checkers")]
    public int Checkers { get; set; } = 8;

    [JsonPropertyName("tpsLimit")]
    public int TpsLimit { get; set; } = 8;
}
