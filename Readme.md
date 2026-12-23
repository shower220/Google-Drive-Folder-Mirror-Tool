# Google Drive Folder Mirror Tool (Universal) v2.11.4

專為 macOS 打造的 **SwiftUI 原生視窗版 Google Drive 資料夾批次下載工具**，支援所有檔案格式、斷點續傳與自動漏檔驗證。

> **Windows 版專區**：請前往 [`windows/`](windows/) 查看 C# (.NET 8) + WPF 原生視窗版（`v2.11.0(win)`），支援免安裝單一 `.exe` 並由 GitHub Actions 自動打包發佈至 Releases（版本與 macOS 同步，尾端加 `(win)`，Tag：`v*(win)`）。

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

- `main.swift`：SwiftUI 應用程式原始碼（`v2.11.4`）
- `AppIcon.icns`：已去背圓角的極簡雙資料夾 macOS App 圖示
- `build.sh`：免開 Xcode 的一鍵編譯腳本（`swiftc` + `lipo`，產出 Apple Silicon + Intel Universal Binary）
- `Google-Drive-Folder-Mirror-Tool-v2.11.4-macOS-Universal.zip`：已編譯打包的 macOS 通用版應用程式（支援 Apple Silicon 與 Intel Mac）
- `Readme.md` / `Readme.html`：說明文件

## 使用方式

### 方法一：直接下載現成 App（推薦）
1. 下載 repo 內的 **`Google-Drive-Folder-Mirror-Tool-v2.11.4-macOS-Universal.zip`**（**Apple Silicon + Intel Mac 通用版**，需 macOS 13.0+）並解壓縮。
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

## 重要版本紀錄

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
