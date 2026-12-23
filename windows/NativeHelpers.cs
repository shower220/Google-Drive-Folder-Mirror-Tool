using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;

namespace GoogleDriveFolderMirrorTool;

/// <summary>
/// Windows 原生系統輔助功能（防休眠、檔案總管、瀏覽器、氣球通知）
/// </summary>
public static class NativeHelpers
{
    [Flags]
    private enum ExecutionState : uint
    {
        EsAwayModeRequired = 0x00000040,
        EsContinuous = 0x80000000,
        EsDisplayRequired = 0x00000002,
        EsSystemRequired = 0x00000001
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern ExecutionState SetThreadExecutionState(ExecutionState esFlags);

    /// <summary>
    /// 啟用或解除系統防休眠（對應 macOS 的 caffeinate -i）
    /// </summary>
    public static void SetPreventSleep(bool prevent)
    {
        try
        {
            if (prevent)
            {
                SetThreadExecutionState(ExecutionState.EsContinuous | ExecutionState.EsSystemRequired);
            }
            else
            {
                SetThreadExecutionState(ExecutionState.EsContinuous);
            }
        }
        catch
        {
            // 非關鍵功能，失敗時靜默忽略
        }
    }

    /// <summary>
    /// 以 Windows 檔案總管開啟指定資料夾（若為檔案則反白選取該檔案）
    /// </summary>
    public static void RevealInExplorer(string path)
    {
        if (string.IsNullOrWhiteSpace(path)) return;
        try
        {
            if (File.Exists(path))
            {
                Process.Start(new ProcessStartInfo
                {
                    FileName = "explorer.exe",
                    Arguments = $"/select,\"{path}\"",
                    UseShellExecute = true
                });
            }
            else if (Directory.Exists(path))
            {
                Process.Start(new ProcessStartInfo
                {
                    FileName = "explorer.exe",
                    Arguments = $"\"{path}\"",
                    UseShellExecute = true
                });
            }
        }
        catch
        {
            // 忽略開啟失敗
        }
    }

    /// <summary>
    /// 以預設瀏覽器開啟網址
    /// </summary>
    public static void OpenUrl(string url)
    {
        if (string.IsNullOrWhiteSpace(url)) return;
        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = url,
                UseShellExecute = true
            });
        }
        catch
        {
            // 忽略開啟失敗
        }
    }

    /// <summary>
    /// 以系統預設文字編輯器開啟 Log 檔
    /// </summary>
    public static void OpenFile(string filePath)
    {
        if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath)) return;
        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = filePath,
                UseShellExecute = true
            });
        }
        catch
        {
            RevealInExplorer(filePath);
        }
    }

    /// <summary>
    /// 顯示 Windows 右下角氣球通知
    /// </summary>
    public static void ShowBalloonNotification(string title, string message)
    {
        try
        {
            System.Windows.Application.Current?.Dispatcher.BeginInvoke(() =>
            {
                var notifyIcon = new System.Windows.Forms.NotifyIcon
                {
                    Visible = true,
                    Icon = System.Drawing.SystemIcons.Information,
                    BalloonTipTitle = title,
                    BalloonTipText = message,
                    BalloonTipIcon = System.Windows.Forms.ToolTipIcon.Info
                };
                notifyIcon.ShowBalloonTip(5000);
                var timer = new System.Windows.Threading.DispatcherTimer
                {
                    Interval = TimeSpan.FromSeconds(7)
                };
                timer.Tick += (_, _) =>
                {
                    timer.Stop();
                    notifyIcon.Visible = false;
                    notifyIcon.Dispose();
                };
                timer.Start();
            });
        }
        catch
        {
            // 通知失敗不影響主流程
        }
    }

    public static string AppDataDirectory
    {
        get
        {
            var dir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                "GoogleDriveFolderMirrorTool"
            );
            Directory.CreateDirectory(dir);
            return dir;
        }
    }

    public static string LocalBinDirectory
    {
        get
        {
            var dir = Path.Combine(AppDataDirectory, "bin");
            Directory.CreateDirectory(dir);
            return dir;
        }
    }

    public static string LogDirectory
    {
        get
        {
            var desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            var dir = Path.Combine(desktop, "rclone_logs");
            Directory.CreateDirectory(dir);
            return dir;
        }
    }
}
