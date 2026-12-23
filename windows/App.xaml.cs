using System.Diagnostics;
using System.Windows;

namespace GoogleDriveFolderMirrorTool;

// ============================================================
// Google Drive Folder Mirror Tool (Windows 原生 WPF 版)
// 版本: v2.13.1(win)（與 macOS Universal 同步）
// ============================================================

public partial class App : System.Windows.Application
{
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        var banner = $"[{AppInfo.Name} Windows GUI] 啟動版本: {AppInfo.Version}";
        Console.WriteLine(banner);
        Debug.WriteLine(banner);
    }
}
