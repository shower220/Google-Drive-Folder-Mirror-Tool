# Google Drive Folder Mirror Tool (Universal) v2.16.0

專為 macOS 打造的 **SwiftUI 原生視窗版 Google Drive 資料夾批次下載工具**，支援所有檔案格式、斷點續傳與自動漏檔驗證。

## 最新版本下載

| 平台 | 版本 | 下載連結 | 說明 |
| :--- | :--- | :--- | :--- |
| **macOS** *(Apple Silicon + Intel Universal)* | `v2.16.0` | **[Google-Drive-Folder-Mirror-Tool-v2.16.0-macOS-Universal.zip](https://github.com/shower220/Google-Drive-Folder-Mirror-Tool/releases/download/v2.16.0/Google-Drive-Folder-Mirror-Tool-v2.16.0-macOS-Universal.zip)** | SwiftUI 原生版（需 macOS 13.0+） |
| **Windows** *(x64 免安裝單一執行檔)* | `v2.16.0(win)` | **[Google-Drive-Folder-Mirror-Tool-v2.16.0(win)-Windows-x64.exe](https://github.com/shower220/Google-Drive-Folder-Mirror-Tool/releases/download/v2.16.0%28win%29/Google-Drive-Folder-Mirror-Tool-v2.16.0.win.-Windows-x64.exe)** | C# (.NET 8) + WPF 原生版（需要勇者幫忙測試回報，詳見 [`windows/`](windows/)） |

> 查看所有版本與更新紀錄：[GitHub Releases](https://github.com/shower220/Google-Drive-Folder-Mirror-Tool/releases)

> [!IMPORTANT]
> **強烈建議使用前先申請「專屬 Google Drive `client_id`」（免費、免綁信用卡）**
>
> `rclone` 預設的共用 `client_id` 與全球所有使用者共享額度，**現在就極容易觸發 HTTP 403 `rateLimitExceeded` 限速**（可能導致查詢資料夾名稱失敗、大量檔案掃描變慢、下載速度劇烈波動與頻繁重試），且自 **2027 年 4 月 1 日**起將進一步大幅限速。
>
> **只需設定一次，所有 Google 帳號皆可共用同一組憑證。** 建議在同步大量檔案前先花 3 分鐘完成設定：👉 [點此查看「如何申請專屬 Google Drive `client_id`」完整步驟](#如何申請專屬-google-drive-client_id強烈建議特別是有大量檔案要同步時)

## 畫面預覽

![Google Drive Folder Mirror Tool 介面預覽](assets/screenshot.png)

## 特色

- **支援所有檔案格式**：任何有權限讀取的 Google Drive 資料夾，無論照片、影片、PDF、Office 文件、壓縮檔、RAW、音訊等皆可完整遞迴下載並保留原資料夾結構（Google Docs / Sheets / Slides 原生文件會自動匯出成 `.docx` / `.xlsx` / `.pptx`）。
- **單一原生視窗**：免跳出多個對話框與終端機黑視窗。
- **內建環境管理**：
  - 自動偵測 `rclone` 狀態，未安裝可點擊「安裝 rclone」（透過 Homebrew，不常駐背景）。
  - 下拉選單隨時切換多個 Google 帳號，內建「新增連線」與「刪除連線」（預設唯讀權限更防誤刪）。
- **自動建立來源資料夾名稱**：提供資料夾 ID 並指定本機路徑後，會自動查詢 Google Drive 來源資料夾名稱，在本機先建立同名資料夾再進行下載（例如 `<本機路徑>/<來源資料夾名稱>/`）。
- **一鍵驗證並測試**：貼上資料夾 ID 或完整 Google Drive 網址後，點擊 **「驗證並測試」** 一次完成快速驗證（`--dirs-only`）與空跑測試（`--dry-run`）；點擊 **「開始下載」** 時若尚未驗證亦會自動先驗證。
- **歷史紀錄與時間提示**：自動記錄每次正式下載成功的 Folder ID、時間、檔案數與容量（僅存本機 `~/Library/Application Support/GoogleDriveFolderMirrorTool/history.json`），輸入時即時提示並可一鍵帶入。
- **原生資料夾選擇**：透過 macOS `NSOpenPanel` 挑選本機或外接硬碟路徑，並可一鍵在 Finder 打開。
- **即時進度條與統計**：即時解析 `rclone --use-json-log` 顯示已傳輸檔案數、容量、速度與預估剩餘時間，並同步寫入完整 Log 至 `~/Desktop/rclone_logs/`。
- **自動檢查更新**：每次開啟自動向 GitHub 檢查是否有新版本，有更新時於版本號右側顯示可點擊的「GitHub 有更新」連結。
- **斷點續傳、防休眠與自動漏檔驗證**：內建 `/usr/bin/caffeinate -i` 防休眠，完成後可自動執行 `rclone check --one-way`；若下載未完成就被迫中止，下次開啟 App 會自動詢問是否繼續下載。
- **可調整傳輸參數**：進階折疊區可微調同時下載數、檢查執行緒與 API 限速（tpslimit）。

## 檔案清單

- `main.swift`：SwiftUI 應用程式原始碼（`v2.16.0`）
- `AppIcon.icns`：已去背圓角的極簡雙資料夾 macOS App 圖示
- `build.sh`：免開 Xcode 的一鍵編譯腳本（`swiftc` + `lipo`，產出 Apple Silicon + Intel Universal Binary）
- `Google-Drive-Folder-Mirror-Tool-v2.16.0-macOS-Universal.zip`：已編譯打包的 macOS 通用版應用程式（支援 Apple Silicon 與 Intel Mac）
- `Readme.md` / `Readme.html`：說明文件

## 使用方式

### 方法一：直接下載現成 App（推薦）
1. 下載 repo 內的 **`Google-Drive-Folder-Mirror-Tool-v2.16.0-macOS-Universal.zip`**（**Apple Silicon + Intel Mac 通用版**，需 macOS 13.0+）並解壓縮。
2. 首次開啟若 macOS 提示「無法驗證開發者」，請在 App 上按 **右鍵 → 打開**，或在終端機執行一次：
   ```bash
   xattr -cr "Google Drive Folder Mirror Tool.app"
   ```
3. 雙擊 **`Google Drive Folder Mirror Tool.app`** 即可開啟視窗。

### 方法二：自行從原始碼編譯
1. 確認已安裝 Xcode Command Line Tools，執行 `bash build.sh` 即可產生 **`Google Drive Folder Mirror Tool.app`**。

### 基本操作
1. 確認頂部 `rclone` 狀態與 **Google 帳號** 下拉選單（未安裝可直接在 App 內點擊「安裝 rclone」）。
2. 貼上 **Google Drive 資料夾 ID（或網址）**。
3. 點擊 **「選擇資料夾…」** 挑選本機或外接硬碟儲存位置。
4. 可先按 **「驗證並測試」** 確認無誤，再按 **「開始下載」**。

## 如何申請專屬 Google Drive `client_id`（強烈建議，特別是有大量檔案要同步時）

> **⚠️ 大量檔案同步注意事項**：預設情況下 `rclone` 使用的是官方共用 `client_id`。當全球同時使用者眾多時，**現在就容易觸發 Google Drive API 每分鐘請求上限（HTTP 403 `rateLimitExceeded`）**，可能導致：
> - 查詢來源資料夾名稱失敗或逾時（`v2.14.1` 起已加入 3 次退避重試、本機快取備援與明確警示，避免檔案直接寫入母目錄，但仍建議設定專屬金鑰以從根本避免）。
> - 同步數萬至十數萬個以上檔案時，掃描清單與下載速度明顯變慢或頻繁重試。
> - 此外，根據 `rclone` 公告，**自 2027 年 4 月 1 日起共用金鑰將被進一步大幅限速**。

你可以免費在 Google Cloud 建立一組專屬的 `client_id`（**不需要綁定信用卡，也不會產生任何費用**）：

1. 前往 [Google Cloud Console](https://console.cloud.google.com/)，登入 Google 帳號並建立一個新專案（名稱隨意，例如 `rclone-drive`）。
2. 在左側選單進入 **「API 和服務」→「程式庫」**，搜尋 **`Google Drive API`** 並點擊 **「啟用」**。
3. 進入 **「API 和服務」→「OAuth 同意畫面」**（新版 Google Auth Platform），若看到尚未設定請點擊 **「開始使用（Get Started）」**，依序完成 4 個步驟：
   - **應用程式資訊**：名稱隨意填（例如 `rclone-drive`），支援 Email 選自己的 Gmail → 下一步。
   - **目標對象（Audience）**：選擇 **「外部（External）」** → 下一步。
   - **聯絡資訊**：填入自己的 Email → 下一步。
   - **完成**：勾選同意政策 → 繼續 → **「建立（Create）」**。
4. 在左側選單點 **「目標對象（Audience）」**，往下滑找到 **「測試使用者（Test users）」** → 點擊 **「+ Add users」** 加入自己的 Gmail → 儲存（否則授權時會顯示無法存取）。
5. 在左側選單點 **「用戶端（Clients）」** → **「+ 建立用戶端」**：
   - 應用程式類型選擇 **「電腦版應用程式（Desktop app）」**。
   - 建立完成後，複製畫面上的 **`用戶端 ID（Client ID）`** 與 **`用戶端密碼（Client Secret）`**。
6. 打開本 App，展開主畫面的 **「進階傳輸參數」**，將兩組值填入 **「共用 Google API 憑證（選填）」**（`Client ID` / `Client Secret`）後按 **「儲存」**。之後每次點擊 **「新增連線」** 都會自動共用這組憑證（只需記得把要授權的 Google 帳號 Email 加進 Google Cloud 的「測試使用者」清單即可）。

> **安全提醒**：這組憑證只會儲存在你本機的 `~/.config/rclone/rclone.conf` 裡，不會包進 App、也不會被分享給他人；請勿自行上傳到公開的 GitHub 或雲端資料夾。完整官方圖文教學可參考：[rclone Making your own client_id](https://rclone.org/drive/#making-your-own-client-id)。

## 重要版本紀錄

- **v2.16.0**：在「清空畫面」左側新增歷史日誌佔用空間顯示與「清除歷史日誌」按鈕（含確認對話框與執行中保護）。
- **v2.15.0**：儲存共用 Google API 憑證（`Client ID` / `Client Secret`）時，若偵測到目前選取的連線尚未套用此組憑證，會自動詢問是否立即更新並開啟瀏覽器重新授權（免刪除重建連線）。
- **v2.14.1**：修正共用 `client_id` 觸發 API 限速（HTTP 403/429）時查詢來源資料夾名稱失敗的問題，加入 3 次退避重試、本機快取備援與明確警示，並補充大量檔案同步注意事項。
- **v2.14.0**：兩處收合區皆支援點擊標題切換；執行紀錄內容框支援雙擊展開／收合；掃描清單期間即時顯示已掃描項目數與耗時。
- **v2.13.0**：於「進階傳輸參數」新增選填的本機共用 Google API 憑證（`Client ID` / `Client Secret`＋說明視窗），設定一次即可套用於所有新連線，並補齊新版 Google Auth Platform 申請教學。
- **v2.11.4**：執行紀錄標題旁新增收合箭頭，預設僅顯示最新一行；展開／收合時固定視窗上緣與上方內容，僅伸縮下方訊息框與視窗下緣。
- **v2.10.0**：下載時自動查詢並建立 Google Drive 來源資料夾同名子目錄，再複製所有內容（不重複巢狀，歷史紀錄同步顯示資料夾名稱）。
- **v2.9.0**：啟動時自動檢查 GitHub Tags 是否有新版本，有更新時於版本號右側顯示可點擊的「GitHub 有更新」連結。
- **v2.8.0**：新增未完成任務自動偵測功能，若下載中途被迫中止，下次開啟 App 會自動詢問是否「繼續下載」、「稍後再說」或「清除紀錄」。
- **v2.7.0**：改為 **Universal Binary（`arm64` + `x86_64`）** 打包，單一 ZIP 同時支援 Apple Silicon 與 Intel Mac（macOS 13.0+）。
- **v2.6.3**：新增 Folder ID 本機歷史紀錄與上次成功時間提示、任務執行狀態圖示旋轉動畫、調整操作列按鈕靠右排版。
- **v2.5.0**：正式更名為 **Google Drive Folder Mirror Tool**，支援所有檔案格式遞迴下載。
- **v2.4.0**：合併「驗證資料夾」與「空跑測試」為一鍵 **「驗證並測試」**，並以 `--dirs-only` 加速驗證。
- **v2.3.0**：新增極簡雙資料夾 macOS App Icon，修復即時進度條與 Log 同步寫入。
- **v2.2.0**：新增「刪除連線」功能與防呆確認視窗。
- **v2.0.0**：SwiftUI 原生 macOS 視窗版初版發布，整合 `rclone` 安裝、多帳號授權、斷點續傳與自動漏檔驗證。

## 授權（License）

本專案採用 [MIT License](LICENSE) 授權。
