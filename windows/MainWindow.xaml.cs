using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Media;

namespace GoogleDriveFolderMirrorTool;

public partial class MainWindow : Window
{
    private const int MaxLogLines = 400;

    private string? _rclonePath;
    private List<string> _remotes = [];
    private string _selectedRemote = string.Empty;
    private string _localPath = string.Empty;
    private ValidationResultState _validationState = new(ValidationStatus.Idle);
    private List<MirrorHistoryItem> _historyItems = [];
    private PendingDownloadJob? _pendingJob;
    private bool _hasPromptedPendingJob;
    private string? _activeLogFilePath;
    private StreamWriter? _logWriter;
    private readonly Queue<string> _logQueue = new();

    private Process? _currentProcess;
    private bool _isRunning;
    private bool _stopRequested;
    private TaskMode? _currentMode;
    private int _transferredFilesCount;
    private int _totalFilesCount;
    private string _transferredBytesText = "0 B";
    private string _totalBytesText = "—";
    private DateTimeOffset _lastPendingSaveAt = DateTimeOffset.MinValue;
    private CancellationTokenSource? _installCts;
    private bool _suppressRemoteChange;
    private bool _isLogExpanded;
    private bool _isAdvancedExpanded;
    private string _sharedClientId = string.Empty;
    private string _sharedClientSecret = string.Empty;

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true
    };

    private static string HistoryFilePath => Path.Combine(NativeHelpers.AppDataDirectory, "history.json");
    private static string PendingJobFilePath => Path.Combine(NativeHelpers.AppDataDirectory, "pending_job.json");
    private static string OAuthClientFilePath => Path.Combine(NativeHelpers.AppDataDirectory, "oauth_client.json");

    private bool HasValidSharedOAuthClient =>
        !string.IsNullOrWhiteSpace(_sharedClientId) && !string.IsNullOrWhiteSpace(_sharedClientSecret);

    public MainWindow()
    {
        InitializeComponent();
        VersionBadgeText.Text = AppInfo.Version;
        AppendLog($"[{AppInfo.Name} Windows GUI] 啟動版本: {AppInfo.Version}");

        LoadHistory();
        LoadPendingJob();
        LoadSharedOAuthClient();
        RefreshHistoryLogsSize();
        UpdateActionButtonsState();

        Loaded += async (_, _) =>
        {
            await RefreshEnvironmentAsync();
            _ = CheckForUpdatesAsync();
        };
    }

    // MARK: - 本機共用 Google API 憑證 (oauth_client.json)

    private void LoadSharedOAuthClient()
    {
        try
        {
            if (!File.Exists(OAuthClientFilePath))
            {
                _sharedClientId = string.Empty;
                _sharedClientSecret = string.Empty;
            }
            else
            {
                var json = File.ReadAllText(OAuthClientFilePath, Encoding.UTF8);
                var saved = JsonSerializer.Deserialize<SharedOAuthClient>(json);
                _sharedClientId = saved?.ClientId?.Trim() ?? string.Empty;
                _sharedClientSecret = saved?.ClientSecret?.Trim() ?? string.Empty;
            }
        }
        catch
        {
            _sharedClientId = string.Empty;
            _sharedClientSecret = string.Empty;
        }

        SharedClientIdTextBox.Text = _sharedClientId;
        SharedClientSecretBox.Password = _sharedClientSecret;
        UpdateSharedCredsStatusText();
    }

    private void UpdateSharedCredsStatusText()
    {
        if (HasValidSharedOAuthClient)
        {
            SharedCredsStatusText.Text = "✅ 已設定共用憑證（新增連線時會自動套用）";
            SharedCredsStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(22, 163, 74));
        }
        else
        {
            SharedCredsStatusText.Text = "未設定（使用預設 rclone 共用金鑰）";
            SharedCredsStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(100, 116, 139));
        }
    }

    private async void SaveSharedCredsButton_Click(object sender, RoutedEventArgs e)
    {
        var cid = SharedClientIdTextBox.Text.Trim();
        var csecret = SharedClientSecretBox.Password.Trim();

        if (string.IsNullOrEmpty(cid) && string.IsNullOrEmpty(csecret))
        {
            ClearSharedCredsButton_Click(sender, e);
            return;
        }
        if (string.IsNullOrEmpty(cid) || string.IsNullOrEmpty(csecret))
        {
            SetBanner("共用憑證欄位未填完整", "請同時填寫 Client ID 與 Client Secret，或兩欄都留空清除。", BannerTone.Warning);
            return;
        }

        try
        {
            var payload = new SharedOAuthClient { ClientId = cid, ClientSecret = csecret };
            var json = JsonSerializer.Serialize(payload, JsonOptions);
            File.WriteAllText(OAuthClientFilePath, json, Encoding.UTF8);
            _sharedClientId = cid;
            _sharedClientSecret = csecret;
            UpdateSharedCredsStatusText();
            AppendLog("✅ 已儲存本機共用 Google API 憑證（之後新增連線會自動套用）。");
            SetBanner("共用憑證已儲存", "之後新增 Google Drive 連線時會自動套用這組憑證。", BannerTone.Success);
            await CheckAndPromptApplyOAuthToSelectedRemoteAsync(cid, csecret);
        }
        catch (Exception ex)
        {
            SetBanner("儲存憑證失敗", ex.Message, BannerTone.Error);
            AppendLog($"❌ 儲存共用憑證失敗：{ex.Message}");
        }
    }

    private async Task CheckAndPromptApplyOAuthToSelectedRemoteAsync(string clientId, string clientSecret)
    {
        var remote = RemoteComboBox.SelectedItem as string;
        if (string.IsNullOrWhiteSpace(_rclonePath) || string.IsNullOrWhiteSpace(remote)) return;

        if (_isRunning)
        {
            AppendLog($"ℹ️ 目前有任務執行中，已先儲存共用憑證；待任務結束後可再次點擊「儲存」以套用至現有連線「{remote}」。");
            return;
        }

        try
        {
            var dump = await RcloneService.RunQuickCommandAsync(_rclonePath, ["config", "dump"]);
            if (dump.ExitCode != 0 || string.IsNullOrWhiteSpace(dump.StdOut)) return;

            using var doc = JsonDocument.Parse(dump.StdOut);
            if (!doc.RootElement.TryGetProperty(remote, out var cfg)) return;

            var currentCid = cfg.TryGetProperty("client_id", out var cidProp)
                ? (cidProp.GetString() ?? string.Empty).Trim()
                : string.Empty;
            if (string.Equals(currentCid, clientId, StringComparison.Ordinal)) return;

            var answer = System.Windows.MessageBox.Show(
                this,
                $"已儲存本機共用 Google API 憑證！\n偵測到目前的連線「{remote}」尚未套用這組 Client ID。\n\n是否要立即更新並開啟瀏覽器重新授權？（無需刪除重建，且記得先確認該 Gmail 已加入 Google Cloud 的 Test users。）",
                "套用共用憑證至現有連線？",
                MessageBoxButton.YesNo,
                MessageBoxImage.Question);

            if (answer != MessageBoxResult.Yes) return;

            SetBanner("正在套用憑證並開啟瀏覽器重新授權…", $"請在自動開啟的瀏覽器頁面中完成「{remote}」的 Google 帳號授權。", BannerTone.Info);
            AppendLog($"▶ 正在將共用 client_id 套用至現有連線「{remote}」，等待瀏覽器重新授權…");

            var res = await RcloneService.RunQuickCommandAsync(_rclonePath, [
                "config", "update", remote,
                $"client_id={clientId}",
                $"client_secret={clientSecret}"
            ]);

            if (res.ExitCode == 0)
            {
                SetBanner("已套用專屬 Client ID", $"連線「{remote}」已更新完成並重新授權。", BannerTone.Success);
                AppendLog($"✅ 已將共用 client_id 套用至現有連線「{remote}」並完成重新授權。");
            }
            else
            {
                var msg = string.IsNullOrWhiteSpace(res.StdErr)
                    ? "請確認 Google Cloud OAuth 同意畫面已將此 Gmail 加入 Test users。"
                    : res.StdErr.Trim();
                SetBanner("套用共用憑證失敗", msg, BannerTone.Error);
                AppendLog($"❌ 套用共用憑證至「{remote}」失敗：{msg}");
            }
        }
        catch (Exception ex)
        {
            AppendLog($"⚠️ 檢查現有連線憑證狀態時發生錯誤：{ex.Message}");
        }
    }

    private void ClearSharedCredsButton_Click(object sender, RoutedEventArgs e)
    {
        _sharedClientId = string.Empty;
        _sharedClientSecret = string.Empty;
        SharedClientIdTextBox.Text = string.Empty;
        SharedClientSecretBox.Password = string.Empty;
        try
        {
            if (File.Exists(OAuthClientFilePath)) File.Delete(OAuthClientFilePath);
        }
        catch { }
        UpdateSharedCredsStatusText();
        AppendLog("ℹ️ 已清除本機共用憑證，之後新增連線將使用預設 rclone 共用金鑰。");
    }

    private void GoogleApiGuideButton_Click(object sender, RoutedEventArgs e)
    {
        NativeHelpers.OpenUrl(AppInfo.GoogleApiGuideUrl);
    }

    // MARK: - GitHub 更新檢查

    private async Task CheckForUpdatesAsync()
    {
        var newest = await RcloneService.CheckLatestGitHubVersionAsync();
        if (string.IsNullOrWhiteSpace(newest)) return;

        UpdateAvailableText.Text = "GitHub 有更新 ↗";
        UpdateAvailableButton.ToolTip = $"偵測到新版本 {newest}（目前版本：{AppInfo.Version}）";
        UpdateAvailableButton.Visibility = Visibility.Visible;
        AppendLog($"🔔 GitHub 有新版本：{newest}（目前版本：{AppInfo.Version}）");
    }

    private void UpdateAvailableButton_Click(object sender, RoutedEventArgs e)
    {
        NativeHelpers.OpenUrl(AppInfo.RepoUrl);
    }

    // MARK: - 歷史紀錄與未完成任務

    private void LoadHistory()
    {
        try
        {
            if (!File.Exists(HistoryFilePath))
            {
                _historyItems = [];
                return;
            }
            var json = File.ReadAllText(HistoryFilePath, Encoding.UTF8);
            _historyItems = (JsonSerializer.Deserialize<List<MirrorHistoryItem>>(json) ?? [])
                .OrderByDescending(i => i.LastSuccessAt)
                .ToList();
        }
        catch
        {
            _historyItems = [];
        }
    }

    private void SaveHistory()
    {
        try
        {
            var json = JsonSerializer.Serialize(_historyItems, JsonOptions);
            File.WriteAllText(HistoryFilePath, json, Encoding.UTF8);
        }
        catch { }
    }

    private void RecordSuccessfulDownload(
        string folderId,
        string? folderName,
        string remote,
        string baseLocalPath,
        int fileCount,
        string totalBytesText)
    {
        _historyItems.RemoveAll(i => i.FolderId == folderId);
        _historyItems.Insert(0, new MirrorHistoryItem
        {
            FolderId = folderId,
            FolderName = folderName,
            Remote = remote,
            LocalPath = baseLocalPath,
            LastSuccessAt = DateTimeOffset.Now,
            LastFileCount = fileCount,
            LastTotalBytesText = totalBytesText
        });
        SaveHistory();
        UpdateMatchedHistoryHint();
    }

    private void LoadPendingJob()
    {
        try
        {
            if (!File.Exists(PendingJobFilePath))
            {
                _pendingJob = null;
                return;
            }
            var json = File.ReadAllText(PendingJobFilePath, Encoding.UTF8);
            _pendingJob = JsonSerializer.Deserialize<PendingDownloadJob>(json);
        }
        catch
        {
            _pendingJob = null;
        }
    }

    private void SavePendingJob(PendingDownloadJob job)
    {
        _pendingJob = job;
        try
        {
            var json = JsonSerializer.Serialize(job, JsonOptions);
            File.WriteAllText(PendingJobFilePath, json, Encoding.UTF8);
        }
        catch { }
    }

    private void ClearPendingJob()
    {
        _pendingJob = null;
        try
        {
            if (File.Exists(PendingJobFilePath)) File.Delete(PendingJobFilePath);
        }
        catch { }
    }

    private void UpdatePendingProgressIfNeeded()
    {
        if (_currentMode != TaskMode.Download || _pendingJob is null) return;
        var now = DateTimeOffset.Now;
        if ((now - _lastPendingSaveAt).TotalSeconds < 5.0) return;
        _lastPendingSaveAt = now;

        _pendingJob.LastUpdatedAt = now;
        _pendingJob.LastFileCount = _transferredFilesCount;
        _pendingJob.LastTotalFiles = _totalFilesCount;
        _pendingJob.LastTransferredBytesText = _transferredBytesText;
        _pendingJob.LastTotalBytesText = _totalBytesText;
        SavePendingJob(_pendingJob);
    }

    private MirrorHistoryItem? GetMatchedHistory()
    {
        var fid = RcloneService.ExtractFolderId(FolderIdTextBox.Text);
        if (string.IsNullOrWhiteSpace(fid)) return null;
        return _historyItems.FirstOrDefault(i => i.FolderId == fid);
    }

    private void UpdateMatchedHistoryHint()
    {
        var matched = GetMatchedHistory();
        if (matched is null)
        {
            MatchedHistoryBanner.Visibility = Visibility.Collapsed;
            return;
        }

        var label = string.IsNullOrWhiteSpace(matched.FolderName) ? matched.FolderId : matched.FolderName;
        MatchedHistoryText.Text = $"📌 曾於 {matched.FormattedDate} 下載成功「{label}」（{matched.LastFileCount} 檔 / {matched.LastTotalBytesText}）";
        MatchedHistoryBanner.Visibility = Visibility.Visible;
    }

    private void ApplyHistoryItem(MirrorHistoryItem item)
    {
        FolderIdTextBox.Text = item.FolderId;
        SetLocalPath(item.LocalPath);
        if (_remotes.Contains(item.Remote))
        {
            _selectedRemote = item.Remote;
            _suppressRemoteChange = true;
            RemoteComboBox.SelectedItem = item.Remote;
            _suppressRemoteChange = false;
        }
        SetValidationState(new ValidationResultState(ValidationStatus.Idle));
        AppendLog($"已帶入歷史紀錄：{item.FolderId}（上次成功：{item.FormattedDate}）");
    }

    // MARK: - 環境偵測

    private async Task RefreshEnvironmentAsync()
    {
        RcloneStatusText.Text = "檢查中…";
        RcloneStatusText.Foreground = System.Windows.Media.Brushes.SlateGray;

        var found = await Task.Run(RcloneService.FindRcloneExecutable);
        var ver = "未安裝";
        List<string> remotes = [];

        if (found is not null)
        {
            var verRes = await RcloneService.RunQuickCommandAsync(found, ["--version"]);
            var firstLine = verRes.StdOut.Split('\n', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault()?.Trim();
            ver = string.IsNullOrWhiteSpace(firstLine) ? "已安裝" : firstLine;

            var remRes = await RcloneService.RunQuickCommandAsync(found, ["listremotes"]);
            remotes = remRes.StdOut
                .Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries)
                .Select(r => r.Trim().TrimEnd(':'))
                .Where(r => !string.IsNullOrWhiteSpace(r))
                .ToList();
        }

        _rclonePath = found;
        _remotes = remotes;

        _suppressRemoteChange = true;
        RemoteComboBox.ItemsSource = null;
        RemoteComboBox.ItemsSource = _remotes;
        if (!_remotes.Contains(_selectedRemote))
        {
            _selectedRemote = _remotes.FirstOrDefault() ?? string.Empty;
        }
        RemoteComboBox.SelectedItem = string.IsNullOrEmpty(_selectedRemote) ? null : _selectedRemote;
        _suppressRemoteChange = false;

        if (found is null)
        {
            RcloneStatusText.Text = "未安裝（可點擊右側按鈕自動下載安裝）";
            RcloneStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(220, 38, 38));
            InstallRcloneButton.Visibility = Visibility.Visible;
            SetBanner("尚未偵測到 rclone.exe", "請點擊「下載並安裝 rclone」，程式會自動從官方下載並放置到專屬目錄。", BannerTone.Warning);
        }
        else
        {
            RcloneStatusText.Text = $"已就緒 — {ver}";
            RcloneStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(22, 163, 74));
            InstallRcloneButton.Visibility = Visibility.Collapsed;
            AppendLog($"✅ 偵測到 rclone：{found}（{ver}）");
        }

        UpdateActionButtonsState();

        // 若有未完成任務，啟動後自動詢問一次
        if (!_hasPromptedPendingJob && _pendingJob is not null && found is not null && remotes.Count > 0)
        {
            _hasPromptedPendingJob = true;
            PromptResumePendingJob(_pendingJob);
        }
    }

    private void PromptResumePendingJob(PendingDownloadJob job)
    {
        var label = string.IsNullOrWhiteSpace(job.FolderName) ? job.FolderId : $"{job.FolderName} ({job.FolderId})";
        var msg =
            $"偵測到上次有尚未完成的下載任務：\n\n" +
            $"• 來源：{label}\n" +
            $"• 目的：{job.LocalPath}\n" +
            $"• 上次紀錄進度：{job.LastFileCount} / {job.LastTotalFiles} 檔（{job.LastTransferredBytesText} / {job.LastTotalBytesText}）\n\n" +
            $"是否要立即繼續斷點續傳？\n" +
            $"（選「否」可保留紀錄稍後再說，選「取消」則清除這筆未完成紀錄）";

        var result = System.Windows.MessageBox.Show(
            this,
            msg,
            "發現未完成的下載任務",
            MessageBoxButton.YesNoCancel,
            MessageBoxImage.Question
        );

        if (result == MessageBoxResult.Yes)
        {
            FolderIdTextBox.Text = job.FolderId;
            SetLocalPath(job.LocalPath);
            if (_remotes.Contains(job.Remote))
            {
                _selectedRemote = job.Remote;
                _suppressRemoteChange = true;
                RemoteComboBox.SelectedItem = job.Remote;
                _suppressRemoteChange = false;
            }
            AutoCheckBox.IsChecked = job.AutoCheckAfterDownload;
            TransfersTextBox.Text = job.Transfers.ToString();
            CheckersTextBox.Text = job.Checkers.ToString();
            TpsLimitTextBox.Text = job.TpsLimit.ToString();
            AppendLog($"▶ 準備續傳上次未完成的任務：{job.FolderId} → {job.LocalPath}");
            _ = ValidateAndStartAsync(dryRun: false);
        }
        else if (result == MessageBoxResult.Cancel)
        {
            ClearPendingJob();
            AppendLog("已清除未完成任務紀錄。");
        }
    }

    // MARK: - 安裝 rclone 與帳號管理

    private async void InstallRcloneButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isRunning) return;
        _isRunning = true;
        _currentMode = TaskMode.Install;
        _stopRequested = false;
        _installCts = new CancellationTokenSource();
        UpdateActionButtonsState();
        SetBanner("正在下載並安裝 rclone…", "會自動從官方下載 Windows x64 版並解壓至 %APPDATA%\\GoogleDriveFolderMirrorTool\\bin\\", BannerTone.Info);
        MainProgressBar.IsIndeterminate = true;

        try
        {
            await RcloneService.DownloadAndInstallRcloneAsync(msg => Dispatcher.Invoke(() => AppendLog(msg)), _installCts.Token);
            SetBanner("rclone 安裝完成", "接著請點擊「新增連線」完成 Google Drive 瀏覽器授權。", BannerTone.Success);
            NativeHelpers.ShowBalloonNotification($"{AppInfo.Name} ({AppInfo.Version})", "rclone 安裝完成，請新增 Google Drive 連線。");
        }
        catch (OperationCanceledException)
        {
            SetBanner("已取消安裝 rclone", "隨時可重新點擊「下載並安裝 rclone」。", BannerTone.Warning);
            AppendLog("⏹ 已取消安裝 rclone。");
        }
        catch (Exception ex)
        {
            SetBanner("rclone 安裝失敗", ex.Message, BannerTone.Error);
            AppendLog($"❌ 安裝 rclone 失敗：{ex.Message}");
        }
        finally
        {
            MainProgressBar.IsIndeterminate = false;
            _installCts?.Dispose();
            _installCts = null;
            _isRunning = false;
            _currentMode = null;
            await RefreshEnvironmentAsync();
        }
    }

    private async void AddRemoteButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isRunning || _rclonePath is null) return;
        var dlg = new AddRemoteWindow(HasValidSharedOAuthClient) { Owner = this };
        if (dlg.ShowDialog() != true) return;

        var scope = dlg.ReadOnlyScope ? "drive.readonly" : "drive";
        var cid = _sharedClientId.Trim();
        var csecret = _sharedClientSecret.Trim();
        if (string.IsNullOrEmpty(cid) != string.IsNullOrEmpty(csecret))
        {
            SetBanner("共用憑證欄位未填完整", "請在「進階傳輸參數」同時填寫 Client ID 與 Client Secret，或兩欄都留空使用預設。", BannerTone.Warning);
            return;
        }

        var createArgs = new List<string> { "config", "create", dlg.RemoteName, "drive", $"scope={scope}" };
        if (!string.IsNullOrEmpty(cid) && !string.IsNullOrEmpty(csecret))
        {
            createArgs.Add($"client_id={cid}");
            createArgs.Add($"client_secret={csecret}");
            AppendLog($"▶ 新增連線「{dlg.RemoteName}」(權限: {scope}，套用本機共用 client_id)，等待瀏覽器授權…");
        }
        else
        {
            AppendLog($"▶ 新增連線「{dlg.RemoteName}」(權限: {scope})，等待瀏覽器授權…");
        }

        PrepareRun(TaskMode.AddRemote, "正在開啟瀏覽器進行 Google 授權…", "請在彈出的瀏覽器視窗登入 Google 帳號並按「允許」。");

        var code = await RunStreamingProcessAsync(
            _rclonePath,
            createArgs,
            parseRcloneJson: false
        );

        FinishRun();
        if (code == 0)
        {
            _selectedRemote = dlg.RemoteName;
            SetValidationState(new ValidationResultState(ValidationStatus.Idle));
            SetBanner($"連線「{dlg.RemoteName}」授權成功", "現在可以貼上 Google Drive 資料夾 ID 並點擊「驗證並測試」。", BannerTone.Success);
            AppendLog($"✅ 連線「{dlg.RemoteName}」設定完成！");
            NativeHelpers.ShowBalloonNotification($"{AppInfo.Name} ({AppInfo.Version})", $"Google Drive 連線「{dlg.RemoteName}」設定完成！");
            await RefreshEnvironmentAsync();
        }
        else
        {
            SetBanner($"授權未完成（代碼: {code}）", "請查看下方紀錄視窗，或重新點擊「新增連線」。", BannerTone.Error);
        }
    }

    private async void DeleteRemoteButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isRunning || _rclonePath is null || string.IsNullOrWhiteSpace(_selectedRemote)) return;
        var target = _selectedRemote;

        var confirm = System.Windows.MessageBox.Show(
            this,
            $"確定要刪除本機連線「{target}」嗎？\n\n（只會移除本機授權設定，不會刪除雲端上的任何檔案。）",
            "確認刪除連線",
            MessageBoxButton.YesNo,
            MessageBoxImage.Warning
        );
        if (confirm != MessageBoxResult.Yes) return;

        AppendLog($"▶ 正在刪除連線「{target}」…");
        var res = await RcloneService.RunQuickCommandAsync(_rclonePath, ["config", "delete", target]);
        if (res.ExitCode == 0)
        {
            _selectedRemote = string.Empty;
            SetValidationState(new ValidationResultState(ValidationStatus.Idle));
            SetBanner($"已刪除連線「{target}」", "本機授權已移除（不會影響任何雲端檔案）。", BannerTone.Neutral);
            AppendLog($"✅ 已刪除連線「{target}」。");
            await RefreshEnvironmentAsync();
        }
        else
        {
            SetBanner($"刪除連線失敗（代碼: {res.ExitCode}）", res.StdErr.Trim(), BannerTone.Error);
            AppendLog($"❌ 刪除連線「{target}」失敗：{res.StdErr.Trim()}");
        }
    }

    // MARK: - 驗證、空跑測試、下載、漏檔檢查

    private async Task ValidateAndStartAsync(bool dryRun)
    {
        if (_isRunning || _validationState.Status == ValidationStatus.Validating) return;

        if (_validationState.Status == ValidationStatus.Valid)
        {
            await StartCopyAsync(dryRun);
            return;
        }

        var ok = await ValidateFolderAsync();
        if (ok)
        {
            await StartCopyAsync(dryRun);
        }
    }

    private async Task<bool> ValidateFolderAsync()
    {
        if (_rclonePath is null)
        {
            SetValidationState(new ValidationResultState(ValidationStatus.Invalid, ErrorMessage: "尚未安裝 rclone"));
            return false;
        }
        if (string.IsNullOrWhiteSpace(_selectedRemote))
        {
            SetValidationState(new ValidationResultState(ValidationStatus.Invalid, ErrorMessage: "請先新增或選擇 Google Drive 連線"));
            return false;
        }

        var fid = RcloneService.ExtractFolderId(FolderIdTextBox.Text);
        if (!RcloneService.IsValidFolderId(fid))
        {
            SetValidationState(new ValidationResultState(ValidationStatus.Invalid, ErrorMessage: "ID 格式不正確，請貼上資料夾 ID 或包含 /folders/ID 的網址"));
            return false;
        }

        var remote = _selectedRemote;
        SetValidationState(new ValidationResultState(ValidationStatus.Validating, FolderId: fid));
        SetBanner("正在驗證資料夾 ID…", $"正在確認 {fid} 是否存在且有讀取權限（約 1 秒）。", BannerTone.Info);
        AppendLog($"⏳ 正在驗證資料夾 ID：{fid}（連線: {remote}）…");

        var first = await RcloneService.RunQuickCommandAsync(_rclonePath, [
            "lsf", $"{remote}:",
            "--drive-root-folder-id", fid,
            "--dirs-only",
            "--max-depth", "1",
            "--timeout", "15s",
            "--contimeout", "10s",
            "--retries", "1"
        ]);

        if (first.ExitCode == 0)
        {
            var (fetchedName, errorReason) = await RcloneService.FetchGoogleDriveFolderNameAsync(_rclonePath, remote, fid);
            var resolvedName = ResolveFolderNameWithFallback(fid, fetchedName);
            SetValidationState(new ValidationResultState(ValidationStatus.Valid, fid, resolvedName, ClearTeamDrive: false));
            if (fetchedName is not null)
            {
                AppendLog($"✅ 資料夾驗證成功：{fetchedName}（{fid}）");
            }
            else if (resolvedName is not null)
            {
                AppendLog($"✅ 資料夾驗證成功：{resolvedName}（{fid}，使用本機快取名稱）");
            }
            else
            {
                AppendLog($"✅ 資料夾驗證成功：{fid}");
                if (!string.IsNullOrWhiteSpace(errorReason))
                    AppendLog($"⚠️ 無法取得來源資料夾名稱（{errorReason}）");
            }
            return true;
        }

        var second = await RcloneService.RunQuickCommandAsync(_rclonePath, [
            "lsf", $"{remote}:",
            "--drive-team-drive", "",
            "--drive-root-folder-id", fid,
            "--dirs-only",
            "--max-depth", "1",
            "--timeout", "15s",
            "--contimeout", "10s",
            "--retries", "1"
        ]);

        if (second.ExitCode == 0)
        {
            var (fetchedName, errorReason) = await RcloneService.FetchGoogleDriveFolderNameAsync(_rclonePath, remote, fid);
            var resolvedName = ResolveFolderNameWithFallback(fid, fetchedName);
            SetValidationState(new ValidationResultState(ValidationStatus.Valid, fid, resolvedName, ClearTeamDrive: true));
            if (fetchedName is not null)
            {
                AppendLog($"✅ 資料夾驗證成功（跨共用雲端硬碟模式）：{fetchedName}（{fid}）");
            }
            else if (resolvedName is not null)
            {
                AppendLog($"✅ 資料夾驗證成功（跨共用雲端硬碟模式）：{resolvedName}（{fid}，使用本機快取名稱）");
            }
            else
            {
                AppendLog($"✅ 資料夾驗證成功（跨共用雲端硬碟模式）：{fid}");
                if (!string.IsNullOrWhiteSpace(errorReason))
                    AppendLog($"⚠️ 無法取得來源資料夾名稱（{errorReason}）");
            }
            return true;
        }

        var errLine = string.IsNullOrWhiteSpace(second.StdErr) ? first.StdErr : second.StdErr;
        var summary = errLine.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? "無法存取此資料夾，請確認 ID 與權限。";
        SetValidationState(new ValidationResultState(ValidationStatus.Invalid, ErrorMessage: summary));
        SetBanner("資料夾驗證失敗", summary, BannerTone.Error);
        AppendLog($"❌ 資料夾驗證失敗：{summary}");
        return false;
    }

    private async Task StartCopyAsync(bool dryRun)
    {
        if (_isRunning || _rclonePath is null || _validationState.Status != ValidationStatus.Valid) return;
        if (string.IsNullOrWhiteSpace(_localPath))
        {
            System.Windows.MessageBox.Show(this, "請先選擇本機儲存資料夾。", "尚未選擇路徑", MessageBoxButton.OK, MessageBoxImage.Information);
            return;
        }

        var folderId = _validationState.FolderId;
        var safeFolderName = string.IsNullOrWhiteSpace(_validationState.FolderName)
            ? null
            : RcloneService.SanitizeWindowsFolderName(_validationState.FolderName);
        if (string.IsNullOrWhiteSpace(safeFolderName)) safeFolderName = null;

        var baseLocalPath = _localPath;
        var destinationPath = safeFolderName is not null
            ? Path.Combine(baseLocalPath, safeFolderName)
            : baseLocalPath;

        if (!dryRun && safeFolderName is not null)
        {
            try
            {
                Directory.CreateDirectory(destinationPath);
            }
            catch (Exception ex)
            {
                SetBanner("無法建立本機資料夾", $"{destinationPath}：{ex.Message}", BannerTone.Error);
                AppendLog($"❌ 無法建立本機目標資料夾：{destinationPath}（{ex.Message}）");
                return;
            }
        }
        else if (!dryRun && safeFolderName is null)
        {
            AppendLog($"⚠️ 未取得來源資料夾名稱，將直接寫入本機路徑：{destinationPath}");
        }

        int transfers = ParsePositiveInt(TransfersTextBox.Text, 6);
        int checkers = ParsePositiveInt(CheckersTextBox.Text, 8);
        int tpsLimit = ParsePositiveInt(TpsLimitTextBox.Text, 8);
        bool autoCheck = AutoCheckBox.IsChecked == true;

        var logPath = CreateLogFilePath(folderId, dryRun ? "dryrun" : "download");
        OpenLogWriter(logPath);

        var mode = dryRun ? TaskMode.DryRun : TaskMode.Download;
        if (!dryRun)
        {
            _lastPendingSaveAt = DateTimeOffset.Now;
            SavePendingJob(new PendingDownloadJob
            {
                FolderId = folderId,
                FolderName = safeFolderName,
                Remote = _selectedRemote,
                LocalPath = baseLocalPath,
                StartedAt = DateTimeOffset.Now,
                LastUpdatedAt = DateTimeOffset.Now,
                AutoCheckAfterDownload = autoCheck,
                Transfers = transfers,
                Checkers = checkers,
                TpsLimit = tpsLimit
            });
        }

        PrepareRun(
            mode,
            dryRun ? "⏳ 正在掃描清單（空跑測試）…" : "⏳ 正在掃描雲端與本機資料夾清單…",
            "檔案超過上萬筆時，進度條開始顯示前可能需要 1～3 分鐘，屬正常現象。"
        );
        MainProgressBar.IsIndeterminate = true;

        var args = new List<string>
        {
            "copy",
            $"{_selectedRemote}:",
            destinationPath,
            "--drive-root-folder-id", folderId,
            "--fast-list",
            "--transfers", transfers.ToString(),
            "--checkers", checkers.ToString(),
            "--tpslimit", tpsLimit.ToString(),
            "--retries", "10",
            "--low-level-retries", "20",
            "--use-json-log",
            "--stats", "1s",
            "--stats-log-level", "INFO",
            "--log-level", "INFO"
        };
        if (_validationState.ClearTeamDrive)
        {
            args.AddRange(["--drive-team-drive", ""]);
        }
        if (dryRun)
        {
            args.Add("--dry-run");
        }

        AppendLog($"▶ 開始{mode.ToDisplayName()} | 連線: {_selectedRemote} | ID: {folderId}");
        AppendLog($"   目標路徑: {destinationPath}{(safeFolderName is not null ? "（已包含來源資料夾名稱）" : "")}");
        AppendLog($"   紀錄檔案: {logPath}");
        AppendLog("⏳ 正在掃描雲端與本機資料夾清單，請稍候…");

        NativeHelpers.SetPreventSleep(true);
        var exitCode = await RunStreamingProcessAsync(_rclonePath, args, parseRcloneJson: true);
        NativeHelpers.SetPreventSleep(false);

        var wasStopped = _stopRequested;
        FinishRun();

        if (wasStopped)
        {
            SetBanner($"已停止{mode.ToDisplayName()}", "下次只要用相同設定再按「開始下載」，就會自動斷點續傳。", BannerTone.Warning);
            AppendLog("⏹ 使用者已手動停止任務（可隨時續傳）。");
            return;
        }

        if (exitCode == 0)
        {
            MainProgressBar.IsIndeterminate = false;
            MainProgressBar.Value = 100;
            if (dryRun)
            {
                SetBanner("✅ 空跑測試成功！（未實際下載任何檔案）", $"將下載至：{destinationPath}", BannerTone.Success);
                AppendLog($"✅ 空跑測試成功！詳細紀錄已存於：{logPath}");
                NativeHelpers.ShowBalloonNotification($"{AppInfo.Name} ({AppInfo.Version})", "空跑測試成功！可點擊「開始下載」。");
            }
            else
            {
                SetBanner("✅ 正式下載完成！", autoCheck ? "即將自動執行漏檔驗證…" : $"所有檔案已下載至：{destinationPath}", BannerTone.Success);
                AppendLog("✅ 正式下載完成！（結束代碼: 0）");
                RecordSuccessfulDownload(
                    folderId,
                    safeFolderName,
                    _selectedRemote,
                    baseLocalPath,
                    Math.Max(_transferredFilesCount, _totalFilesCount),
                    _totalBytesText == "—" ? _transferredBytesText : _totalBytesText
                );
                ClearPendingJob();

                if (autoCheck)
                {
                    await StartCheckAsync(folderId, destinationPath, _validationState.ClearTeamDrive);
                }
                else
                {
                    NativeHelpers.ShowBalloonNotification($"{AppInfo.Name} ({AppInfo.Version})", "正式下載完成！");
                }
            }
        }
        else
        {
            MainProgressBar.IsIndeterminate = false;
            SetBanner($"⚠️ {mode.ToDisplayName()}發生錯誤（代碼: {exitCode}）", "可檢視下方紀錄或開啟 Log 檔；重新點擊「開始下載」可自動續傳。", BannerTone.Error);
            AppendLog($"⚠️ 執行結束，代碼: {exitCode}。紀錄檔: {logPath}");
        }
    }

    private async Task StartCheckAsync(string folderId, string destinationPath, bool clearTeamDrive)
    {
        if (_rclonePath is null) return;
        var logPath = CreateLogFilePath(folderId, "check");
        OpenLogWriter(logPath);

        PrepareRun(TaskMode.Check, "⏳ 正在執行漏檔驗證 (rclone check)…", "比對雲端與本機檔案清單，確認是否有遺漏或大小不符。");
        MainProgressBar.IsIndeterminate = true;
        AppendLog("⏳ 正在掃描並比對漏檔 (rclone check --one-way)，請稍候…");

        var args = new List<string>
        {
            "check",
            $"{_selectedRemote}:",
            destinationPath,
            "--drive-root-folder-id", folderId,
            "--one-way",
            "--fast-list",
            "--use-json-log",
            "--log-level", "INFO"
        };
        if (clearTeamDrive)
        {
            args.AddRange(["--drive-team-drive", ""]);
        }

        NativeHelpers.SetPreventSleep(true);
        var exitCode = await RunStreamingProcessAsync(_rclonePath, args, parseRcloneJson: true);
        NativeHelpers.SetPreventSleep(false);

        FinishRun();
        MainProgressBar.IsIndeterminate = false;

        if (exitCode == 0)
        {
            MainProgressBar.Value = 100;
            SetBanner("✅ 下載完成且驗證通過：無漏檔！", "雲端與本機檔案完全一致，可以安心使用或整理了。", BannerTone.Success);
            AppendLog("✅ 漏檔驗證通過：0 differences found！");
            NativeHelpers.ShowBalloonNotification($"{AppInfo.Name} ({AppInfo.Version})", "下載完成且驗證無漏檔！");
        }
        else
        {
            SetBanner($"⚠️ 漏檔驗證發現差異（代碼: {exitCode}）", "請打開 Log 檔查看詳情，或再按一次「開始下載」補齊遺漏檔案。", BannerTone.Warning);
            AppendLog($"⚠️ 驗證發現差異（代碼: {exitCode}），請檢查 Log：{logPath}");
        }
    }

    // MARK: - 子程序串流執行與 JSON 進度解析

    private Task<int> RunStreamingProcessAsync(string executable, IEnumerable<string> arguments, bool parseRcloneJson)
    {
        var tcs = new TaskCompletionSource<int>();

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

        var proc = new Process
        {
            StartInfo = psi,
            EnableRaisingEvents = true
        };

        void HandleLine(string? line)
        {
            if (string.IsNullOrWhiteSpace(line)) return;
            var trimmed = line.Trim();
            Dispatcher.BeginInvoke(() =>
            {
                WriteRawLogLine(trimmed);
                if (parseRcloneJson && trimmed.StartsWith('{') && HandleRcloneJsonLine(trimmed))
                {
                    return;
                }
                AppendLog(trimmed);
            });
        }

        proc.OutputDataReceived += (_, e) => HandleLine(e.Data);
        proc.ErrorDataReceived += (_, e) => HandleLine(e.Data);
        proc.Exited += (_, _) =>
        {
            int code = -1;
            try { code = proc.ExitCode; } catch { }
            proc.Dispose();
            tcs.TrySetResult(code);
        };

        _currentProcess = proc;
        try
        {
            proc.Start();
            proc.BeginOutputReadLine();
            proc.BeginErrorReadLine();
        }
        catch (Exception ex)
        {
            Dispatcher.BeginInvoke(() => AppendLog($"❌ 無法啟動程序：{ex.Message}"));
            proc.Dispose();
            _currentProcess = null;
            tcs.TrySetResult(-1);
        }

        return tcs.Task;
    }

    private bool HandleRcloneJsonLine(string line)
    {
        try
        {
            using var doc = JsonDocument.Parse(line);
            var root = doc.RootElement;

            if (root.TryGetProperty("stats", out var stats) && stats.ValueKind == JsonValueKind.Object)
            {
                double bytes = stats.TryGetProperty("bytes", out var bEl) ? bEl.GetDouble() : 0;
                double totalBytes = stats.TryGetProperty("totalBytes", out var tbEl) ? tbEl.GetDouble() : 0;
                int transfers = stats.TryGetProperty("transfers", out var tEl) ? tEl.GetInt32() : 0;
                int totalTransfers = stats.TryGetProperty("totalTransfers", out var ttEl) ? ttEl.GetInt32() : 0;
                int listed = stats.TryGetProperty("listed", out var lEl) && lEl.ValueKind == JsonValueKind.Number ? lEl.GetInt32() : 0;
                double elapsedSec = stats.TryGetProperty("elapsedTime", out var elEl) && elEl.ValueKind == JsonValueKind.Number ? elEl.GetDouble() : 0;
                double speed = stats.TryGetProperty("speed", out var sEl) ? sEl.GetDouble() : 0;
                double? eta = stats.TryGetProperty("eta", out var eEl) && eEl.ValueKind == JsonValueKind.Number
                    ? eEl.GetDouble()
                    : null;
                int errs = stats.TryGetProperty("errors", out var erEl) ? erEl.GetInt32() : 0;

                _transferredBytesText = RcloneService.FormatBytes(bytes);
                _totalBytesText = totalBytes > 0 ? RcloneService.FormatBytes(totalBytes) : "—";
                _transferredFilesCount = transfers;
                _totalFilesCount = totalTransfers;

                if (totalBytes > 0 || totalTransfers > 0)
                {
                    StatFilesLabel.Text = "檔案進度";
                    StatFilesText.Text = $"{transfers} / {totalTransfers}";
                }
                else if (listed > 0)
                {
                    StatFilesLabel.Text = "已掃描";
                    StatFilesText.Text = $"{listed} 個項目";
                }
                else
                {
                    StatFilesLabel.Text = "檔案進度";
                    StatFilesText.Text = $"{transfers} / {totalTransfers}";
                }
                StatBytesText.Text = $"{_transferredBytesText} / {_totalBytesText}";
                StatSpeedText.Text = speed > 0 ? $"{RcloneService.FormatBytes(speed)}/s" : "—";
                StatEtaText.Text = eta.HasValue ? RcloneService.FormatDuration(eta.Value) : "—";
                StatErrorsText.Text = errs.ToString();
                StatErrorsText.Foreground = errs > 0
                    ? new SolidColorBrush(System.Windows.Media.Color.FromRgb(220, 38, 38))
                    : new SolidColorBrush(System.Windows.Media.Color.FromRgb(15, 23, 42));

                if (totalBytes > 0 || totalTransfers > 0)
                {
                    if (totalBytes > 0)
                    {
                        MainProgressBar.IsIndeterminate = false;
                        MainProgressBar.Value = Math.Clamp((bytes / totalBytes) * 100.0, 0, 100);
                    }
                    if (_currentMode is TaskMode.Download or TaskMode.DryRun)
                    {
                        SetBanner(
                            $"正在執行{_currentMode.Value.ToDisplayName()}…",
                            $"已完成 {transfers} / {totalTransfers} 個檔案（{_transferredBytesText} / {_totalBytesText}）",
                            BannerTone.Info
                        );
                    }
                    UpdatePendingProgressIfNeeded();
                }
                else if (MainProgressBar.IsIndeterminate && (listed > 0 || elapsedSec > 0))
                {
                    var elapsedText = RcloneService.FormatDuration(elapsedSec);
                    var detail = listed > 0
                        ? $"已掃描 {listed} 個項目（已耗時 {elapsedText}），掃描完成後會自動開始傳輸。"
                        : $"正在讀取雲端資料夾結構…（已耗時 {elapsedText}）";
                    SetBanner(StatusHeadlineText.Text, detail, BannerTone.Info);
                }
                return true;
            }

            if (root.TryGetProperty("msg", out var msgEl) && msgEl.ValueKind == JsonValueKind.String)
            {
                var msg = msgEl.GetString();
                if (!string.IsNullOrWhiteSpace(msg))
                {
                    var level = root.TryGetProperty("level", out var lvlEl) ? (lvlEl.GetString() ?? "info").ToUpperInvariant() : "INFO";
                    var objName = root.TryGetProperty("object", out var oEl) ? oEl.GetString() : null;
                    AppendLog(!string.IsNullOrWhiteSpace(objName) ? $"[{level}] {objName}: {msg}" : $"[{level}] {msg}");
                    return true;
                }
            }
        }
        catch
        {
            return false;
        }
        return false;
    }

    // MARK: - 狀態與 UI 輔助

    private enum BannerTone { Neutral, Info, Success, Warning, Error }

    private void SetBanner(string headline, string detail, BannerTone tone)
    {
        StatusHeadlineText.Text = headline;
        StatusDetailText.Text = detail;

        var (bg, fg) = tone switch
        {
            BannerTone.Info => (System.Windows.Media.Color.FromRgb(239, 246, 255), System.Windows.Media.Color.FromRgb(30, 64, 175)),
            BannerTone.Success => (System.Windows.Media.Color.FromRgb(240, 253, 244), System.Windows.Media.Color.FromRgb(22, 101, 52)),
            BannerTone.Warning => (System.Windows.Media.Color.FromRgb(255, 251, 235), System.Windows.Media.Color.FromRgb(146, 64, 14)),
            BannerTone.Error => (System.Windows.Media.Color.FromRgb(254, 242, 242), System.Windows.Media.Color.FromRgb(153, 27, 27)),
            _ => (System.Windows.Media.Color.FromRgb(241, 245, 249), System.Windows.Media.Color.FromRgb(15, 23, 42))
        };

        StatusBannerBorder.Background = new SolidColorBrush(bg);
        StatusHeadlineText.Foreground = new SolidColorBrush(fg);
    }

    private void SetValidationState(ValidationResultState state)
    {
        _validationState = state;
        switch (state.Status)
        {
            case ValidationStatus.Idle:
                ValidationStatusText.Text = "支援貼上 Folder ID 或 https://drive.google.com/drive/folders/... 網址";
                ValidationStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(100, 116, 139));
                break;
            case ValidationStatus.Validating:
                ValidationStatusText.Text = "⏳ 驗證中…";
                ValidationStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(37, 99, 235));
                break;
            case ValidationStatus.Valid:
                var namePart = string.IsNullOrWhiteSpace(state.FolderName) ? state.FolderId : $"{state.FolderName}（{state.FolderId}）";
                ValidationStatusText.Text = $"✅ 驗證成功：{namePart}{(state.ClearTeamDrive ? " [跨共用硬碟]" : "")}";
                ValidationStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(22, 163, 74));
                break;
            case ValidationStatus.Invalid:
                ValidationStatusText.Text = $"❌ {state.ErrorMessage}";
                ValidationStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(220, 38, 38));
                break;
        }
    }

    private void PrepareRun(TaskMode mode, string headline, string detail)
    {
        _stopRequested = false;
        _isRunning = true;
        _currentMode = mode;
        _transferredFilesCount = 0;
        _totalFilesCount = 0;
        _transferredBytesText = "0 B";
        _totalBytesText = "—";
        StatFilesText.Text = "0 / 0";
        StatBytesText.Text = "0 B / —";
        StatSpeedText.Text = "—";
        StatEtaText.Text = "—";
        StatErrorsText.Text = "0";
        MainProgressBar.Value = 0;
        SetBanner(headline, detail, BannerTone.Info);
        UpdateActionButtonsState();
    }

    private void FinishRun()
    {
        _isRunning = false;
        _currentMode = null;
        _currentProcess = null;
        CloseLogWriter();
        UpdateActionButtonsState();
    }

    private void UpdateActionButtonsState()
    {
        bool hasRclone = _rclonePath is not null;
        bool hasRemote = !string.IsNullOrWhiteSpace(_selectedRemote);
        bool hasFolder = !string.IsNullOrWhiteSpace(FolderIdTextBox.Text);
        bool hasLocal = !string.IsNullOrWhiteSpace(_localPath);

        RefreshEnvButton.IsEnabled = !_isRunning;
        InstallRcloneButton.IsEnabled = !_isRunning;
        AddRemoteButton.IsEnabled = !_isRunning && hasRclone;
        DeleteRemoteButton.IsEnabled = !_isRunning && hasRclone && hasRemote;
        RemoteComboBox.IsEnabled = !_isRunning && _remotes.Count > 0;
        FolderIdTextBox.IsEnabled = !_isRunning;
        ChooseFolderButton.IsEnabled = !_isRunning;
        OpenLocalFolderButton.IsEnabled = hasLocal && Directory.Exists(_localPath);
        ValidateDryRunButton.IsEnabled = !_isRunning && hasRclone && hasRemote && hasFolder && hasLocal;
        StartDownloadButton.IsEnabled = !_isRunning && hasRclone && hasRemote && hasFolder && hasLocal;
        StopButton.IsEnabled = _isRunning;
        OpenLogFileButton.IsEnabled = !string.IsNullOrWhiteSpace(_activeLogFilePath) && File.Exists(_activeLogFilePath);
        ClearHistoryLogsButton.IsEnabled = !_isRunning && _historyLogsFileCount > 0;
    }

    private void SetLocalPath(string path)
    {
        _localPath = path ?? string.Empty;
        LocalPathTextBox.Text = _localPath;
        UpdateActionButtonsState();
    }

    private string CreateLogFilePath(string folderId, string prefix)
    {
        var stamp = DateTime.Now.ToString("yyyyMMdd_HHmmss");
        var path = Path.Combine(NativeHelpers.LogDirectory, $"gdrive_{prefix}_{folderId}_{stamp}.log");
        _activeLogFilePath = path;
        OpenLogFileButton.IsEnabled = true;
        return path;
    }

    private void OpenLogWriter(string path)
    {
        CloseLogWriter();
        try
        {
            _logWriter = new StreamWriter(path, append: false, Encoding.UTF8) { AutoFlush = true };
        }
        catch { }
    }

    private void WriteRawLogLine(string line)
    {
        try { _logWriter?.WriteLine(line); } catch { }
    }

    private int _historyLogsFileCount;
    private string _historyLogsSizeText = "0 B";

    private void CloseLogWriter()
    {
        try
        {
            _logWriter?.Flush();
            _logWriter?.Dispose();
        }
        catch { }
        _logWriter = null;
        RefreshHistoryLogsSize();
    }

    private void RefreshHistoryLogsSize()
    {
        Task.Run(() =>
        {
            long totalBytes = 0;
            int count = 0;
            try
            {
                if (Directory.Exists(NativeHelpers.LogDirectory))
                {
                    foreach (var file in Directory.EnumerateFiles(NativeHelpers.LogDirectory, "*.log"))
                    {
                        try
                        {
                            totalBytes += new FileInfo(file).Length;
                            count++;
                        }
                        catch { }
                    }
                }
            }
            catch { }

            var text = RcloneService.FormatBytes(totalBytes);
            Dispatcher.Invoke(() =>
            {
                _historyLogsFileCount = count;
                _historyLogsSizeText = text;
                HistoryLogsSizeText.Text = $"日誌 {text}";
                HistoryLogsSizeText.ToolTip = $"{NativeHelpers.LogDirectory} 目前共 {count} 個日誌檔，佔用 {text}";
                ClearHistoryLogsButton.IsEnabled = !_isRunning && count > 0;
            });
        });
    }

    private void ClearHistoryLogsButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isRunning || _historyLogsFileCount == 0) return;

        var confirm = System.Windows.MessageBox.Show(
            this,
            $"將永久刪除 {NativeHelpers.LogDirectory} 中的 {_historyLogsFileCount} 個 .log 檔案（目前約佔 {_historyLogsSizeText}）。\n此動作不會影響任何已下載檔案或歷史紀錄，確定要清除嗎？",
            "確定要清除所有歷史日誌嗎？",
            MessageBoxButton.YesNo,
            MessageBoxImage.Warning);

        if (confirm != MessageBoxResult.Yes) return;

        int removedCount = 0;
        long removedBytes = 0;
        try
        {
            if (Directory.Exists(NativeHelpers.LogDirectory))
            {
                foreach (var file in Directory.EnumerateFiles(NativeHelpers.LogDirectory, "*.log").ToList())
                {
                    try
                    {
                        var len = new FileInfo(file).Length;
                        File.Delete(file);
                        removedCount++;
                        removedBytes += len;
                    }
                    catch { }
                }
            }
        }
        catch { }

        _activeLogFilePath = null;
        OpenLogFileButton.IsEnabled = false;
        AppendLog($"🧹 已清除 {removedCount} 個歷史日誌檔（釋放 {RcloneService.FormatBytes(removedBytes)}）。");
        RefreshHistoryLogsSize();
    }

    private void AppendLog(string message)
    {
        var stamped = $"[{DateTime.Now:HH:mm:ss}] {message}";
        _logQueue.Enqueue(stamped);
        while (_logQueue.Count > MaxLogLines)
        {
            _logQueue.Dequeue();
        }
        CollapsedLogText.Text = stamped;
        LogTextBox.Text = string.Join(Environment.NewLine, _logQueue);
        if (_isLogExpanded)
        {
            LogTextBox.ScrollToEnd();
        }
    }

    private void ToggleAdvancedButton_Click(object sender, RoutedEventArgs e)
    {
        _isAdvancedExpanded = !_isAdvancedExpanded;
        ToggleAdvancedChevronText.Text = _isAdvancedExpanded ? "▾" : "▸";
        AdvancedPanelBorder.Visibility = _isAdvancedExpanded ? Visibility.Visible : Visibility.Collapsed;
    }

    private void ToggleLogExpanded()
    {
        _isLogExpanded = !_isLogExpanded;
        ToggleLogChevronText.Text = _isLogExpanded ? "▾" : "▸";
        CollapsedLogBorder.Visibility = _isLogExpanded ? Visibility.Collapsed : Visibility.Visible;
        ExpandedLogBorder.Visibility = _isLogExpanded ? Visibility.Visible : Visibility.Collapsed;
        if (_isLogExpanded)
        {
            LogTextBox.ScrollToEnd();
        }
    }

    private void ToggleLogButton_Click(object sender, RoutedEventArgs e) => ToggleLogExpanded();

    private void CollapsedLogBorder_MouseLeftButtonDown(object sender, System.Windows.Input.MouseButtonEventArgs e)
    {
        if (e.ClickCount == 2)
        {
            ToggleLogExpanded();
            e.Handled = true;
        }
    }

    private void LogTextBox_MouseDoubleClick(object sender, System.Windows.Input.MouseButtonEventArgs e)
    {
        ToggleLogExpanded();
        e.Handled = true;
    }

    private string? ResolveFolderNameWithFallback(string folderId, string? fetched)
    {
        if (!string.IsNullOrWhiteSpace(fetched)) return fetched;
        if (_pendingJob is not null &&
            string.Equals(_pendingJob.FolderId, folderId, StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrWhiteSpace(_pendingJob.FolderName))
        {
            return _pendingJob.FolderName;
        }
        var cached = _historyItems.FirstOrDefault(h =>
            string.Equals(h.FolderId, folderId, StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrWhiteSpace(h.FolderName));
        return cached?.FolderName;
    }

    private static int ParsePositiveInt(string? raw, int fallback) =>
        int.TryParse(raw?.Trim(), out var v) && v > 0 ? v : fallback;

    // MARK: - UI 事件

    private async void RefreshEnvButton_Click(object sender, RoutedEventArgs e)
    {
        await RefreshEnvironmentAsync();
    }

    private void RemoteComboBox_SelectionChanged(object sender, System.Windows.Controls.SelectionChangedEventArgs e)
    {
        if (_suppressRemoteChange) return;
        _selectedRemote = RemoteComboBox.SelectedItem as string ?? string.Empty;
        SetValidationState(new ValidationResultState(ValidationStatus.Idle));
        UpdateActionButtonsState();
    }

    private void FolderIdTextBox_TextChanged(object sender, System.Windows.Controls.TextChangedEventArgs e)
    {
        SetValidationState(new ValidationResultState(ValidationStatus.Idle));
        UpdateMatchedHistoryHint();
        UpdateActionButtonsState();
    }

    private void ChooseFolderButton_Click(object sender, RoutedEventArgs e)
    {
        using var dialog = new System.Windows.Forms.FolderBrowserDialog
        {
            Description = "選擇本機或外接硬碟的目標資料夾",
            UseDescriptionForTitle = true,
            SelectedPath = string.IsNullOrWhiteSpace(_localPath) ? "" : _localPath
        };
        if (dialog.ShowDialog() == System.Windows.Forms.DialogResult.OK && !string.IsNullOrWhiteSpace(dialog.SelectedPath))
        {
            SetLocalPath(dialog.SelectedPath);
            AppendLog($"已選擇本機儲存路徑：{dialog.SelectedPath}");
        }
    }

    private void OpenLocalFolderButton_Click(object sender, RoutedEventArgs e)
    {
        NativeHelpers.RevealInExplorer(_localPath);
    }

    private void HistoryButton_Click(object sender, RoutedEventArgs e)
    {
        var dlg = new HistoryWindow(
            _historyItems,
            onDelete: item =>
            {
                _historyItems.RemoveAll(i => i.FolderId == item.FolderId);
                SaveHistory();
                UpdateMatchedHistoryHint();
            },
            onClearAll: () =>
            {
                _historyItems.Clear();
                SaveHistory();
                UpdateMatchedHistoryHint();
            }
        )
        {
            Owner = this
        };
        if (dlg.ShowDialog() == true && dlg.SelectedItemToApply is not null)
        {
            ApplyHistoryItem(dlg.SelectedItemToApply);
        }
    }

    private void ApplyMatchedHistoryButton_Click(object sender, RoutedEventArgs e)
    {
        var matched = GetMatchedHistory();
        if (matched is not null) ApplyHistoryItem(matched);
    }

    private async void ValidateDryRunButton_Click(object sender, RoutedEventArgs e)
    {
        await ValidateAndStartAsync(dryRun: true);
    }

    private async void StartDownloadButton_Click(object sender, RoutedEventArgs e)
    {
        await ValidateAndStartAsync(dryRun: false);
    }

    private void StopButton_Click(object sender, RoutedEventArgs e)
    {
        if (!_isRunning) return;
        _stopRequested = true;

        if (_installCts is not null)
        {
            _installCts.Cancel();
            return;
        }

        if (_currentProcess is not null)
        {
            try
            {
                if (!_currentProcess.HasExited)
                {
                    AppendLog("⏹ 正在停止目前任務…");
                    _currentProcess.Kill(entireProcessTree: true);
                }
            }
            catch { }
        }
    }

    private void OpenLogFileButton_Click(object sender, RoutedEventArgs e)
    {
        if (!string.IsNullOrWhiteSpace(_activeLogFilePath))
        {
            NativeHelpers.OpenFile(_activeLogFilePath);
        }
    }

    private void ClearLogButton_Click(object sender, RoutedEventArgs e)
    {
        _logQueue.Clear();
        LogTextBox.Clear();
        CollapsedLogText.Text = "尚未有執行紀錄";
    }

    private void Window_Closing(object? sender, CancelEventArgs e)
    {
        if (_isRunning)
        {
            var res = System.Windows.MessageBox.Show(
                this,
                "目前仍有任務正在執行中，確定要停止並關閉視窗嗎？\n（下載任務可於下次開啟時自動斷點續傳。）",
                "確認關閉",
                MessageBoxButton.YesNo,
                MessageBoxImage.Question
            );
            if (res != MessageBoxResult.Yes)
            {
                e.Cancel = true;
                return;
            }
            StopButton_Click(this, new RoutedEventArgs());
        }
        NativeHelpers.SetPreventSleep(false);
        CloseLogWriter();
    }
}
