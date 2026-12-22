# Google Drive Folder Mirror Tool (v2.6.3)

專為 macOS 打造的 **SwiftUI 原生視窗版 Google 共用雲端硬碟資料夾批次下載工具**（支援所有檔案格式、不限於照片與影片；獨立於 `v1.1.3` Automator / Shell 版，不互相影響）。

## 畫面預覽

![Google Drive Folder Mirror Tool 介面預覽](assets/screenshot.jpg)

## 特色

- **支援所有檔案格式**：照片、影片、PDF、Office 文件、壓縮檔、RAW、音訊等皆可完整遞迴下載並保留原資料夾結構（Google Docs / Sheets / Slides 原生文件會自動匯出成 `.docx` / `.xlsx` / `.pptx`）。
- **單一原生視窗**：免跳出多個對話框與終端機黑視窗。
- **內建環境管理**：
  - 自動偵測 `rclone` 狀態，未安裝可點擊「安裝 rclone」（透過 Homebrew，不常駐背景）。
  - 下拉選單隨時切換多個 Google 帳號，內建「新增連線」與「刪除連線」（預設唯讀權限更防誤刪）。
- **一鍵驗證並測試**：貼上資料夾 ID 或完整 Google Drive 網址後，點擊 **「驗證並測試」** 一次完成快速驗證（`--dirs-only`）與空跑測試（`--dry-run`）；點擊 **「開始下載」** 時若尚未驗證亦會自動先驗證。
- **原生資料夾選擇**：透過 macOS `NSOpenPanel` 挑選本機或外接硬碟路徑，並可一鍵在 Finder 打開。
- **即時進度條與統計**：即時解析 `rclone --use-json-log` 顯示已傳輸檔案數、容量、速度與預估剩餘時間，並同步寫入完整 Log 至 `~/Desktop/rclone_logs/`。
- **斷點續傳、防休眠與自動漏檔驗證**：內建 `/usr/bin/caffeinate -i` 防休眠，完成後可自動執行 `rclone check --one-way`。
- **可調整傳輸參數**：進階折疊區可微調同時下載數、檢查執行緒與 API 限速（tpslimit）。

## 檔案清單

- `main.swift`：SwiftUI 應用程式原始碼（`v2.5.0`）
- `AppIcon.icns`：已去背圓角的極簡雙資料夾 macOS App 圖示
- `build.sh`：免開 Xcode 的一鍵編譯腳本（`swiftc`）
- `Google Drive Folder Mirror Tool.app`：編譯完成的 macOS 應用程式，雙擊即可執行
- `Readme.md` / `Readme.html`：說明文件

## 使用方式

### 方法一：直接下載現成 App（推薦）
1. 下載 repo 內的 **`Google-Drive-Folder-Mirror-Tool-v2.6.3-macOS.zip`**（約 537 KB，Apple Silicon macOS 13.0+）並解壓縮。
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

## 自行重新編譯

只需有 Xcode Command Line Tools（免安裝完整 Xcode）：

```bash
bash build.sh
```

## 版本紀錄

- **v2.6.3**：修正旋轉動畫僅套用於任務執行中的 `arrow.triangle.2.circlepath` 圖示，驗證資料夾時的放大鏡圖示維持靜止。
- **v2.6.2**：任務執行與資料夾驗證期間，狀態列左側圖示新增平滑旋轉動畫，清楚提示目前正在背景進行中。
- **v2.6.1**：調整操作列排版，將「驗證並測試」、「開始下載」、「停止」按鈕改為靠右對齊，「完成後自動驗證漏檔」移至左側。
- **v2.6.0**：新增 Folder ID 本機歷史紀錄（`~/Library/Application Support/GoogleDriveFolderMirrorTool/history.json`），自動記錄每次正式下載成功時間、檔案數與容量；輸入框即時提示上次成功時間，並提供「歷史紀錄」視窗一鍵帶入或刪除。
- **v2.5.0**：正式更名為 **Google Drive Folder Mirror Tool**，並更新文案反映支援所有檔案類型。
- **v2.4.0**：合併「驗證資料夾」與「空跑測試」為單一按鈕 **「驗證並測試」**；點擊「開始下載」時若尚未驗證亦會自動先驗證通過再開始。
- **v2.3.2**：視窗左上角標題旁圖示改為直接使用新版去背雙資料夾 App Icon（`NSApp.applicationIconImage`）。
- **v2.3.1**：驗證資料夾加入 `--dirs-only` 參數，跳過列舉大量照片檔案，將驗證時間大幅縮短至約 1 秒內。
- **v2.3.0**：新增極簡雙資料夾 macOS App Icon（`AppIcon.icns`）；修正 `rclone` 同時使用 `--log-file` 時不會將 JSON 進度輸出至 GUI 進度條的問題，改由 App 即時接收進度並同步寫入 Log 檔。
- **v2.2.0**：在「新增連線」按鈕左側新增「刪除連線」按鈕與防呆確認視窗（呼叫 `rclone config delete`，不影響雲端檔案）。
- **v2.1.0**：整體 UI 字體加大兩級、控制項改為 `.large` 尺寸並同步加大視窗與 Log 等寬字體，提升閱讀舒適度。
- **v2.0.0**：全新獨立 SwiftUI 原生 macOS 視窗版本，整合環境檢測、多帳號管理、即時資料夾驗證、JSON 進度條與統計、掃描中提示、即時 Log 與自動漏檔驗證。
