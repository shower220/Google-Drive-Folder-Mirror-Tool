# Google Drive Folder Mirror Tool (Windows) v2.16.0(win) — 需要勇者幫忙測試回報

專為 Windows 10/11 打造的 **C# (.NET 8) + WPF 原生視窗版 Google Drive 資料夾批次下載工具**，完整對齊 macOS Universal `v2.16.0` 所有核心功能，支援免安裝單一 `.exe` 執行檔。

## 直接下載（免安裝 `.exe`）

- **[下載 Google-Drive-Folder-Mirror-Tool-v2.16.0(win)-Windows-x64.exe](https://github.com/shower220/Google-Drive-Folder-Mirror-Tool/releases/download/v2.16.0%28win%29/Google-Drive-Folder-Mirror-Tool-v2.16.0.win.-Windows-x64.exe)**
- 所有版本列表：[GitHub Releases](https://github.com/shower220/Google-Drive-Folder-Mirror-Tool/releases)

> **⚠️ 大量檔案同步注意事項**：若使用 `rclone` 預設共用金鑰，全球同時存取時容易觸發 HTTP 403 `rateLimitExceeded`（查詢資料夾名稱失敗或掃描／傳輸變慢）；強烈建議於「進階傳輸參數」填寫免費的專屬 `Client ID` / `Client Secret`（詳見根目錄 [Readme.md](../Readme.md) 申請教學）。

## 特色

- **免安裝單一 `.exe`**：透過 GitHub Actions (`windows-latest`) 自動編譯打包為 Self-Contained 單一執行檔，使用者電腦不需預裝 .NET Runtime。
- **支援所有檔案格式**：任何有權限讀取的 Google Drive 資料夾（照片、影片、PDF、Office、壓縮檔、RAW 等）皆可完整遞迴下載並保留原結構。
- **單一原生視窗（無黑窗）**：所有 `rclone.exe` 子程序皆啟用 `CreateNoWindow = true`，不跳出黑色命令提示字元視窗。
- **一鍵下載安裝 `rclone.exe`**：自動偵測 `rclone.exe`；若未安裝可直接點擊按鈕從官方下載解壓至 `%APPDATA%\GoogleDriveFolderMirrorTool\bin\`，不需手動設定 PATH。
- **多帳號管理與共用 Google API 憑證（選填）**：支援下拉切換多個 Google 帳號，內建「新增連線」（預設唯讀 `drive.readonly` 防誤刪）與「刪除連線」；亦可在「進階傳輸參數」設定本機共用的 `Client ID` / `Client Secret`（`oauth_client.json`），避免預設共用金鑰限速。
- **可折疊單行執行紀錄（自動緊貼視窗高度）**：預設收合為單行顯示最新訊息；「進階傳輸參數」與「執行紀錄」兩處皆支援點擊整列標題展開／收合，執行紀錄文字框亦支援雙擊展開／收合，視窗高度會自動緊貼內容並保持上緣固定。
- **掃描期間即時進度**：掃描雲端與本機資料夾清單期間，即時顯示 `listed`（已掃描項目數）與已耗時，讓大型資料夾不再感覺卡住。
- **自動建立來源資料夾名稱**：驗證後自動透過 Google Drive API v3 查詢來源資料夾名稱，並自動過濾 Windows 禁用字元（`< > : " / \ | ? *` 及尾端空白/句點），在本機先建立同名資料夾再複製。
- **一鍵驗證並測試**：貼上 Folder ID 或完整網址後，點擊 **「驗證並測試」** 一次完成快速驗證（`--dirs-only`）與空跑測試（`--dry-run`）。
- **歷史紀錄與未完成任務續傳**：本機儲存於 `%APPDATA%\GoogleDriveFolderMirrorTool\`（`history.json`、`pending_job.json`）；若下載中途關閉或中斷，下次開啟會自動詢問是否續傳。
- **防休眠、即時進度條與自動漏檔驗證**：內建 Win32 `SetThreadExecutionState` 防休眠，即時解析 `--use-json-log` 顯示速度／ETA／容量，完整 Log 寫入 `%USERPROFILE%\Desktop\rclone_logs\`，完成後可自動執行 `rclone check --one-way`。
- **自動檢查更新**：啟動時自動檢查 GitHub Tags，有新版本時於版本號右側顯示可點擊的 **`GitHub 有更新 ↗`**。

## 專案檔案清單

- `GoogleDriveFolderMirrorTool.csproj`：.NET 8 WPF 單一 `.exe` 專案設定
- `App.xaml` / `App.xaml.cs`：應用程式進入點與現代化樣式資源
- `MainWindow.xaml` / `MainWindow.xaml.cs`：主視窗介面與核心下載/驗證/續傳邏輯
- `AddRemoteWindow.xaml` / `AddRemoteWindow.xaml.cs`：新增 Google Drive 連線對話框
- `HistoryWindow.xaml` / `HistoryWindow.xaml.cs`：本機歷史紀錄管理視窗
- `Models.cs`：資料模型與版本資訊（`v2.16.0(win)`）
- `NativeHelpers.cs`：Windows 防休眠、檔案總管、系統通知與路徑管理
- `RcloneService.cs`：`rclone.exe` 偵測/安裝、Drive API 名稱查詢、Windows 檔名清理、更新檢查
- `Assets/AppIcon.ico`：多尺寸（16～256px）Windows 應用程式圖示
- `.github/workflows/build-windows.yml`：自動打包單一 `.exe` 並發佈 GitHub Release 的 CI 設定
- `Readme.md` / `Readme.html`：說明文件

## 如何自動打包成 `.exe`

本專案已整合於主 repo 的 `windows/` 專區，並由根目錄 `.github/workflows/build-windows.yml` 自動打包：

1. 當 `windows/` 目錄有更新推送至 `main`，或推送 `v*(win)` Tag 時，GitHub Actions 會自動在 `windows-latest` 上編譯單一 `.exe`：
   ```bash
   git tag "v2.11.0(win)"
   git push origin "v2.11.0(win)"
   ```
2. GitHub Actions 會自動產出 **`Google-Drive-Folder-Mirror-Tool-v2.11.0(win)-Windows-x64.exe`**（推送 `v*(win)` Tag 時會自動發佈到 GitHub Releases 供直接下載）。
3. 啟動更新檢查僅會比對 **`v*(win)`** 結尾的 Tags，不會與 macOS 版的 `v*` Tags 衝突。

### 在 Windows 本機自行編譯

若你手邊有安裝 .NET 8 SDK 的 Windows 電腦，亦可直接執行：
```powershell
cd windows
dotnet publish GoogleDriveFolderMirrorTool.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o publish
```

## 重要版本紀錄

- **v2.16.0(win)**：同步 macOS `v2.16.0` 新功能，在「清空畫面」左側新增歷史日誌佔用空間顯示與「清除歷史日誌」按鈕（含確認對話框與執行中保護）。
- **v2.15.0(win)**：同步 macOS `v2.15.0` 新功能，儲存共用 Google API 憑證時若偵測到目前選取的連線尚未套用此組憑證，會自動詢問是否立即更新並開啟瀏覽器重新授權（免刪除重建連線）。
- **v2.14.1(win)**：同步 macOS `v2.14.1` 修正，針對共用 `client_id` 觸發 API 限速（HTTP 403/429）查詢資料夾名稱失敗問題，加入 3 次退避重試、本機快取備援與明確警示。
- **v2.14.0(win)**：同步 macOS `v2.14.0` 更新，兩處收合區（「進階傳輸參數」與「執行紀錄」）皆支援點擊整列標題切換、執行紀錄文字框支援雙擊收合／展開，並於掃描清單期間即時顯示已掃描項目數與已耗時。
- **v2.13.1(win)**：同步 macOS `v2.13.1` 更新，新增「可折疊執行紀錄（預設單行收合＋視窗自動緊貼內容高度）」與「選填共用 Google API 憑證（`oauth_client.json`）」。
- **v2.11.0(win)**：版本名改為 `v2.11.0(win)`，CI Tag 規則同步改為 `v*(win)`。
- **v2.11.0w**：版本號與 macOS 版同步並加上 `w` 後綴，CI Tag 規則同步改為 `v*w`。
- **v1.0.0w（原 win-v1.0.0）**：Windows 原生 WPF 版初版發布（自動下載安裝 `rclone.exe`、多帳號管理、自動建立來源資料夾名稱、防休眠、未完成任務續傳、即時進度解析、自動漏檔驗證與 GitHub 更新提示）。

## 授權（License）

本專案採用 [MIT License](LICENSE) 授權。
