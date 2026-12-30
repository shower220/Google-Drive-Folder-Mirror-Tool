import AppKit
import Foundation
import SwiftUI

// ============================================================
// Google Drive Folder Mirror Tool (SwiftUI 原生 macOS 應用程式)
// 版本: v2.16.0
// ============================================================

enum AppInfo {
    static let name = "Google Drive Folder Mirror Tool"
    static let version = "v2.16.0"
    static let repoURL = URL(string: "https://github.com/shower220/Google-Drive-Folder-Mirror-Tool")!
    static let tagsAPIURL = URL(string: "https://api.github.com/repos/shower220/Google-Drive-Folder-Mirror-Tool/tags?per_page=20")!
}

struct SharedOAuthClient: Codable, Equatable {
    var clientID: String
    var clientSecret: String
}

struct MirrorHistoryItem: Codable, Identifiable, Equatable {
    var id: String { folderID }
    let folderID: String
    var folderName: String?
    var remote: String
    var localPath: String
    var lastSuccessAt: Date
    var lastFileCount: Int
    var lastTotalBytesText: String
}

struct PendingDownloadJob: Codable, Equatable {
    let folderID: String
    var folderName: String?
    var remote: String
    var localPath: String
    var startedAt: Date
    var lastUpdatedAt: Date
    var lastFileCount: Int
    var lastTotalFiles: Int
    var lastTransferredBytesText: String
    var lastTotalBytesText: String
    var autoCheckAfterDownload: Bool
    var transfers: Int
    var checkers: Int
    var tpsLimit: Int
}

enum ValidationState: Equatable {
    case idle
    case validating
    case valid(folderID: String, folderName: String?, clearTeamDrive: Bool)
    case invalid(message: String)
}

enum TaskMode: String {
    case dryRun = "空跑測試"
    case download = "正式下載"
    case check = "漏檔驗證"
    case install = "安裝 rclone"
    case addRemote = "新增連線"
}

@MainActor
final class AppViewModel: ObservableObject {
    // 環境狀態
    @Published var rclonePath: String? = nil
    @Published var rcloneVersion: String = "檢查中..."
    @Published var remotes: [String] = []
    @Published var selectedRemote: String = ""
    @Published var latestAvailableVersion: String? = nil

    // 使用者設定
    @Published var folderInput: String = ""
    @Published var localPath: String = ""
    @Published var autoCheckAfterDownload: Bool = true
    @Published var transfers: Int = 6
    @Published var checkers: Int = 8
    @Published var tpsLimit: Int = 8

    // 驗證狀態
    @Published var validationState: ValidationState = .idle

    // 執行狀態
    @Published var isRunning: Bool = false
    @Published var currentMode: TaskMode? = nil
    @Published var statusHeadline: String = "就緒"
    @Published var statusDetail: String = "輸入 Google Drive 資料夾 ID（或網址）並選擇本機資料夾後即可開始。"
    @Published var statusBannerColor: Color = .secondary
    @Published var statusBannerIcon: String = "info.circle"
    @Published var isScanning: Bool = false

    // 進度統計
    @Published var progressValue: Double = 0.0
    @Published var hasKnownTotal: Bool = false
    @Published var transferredBytesText: String = "0 B"
    @Published var totalBytesText: String = "—"
    @Published var transferredFilesCount: Int = 0
    @Published var totalFilesCount: Int = 0
    @Published var listedCount: Int = 0
    @Published var speedText: String = "—"
    @Published var etaText: String = "—"
    @Published var errorCount: Int = 0

    // Log
    @Published var logLines: [String] = []
    @Published var activeLogFileURL: URL? = nil

    // 新增連線 Sheet / 刪除連線確認 / 歷史紀錄 / 未完成任務詢問
    @Published var showAddRemoteSheet: Bool = false
    @Published var showDeleteRemoteAlert: Bool = false
    @Published var showHistorySheet: Bool = false
    @Published var showResumePendingAlert: Bool = false
    @Published var showApplyOAuthToRemoteAlert: Bool = false
    @Published var historyLogsSizeText: String = "0 B"
    @Published var historyLogsFileCount: Int = 0
    @Published var showClearHistoryLogsAlert: Bool = false
    @Published var pendingJob: PendingDownloadJob? = nil
    @Published var historyItems: [MirrorHistoryItem] = []
    @Published var newRemoteName: String = "gdrive"
    @Published var newRemoteReadOnly: Bool = true
    @Published var sharedClientID: String = ""
    @Published var sharedClientSecret: String = ""

    private var currentProcess: Process? = nil
    private var stopRequested: Bool = false
    private let maxLogLines = 400
    private var stdoutBuffer = Data()
    private var stderrBuffer = Data()
    private var logFileHandle: FileHandle? = nil
    private var hasPromptedPendingJob: Bool = false
    private var lastPendingSaveDate: Date = .distantPast

    private let baseEnvPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    init() {
        print("[\(AppInfo.name) GUI] 啟動版本: \(AppInfo.version)")
        appendLog("[\(AppInfo.name) GUI] 啟動版本: \(AppInfo.version)")
        loadHistory()
        loadPendingJob()
        loadSharedOAuthClient()
        refreshHistoryLogsSize()
        refreshEnvironment()
        checkForUpdates()
    }

    // MARK: - 本機共用 Google API 憑證 (oauth_client.json)

    private var oauthClientFileURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GoogleDriveFolderMirrorTool", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("oauth_client.json")
    }

    var hasValidSharedOAuthClient: Bool {
        let cid = sharedClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let csecret = sharedClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        return !cid.isEmpty && !csecret.isEmpty
    }

    func loadSharedOAuthClient() {
        guard let data = try? Data(contentsOf: oauthClientFileURL),
              let saved = try? JSONDecoder().decode(SharedOAuthClient.self, from: data) else {
            sharedClientID = ""
            sharedClientSecret = ""
            return
        }
        sharedClientID = saved.clientID
        sharedClientSecret = saved.clientSecret
    }

    func saveSharedOAuthClient() {
        let cid = sharedClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let csecret = sharedClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if cid.isEmpty && csecret.isEmpty {
            try? FileManager.default.removeItem(at: oauthClientFileURL)
            sharedClientID = ""
            sharedClientSecret = ""
            appendLog("ℹ️ 已清除本機共用憑證，之後新增連線將使用預設 rclone 共用金鑰。")
            return
        }
        guard !cid.isEmpty && !csecret.isEmpty else {
            statusBannerIcon = "exclamationmark.triangle.fill"
            statusBannerColor = .orange
            statusHeadline = "共用憑證欄位未填完整"
            statusDetail = "請同時填寫 Client ID 與 Client Secret，或兩欄都留空清除。"
            return
        }
        let payload = SharedOAuthClient(clientID: cid, clientSecret: csecret)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(payload) {
            try? data.write(to: oauthClientFileURL, options: .atomic)
            sharedClientID = cid
            sharedClientSecret = csecret
            appendLog("✅ 已儲存本機共用 Google API 憑證（之後新增連線會自動套用）。")
            checkAndPromptApplyOAuthToSelectedRemote(clientID: cid)
        }
    }

    private func checkAndPromptApplyOAuthToSelectedRemote(clientID: String) {
        guard let rclone = rclonePath, !selectedRemote.isEmpty else { return }
        if isRunning {
            appendLog("ℹ️ 目前有任務執行中，已先儲存共用憑證；待任務結束後可再次點擊「儲存」以套用至現有連線「\(selectedRemote)」。")
            return
        }
        let remote = selectedRemote
        Task.detached(priority: .userInitiated) { [weak self] in
            let dump = Self.runQuickCommand(executable: rclone, arguments: ["config", "dump"])
            guard dump.exitCode == 0,
                  let data = dump.output.data(using: .utf8),
                  let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cfg = all[remote] as? [String: Any] else {
                return
            }
            let currentCID = (cfg["client_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if currentCID != clientID {
                await MainActor.run { [weak self] in
                    self?.showApplyOAuthToRemoteAlert = true
                }
            }
        }
    }

    func applySharedOAuthClientToSelectedRemote() {
        guard let rclone = rclonePath else { return }
        let remote = selectedRemote
        let cid = sharedClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let csecret = sharedClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remote.isEmpty, !cid.isEmpty, !csecret.isEmpty, !isRunning else { return }

        statusBannerIcon = "person.crop.circle.badge.checkmark"
        statusBannerColor = .blue
        statusHeadline = "正在套用憑證並開啟瀏覽器重新授權…"
        statusDetail = "請在自動開啟的瀏覽器頁面中完成「\(remote)」的 Google 帳號授權。"
        appendLog("▶ 正在將共用 client_id 套用至現有連線「\(remote)」，等待瀏覽器重新授權...")

        Task.detached(priority: .userInitiated) { [weak self] in
            let res = Self.runQuickCommand(
                executable: rclone,
                arguments: [
                    "config", "update", remote,
                    "client_id=\(cid)",
                    "client_secret=\(csecret)"
                ]
            )
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if res.exitCode == 0 {
                    self.statusBannerIcon = "checkmark.circle.fill"
                    self.statusBannerColor = .green
                    self.statusHeadline = "已套用專屬 Client ID"
                    self.statusDetail = "連線「\(remote)」已更新完成並重新授權。"
                    self.appendLog("✅ 已將共用 client_id 套用至現有連線「\(remote)」並完成重新授權。")
                } else {
                    let msg = res.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.statusBannerIcon = "xmark.octagon.fill"
                    self.statusBannerColor = .red
                    self.statusHeadline = "套用共用憑證失敗"
                    self.statusDetail = msg.isEmpty ? "請確認 Google Cloud OAuth 同意畫面已將此 Gmail 加入 Test users。" : msg
                    self.appendLog("❌ 套用共用憑證至「\(remote)」失敗：\(self.statusDetail)")
                }
            }
        }
    }

    func clearSharedOAuthClient() {
        sharedClientID = ""
        sharedClientSecret = ""
        try? FileManager.default.removeItem(at: oauthClientFileURL)
        appendLog("ℹ️ 已清除本機共用憑證，之後新增連線將使用預設 rclone 共用金鑰。")
    }

    // MARK: - 檢查 GitHub 是否有新版本

    func checkForUpdates() {
        var req = URLRequest(url: AppInfo.tagsAPIURL)
        req.timeoutInterval = 8
        req.setValue("Google-Drive-Folder-Mirror-Tool/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")

        Task.detached { [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(for: req),
                  let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return
            }

            var bestTag: String? = nil
            for entry in list {
                guard let name = entry["name"] as? String else { continue }
                guard Self.parseSemVer(name) != nil else { continue }
                if let currentBest = bestTag {
                    if Self.isVersion(name, newerThan: currentBest) {
                        bestTag = name
                    }
                } else {
                    bestTag = name
                }
            }

            guard let newest = bestTag, Self.isVersion(newest, newerThan: AppInfo.version) else {
                await MainActor.run { [weak self] in
                    self?.latestAvailableVersion = nil
                }
                return
            }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.latestAvailableVersion = newest
                self.appendLog("🔔 GitHub 有新版本：\(newest)（目前版本：\(AppInfo.version)）")
            }
        }
    }

    nonisolated private static func parseSemVer(_ version: String) -> [Int]? {
        let cleaned = version.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"^v"#, with: "", options: .regularExpression)
        let parts = cleaned.split(separator: ".").map { Int($0) }
        guard parts.count >= 2 && parts.count <= 3 && parts.allSatisfy({ $0 != nil }) else {
            return nil
        }
        var nums = parts.compactMap { $0 }
        while nums.count < 3 { nums.append(0) }
        return nums
    }

    nonisolated private static func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        guard let a = parseSemVer(lhs), let b = parseSemVer(rhs) else { return false }
        for i in 0..<3 {
            if a[i] != b[i] { return a[i] > b[i] }
        }
        return false
    }

    // MARK: - 未完成下載任務紀錄 (pending_job.json)

    private var pendingJobFileURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GoogleDriveFolderMirrorTool", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pending_job.json")
    }

    func loadPendingJob() {
        guard let data = try? Data(contentsOf: pendingJobFileURL) else {
            pendingJob = nil
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        pendingJob = try? decoder.decode(PendingDownloadJob.self, from: data)
    }

    private func savePendingJob(_ job: PendingDownloadJob) {
        pendingJob = job
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(job) {
            try? data.write(to: pendingJobFileURL, options: .atomic)
        }
    }

    func clearPendingJob() {
        pendingJob = nil
        try? FileManager.default.removeItem(at: pendingJobFileURL)
    }

    func resumePendingJob() {
        guard let job = pendingJob else { return }
        showResumePendingAlert = false
        folderInput = job.folderID
        localPath = job.localPath
        if remotes.contains(job.remote) {
            selectedRemote = job.remote
        }
        autoCheckAfterDownload = job.autoCheckAfterDownload
        transfers = job.transfers
        checkers = job.checkers
        tpsLimit = job.tpsLimit
        validationState = .idle
        appendLog("▶ 準備續傳上次未完成的任務：\(job.folderID) → \(job.localPath)")
        validateAndStart(dryRun: false)
    }

    private func updatePendingProgressIfNeeded() {
        guard currentMode == .download, var job = pendingJob else { return }
        let now = Date()
        guard now.timeIntervalSince(lastPendingSaveDate) >= 5.0 else { return }
        lastPendingSaveDate = now
        job.lastUpdatedAt = now
        job.lastFileCount = transferredFilesCount
        job.lastTotalFiles = totalFilesCount
        job.lastTransferredBytesText = transferredBytesText
        job.lastTotalBytesText = totalBytesText
        savePendingJob(job)
    }

    // MARK: - 本機歷史紀錄 (~/Library/Application Support/GoogleDriveFolderMirrorTool/history.json)

    private var historyFileURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GoogleDriveFolderMirrorTool", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    var matchedHistoryForCurrentInput: MirrorHistoryItem? {
        let fid = Self.extractFolderID(from: folderInput)
        guard !fid.isEmpty else { return nil }
        return historyItems.first(where: { $0.folderID == fid })
    }

    func loadHistory() {
        guard let data = try? Data(contentsOf: historyFileURL) else {
            historyItems = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let items = try? decoder.decode([MirrorHistoryItem].self, from: data) {
            historyItems = items.sorted(by: { $0.lastSuccessAt > $1.lastSuccessAt })
        }
    }

    private func saveHistory() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(historyItems) {
            try? data.write(to: historyFileURL, options: .atomic)
        }
    }

    private func recordSuccessfulDownload(folderID: String, folderName: String?, remote: String, localPath: String, fileCount: Int, totalBytesText: String) {
        let item = MirrorHistoryItem(
            folderID: folderID,
            folderName: folderName,
            remote: remote,
            localPath: localPath,
            lastSuccessAt: Date(),
            lastFileCount: fileCount,
            lastTotalBytesText: totalBytesText
        )
        historyItems.removeAll(where: { $0.folderID == folderID })
        historyItems.insert(item, at: 0)
        saveHistory()
    }

    func applyHistoryItem(_ item: MirrorHistoryItem) {
        folderInput = item.folderID
        localPath = item.localPath
        if remotes.contains(item.remote) {
            selectedRemote = item.remote
        }
        validationState = .idle
        showHistorySheet = false
        appendLog("已帶入歷史紀錄：\(item.folderID)（上次成功：\(Self.formatHistoryDate(item.lastSuccessAt))）")
    }

    func deleteHistoryItem(_ item: MirrorHistoryItem) {
        historyItems.removeAll(where: { $0.folderID == item.folderID })
        saveHistory()
    }

    func clearAllHistory() {
        historyItems.removeAll()
        saveHistory()
    }

    static func formatHistoryDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy/MM/dd HH:mm"
        return df.string(from: date)
    }

    // MARK: - 環境偵測

    func refreshEnvironment() {
        Task.detached { [weak self] in
            let found = Self.findExecutable(named: "rclone")
            var ver = "未安裝"
            var foundRemotes: [String] = []

            if let path = found {
                let vOut = Self.runQuickCommand(executable: path, arguments: ["--version"])
                if let firstLine = vOut.output.split(separator: "\n").first {
                    ver = String(firstLine)
                } else {
                    ver = "已安裝"
                }

                let rOut = Self.runQuickCommand(executable: path, arguments: ["listremotes", "--long"])
                for line in rOut.output.split(separator: "\n") {
                    let parts = line.split(whereSeparator: { $0.isWhitespace })
                    if parts.count >= 2 && parts[1] == "drive" {
                        let name = String(parts[0]).trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                        if !name.isEmpty {
                            foundRemotes.append(name)
                        }
                    }
                }
            }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.rclonePath = found
                self.rcloneVersion = ver
                self.remotes = foundRemotes
                if !foundRemotes.contains(self.selectedRemote) {
                    self.selectedRemote = foundRemotes.first ?? ""
                }
                if found == nil {
                    self.statusBannerIcon = "exclamationmark.triangle.fill"
                    self.statusBannerColor = .orange
                    self.statusHeadline = "尚未安裝 rclone"
                    self.statusDetail = "點擊上方「安裝 rclone」即可透過 Homebrew 自動安裝（不常駐背景）。"
                } else if foundRemotes.isEmpty {
                    self.statusBannerIcon = "person.crop.circle.badge.plus"
                    self.statusBannerColor = .blue
                    self.statusHeadline = "尚未設定 Google Drive 連線"
                    self.statusDetail = "點擊上方「新增連線」透過瀏覽器完成一次授權即可。"
                } else if !self.isRunning {
                    self.statusBannerIcon = "checkmark.circle"
                    self.statusBannerColor = .secondary
                    self.statusHeadline = "環境就緒"
                    self.statusDetail = "目前使用連線「\(self.selectedRemote)」，可輸入資料夾 ID 開始驗證。"
                }
                if !self.hasPromptedPendingJob,
                   !self.isRunning,
                   let pending = self.pendingJob,
                   found != nil,
                   !foundRemotes.isEmpty {
                    self.hasPromptedPendingJob = true
                    self.folderInput = pending.folderID
                    self.localPath = pending.localPath
                    if foundRemotes.contains(pending.remote) {
                        self.selectedRemote = pending.remote
                    }
                    self.showResumePendingAlert = true
                }
            }
        }
    }

    // MARK: - 安裝 rclone

    func installRclone() {
        guard !isRunning else { return }
        guard let brewPath = Self.findExecutable(named: "brew") else {
            statusBannerIcon = "xmark.octagon.fill"
            statusBannerColor = .red
            statusHeadline = "找不到 Homebrew"
            statusDetail = "請先安裝 Homebrew (https://brew.sh)，再回來點擊安裝 rclone。"
            appendLog("❌ 未偵測到 Homebrew (/opt/homebrew/bin/brew 或 /usr/local/bin/brew)")
            return
        }

        prepareRun(mode: .install, headline: "正在透過 Homebrew 安裝 rclone…", detail: "rclone 為純命令列工具，不會常駐背景。")
        appendLog("▶ 執行: \(brewPath) install rclone")

        runStreamingProcess(
            executable: brewPath,
            arguments: ["install", "rclone"],
            parseRcloneJSON: false
        ) { [weak self] exitCode in
            guard let self = self else { return }
            self.finishRun()
            if exitCode == 0 {
                self.statusBannerIcon = "checkmark.circle.fill"
                self.statusBannerColor = .green
                self.statusHeadline = "rclone 安裝完成"
                self.statusDetail = "接著請點擊「新增連線」完成 Google Drive 瀏覽器授權。"
                self.appendLog("✅ rclone 安裝完成！")
                self.refreshEnvironment()
                self.sendNotification(title: "\(AppInfo.name) (\(AppInfo.version))", body: "rclone 安裝完成，請新增 Google Drive 連線。")
            } else {
                self.statusBannerIcon = "xmark.octagon.fill"
                self.statusBannerColor = .red
                self.statusHeadline = "rclone 安裝失敗（代碼: \(exitCode)）"
                self.statusDetail = "請查看下方紀錄視窗瞭解詳細原因。"
            }
        }
    }

    // MARK: - 新增 Google Drive 連線

    func createRemote() {
        guard !isRunning, let rclone = rclonePath else { return }
        let trimmed = newRemoteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            statusBannerIcon = "exclamationmark.triangle.fill"
            statusBannerColor = .orange
            statusHeadline = "連線名稱格式不正確"
            statusDetail = "請只使用英文字母、數字、底線 (_) 或連字號 (-)。"
            return
        }

        let cid = sharedClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let csecret = sharedClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if cid.isEmpty != csecret.isEmpty {
            statusBannerIcon = "exclamationmark.triangle.fill"
            statusBannerColor = .orange
            statusHeadline = "共用憑證欄位未填完整"
            statusDetail = "請在主畫面「進階傳輸參數」同時填寫 Client ID 與 Client Secret，或兩欄都留空使用預設。"
            return
        }

        showAddRemoteSheet = false
        let scope = newRemoteReadOnly ? "drive.readonly" : "drive"
        var createArgs = ["config", "create", trimmed, "drive", "scope=\(scope)"]
        if !cid.isEmpty && !csecret.isEmpty {
            createArgs.append("client_id=\(cid)")
            createArgs.append("client_secret=\(csecret)")
            appendLog("▶ 新增連線「\(trimmed)」(權限: \(scope)，套用本機共用 client_id)，等待瀏覽器授權...")
        } else {
            appendLog("▶ 新增連線「\(trimmed)」(權限: \(scope))，等待瀏覽器授權...")
        }

        prepareRun(
            mode: .addRemote,
            headline: "正在開啟瀏覽器進行 Google 授權…",
            detail: "請在彈出的瀏覽器視窗登入 Google 帳號並按「允許」。"
        )

        runStreamingProcess(
            executable: rclone,
            arguments: createArgs,
            parseRcloneJSON: false
        ) { [weak self] exitCode in
            guard let self = self else { return }
            self.finishRun()
            if exitCode == 0 {
                self.selectedRemote = trimmed
                self.validationState = .idle
                self.statusBannerIcon = "checkmark.circle.fill"
                self.statusBannerColor = .green
                self.statusHeadline = "連線「\(trimmed)」授權成功"
                self.statusDetail = "現在可以貼上 Google Drive 資料夾 ID 並點擊「驗證資料夾」。"
                self.appendLog("✅ 連線「\(trimmed)」設定完成！")
                self.refreshEnvironment()
                self.sendNotification(title: "\(AppInfo.name) (\(AppInfo.version))", body: "Google Drive 連線「\(trimmed)」設定完成！")
            } else {
                self.statusBannerIcon = "xmark.octagon.fill"
                self.statusBannerColor = .red
                self.statusHeadline = "授權未完成（代碼: \(exitCode)）"
                self.statusDetail = "請查看下方紀錄視窗，或重新點擊「新增連線」。"
            }
        }
    }

    // MARK: - 刪除 Google Drive 連線

    func deleteSelectedRemote() {
        guard !isRunning, let rclone = rclonePath else { return }
        let target = selectedRemote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }

        appendLog("▶ 正在刪除連線「\(target)」...")
        Task.detached { [weak self] in
            let res = Self.runQuickCommand(
                executable: rclone,
                arguments: ["config", "delete", target]
            )
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if res.exitCode == 0 {
                    self.validationState = .idle
                    self.selectedRemote = ""
                    self.statusBannerIcon = "trash.circle.fill"
                    self.statusBannerColor = .secondary
                    self.statusHeadline = "已刪除連線「\(target)」"
                    self.statusDetail = "本機授權已移除（不會影響任何雲端檔案）。"
                    self.appendLog("✅ 已刪除連線「\(target)」。")
                    self.refreshEnvironment()
                } else {
                    let errMsg = res.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.statusBannerIcon = "xmark.octagon.fill"
                    self.statusBannerColor = .red
                    self.statusHeadline = "刪除連線失敗（代碼: \(res.exitCode)）"
                    self.statusDetail = errMsg.isEmpty ? "請查看下方紀錄視窗。" : errMsg
                    self.appendLog("❌ 刪除連線「\(target)」失敗：\(errMsg)")
                }
            }
        }
    }

    // MARK: - 資料夾 ID 擷取與驗證

    static func extractFolderID(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let regex = try? NSRegularExpression(pattern: #"/folders/([a-zA-Z0-9_-]+)"#),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let range = Range(match.range(at: 1), in: trimmed) {
            return String(trimmed[range])
        }
        if let regex = try? NSRegularExpression(pattern: #"[\?&]id=([a-zA-Z0-9_-]+)"#),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let range = Range(match.range(at: 1), in: trimmed) {
            return String(trimmed[range])
        }
        return trimmed
    }

    func validateAndStart(dryRun: Bool) {
        guard !isRunning else { return }
        if case .validating = validationState { return }
        if case .valid = validationState {
            startCopy(dryRun: dryRun)
            return
        }
        validateFolder(thenStartDryRun: dryRun)
    }

    func validateFolder(thenStartDryRun: Bool? = nil) {
        guard !isRunning else { return }
        guard let rclone = rclonePath else {
            validationState = .invalid(message: "尚未安裝 rclone")
            return
        }
        guard !selectedRemote.isEmpty else {
            validationState = .invalid(message: "請先新增或選擇 Google Drive 連線")
            return
        }

        let fid = Self.extractFolderID(from: folderInput)
        guard fid.range(of: #"^[a-zA-Z0-9_-]{10,}$"#, options: .regularExpression) != nil else {
            validationState = .invalid(message: "ID 格式不正確，請貼上資料夾 ID 或包含 /folders/ID 的網址")
            return
        }

        let remote = selectedRemote
        validationState = .validating
        statusBannerIcon = "magnifyingglass.circle"
        statusBannerColor = .blue
        statusHeadline = "正在驗證資料夾 ID…"
        statusDetail = "正在確認 \(fid) 是否存在且有讀取權限（約 1 秒）。"
        appendLog("⏳ 正在驗證資料夾 ID：\(fid)（連線: \(remote)）...")

        Task.detached { [weak self] in
            // 嘗試 1：使用 --dirs-only 跳過大量檔案，只發送最小 API 請求驗證存在與權限（通常 < 1 秒）
            let first = Self.runQuickCommand(
                executable: rclone,
                arguments: [
                    "lsf", "\(remote):",
                    "--drive-root-folder-id", fid,
                    "--dirs-only",
                    "--max-depth", "1",
                    "--timeout", "15s",
                    "--contimeout", "10s",
                    "--retries", "1"
                ]
            )
            if first.exitCode == 0 {
                let nameResult = Self.fetchGoogleDriveFolderName(rclone: rclone, remote: remote, folderID: fid)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    let resolvedName = self.resolveFolderNameWithFallback(folderID: fid, fetched: nameResult.name)
                    self.validationState = .valid(folderID: fid, folderName: resolvedName, clearTeamDrive: false)
                    if let name = nameResult.name {
                        self.appendLog("✅ 資料夾驗證成功：\(name)（\(fid)）")
                    } else if let fallback = resolvedName {
                        self.appendLog("✅ 資料夾驗證成功：\(fallback)（\(fid)，使用本機快取名稱）")
                    } else {
                        self.appendLog("✅ 資料夾驗證成功：\(fid)")
                        if let reason = nameResult.errorReason {
                            self.appendLog("⚠️ 無法取得來源資料夾名稱（\(reason)）")
                        }
                    }
                    if let dryRun = thenStartDryRun {
                        self.startCopy(dryRun: dryRun)
                    }
                }
                return
            }

            // 嘗試 2：清空 team_drive 後重試（相容跨共用雲端硬碟）
            let second = Self.runQuickCommand(
                executable: rclone,
                arguments: [
                    "lsf", "\(remote):",
                    "--drive-team-drive", "",
                    "--drive-root-folder-id", fid,
                    "--dirs-only",
                    "--max-depth", "1",
                    "--timeout", "15s",
                    "--contimeout", "10s",
                    "--retries", "1"
                ]
            )
            if second.exitCode == 0 {
                let nameResult = Self.fetchGoogleDriveFolderName(rclone: rclone, remote: remote, folderID: fid)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    let resolvedName = self.resolveFolderNameWithFallback(folderID: fid, fetched: nameResult.name)
                    self.validationState = .valid(folderID: fid, folderName: resolvedName, clearTeamDrive: true)
                    if let name = nameResult.name {
                        self.appendLog("✅ 資料夾驗證成功（跨共用雲端硬碟模式）：\(name)（\(fid)）")
                    } else if let fallback = resolvedName {
                        self.appendLog("✅ 資料夾驗證成功（跨共用雲端硬碟模式）：\(fallback)（\(fid)，使用本機快取名稱）")
                    } else {
                        self.appendLog("✅ 資料夾驗證成功（跨共用雲端硬碟模式）：\(fid)")
                        if let reason = nameResult.errorReason {
                            self.appendLog("⚠️ 無法取得來源資料夾名稱（\(reason)）")
                        }
                    }
                    if let dryRun = thenStartDryRun {
                        self.startCopy(dryRun: dryRun)
                    }
                }
                return
            }

            let errMsg = second.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            let shortMsg = errMsg.split(separator: "\n").suffix(3).joined(separator: " ")
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                let msg = shortMsg.isEmpty ? "找不到或無權限存取此資料夾" : shortMsg
                self.validationState = .invalid(message: msg)
                self.statusBannerIcon = "xmark.octagon.fill"
                self.statusBannerColor = .red
                self.statusHeadline = "資料夾驗證失敗"
                self.statusDetail = msg
                self.appendLog("❌ 驗證失敗：\(msg)")
            }
        }
    }

    // MARK: - 選擇本機資料夾

    func chooseLocalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "選擇儲存位置"
        panel.message = "請選擇要下載儲存的本機（或外接硬碟）資料夾"
        if panel.runModal() == .OK, let url = panel.url {
            localPath = url.path
            appendLog("📁 已選擇本機儲存路徑：\(url.path)")
        }
    }

    func revealLocalFolder() {
        guard !localPath.isEmpty else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: localPath)
    }

    func openActiveLogFile() {
        guard let url = activeLogFileURL else { return }
        NSWorkspace.shared.open(url)
    }

    func clearLogs() {
        logLines.removeAll()
    }

    // MARK: - 執行下載 / 空跑測試

    var canStartTask: Bool {
        if isRunning || rclonePath == nil || selectedRemote.isEmpty || localPath.isEmpty {
            return false
        }
        if case .validating = validationState {
            return false
        }
        return !folderInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func startCopy(dryRun: Bool) {
        guard !isRunning else { return }
        guard let rclone = rclonePath else { return }
        guard case let .valid(folderID, folderName, clearTeamDrive) = validationState else { return }
        guard !localPath.isEmpty else { return }

        let baseLocalPath = localPath
        let safeFolderName = folderName.map { Self.sanitizeFolderName($0) }.flatMap { $0.isEmpty ? nil : $0 }
        let destinationPath: String
        if let safeName = safeFolderName {
            destinationPath = (baseLocalPath as NSString).appendingPathComponent(safeName)
            if !dryRun {
                do {
                    try FileManager.default.createDirectory(atPath: destinationPath, withIntermediateDirectories: true)
                } catch {
                    statusBannerIcon = "xmark.octagon.fill"
                    statusBannerColor = .red
                    statusHeadline = "無法建立本機資料夾"
                    statusDetail = "\(destinationPath)：\(error.localizedDescription)"
                    appendLog("❌ 無法建立本機目標資料夾：\(destinationPath)（\(error.localizedDescription)）")
                    return
                }
            }
        } else {
            destinationPath = baseLocalPath
            if !dryRun {
                appendLog("⚠️ 未取得來源資料夾名稱，將直接寫入本機路徑：\(destinationPath)")
            }
        }

        let logURL = makeLogFileURL(folderID: folderID, prefix: dryRun ? "dryrun" : "download")
        activeLogFileURL = logURL
        openLogFileHandle(at: logURL)

        let mode: TaskMode = dryRun ? .dryRun : .download
        if !dryRun {
            lastPendingSaveDate = Date()
            savePendingJob(PendingDownloadJob(
                folderID: folderID,
                folderName: safeFolderName,
                remote: selectedRemote,
                localPath: baseLocalPath,
                startedAt: Date(),
                lastUpdatedAt: Date(),
                lastFileCount: 0,
                lastTotalFiles: 0,
                lastTransferredBytesText: "0 B",
                lastTotalBytesText: "—",
                autoCheckAfterDownload: autoCheckAfterDownload,
                transfers: transfers,
                checkers: checkers,
                tpsLimit: tpsLimit
            ))
        }
        prepareRun(
            mode: mode,
            headline: dryRun ? "⏳ 正在掃描清單（空跑測試）…" : "⏳ 正在掃描雲端與本機資料夾清單…",
            detail: "檔案超過上萬筆時，進度條開始顯示前可能需要 1～3 分鐘，屬正常現象。"
        )
        isScanning = true
        hasKnownTotal = false
        progressValue = 0

        var args: [String] = [
            "copy",
            "\(selectedRemote):",
            destinationPath,
            "--drive-root-folder-id", folderID,
            "--fast-list",
            "--transfers", "\(transfers)",
            "--checkers", "\(checkers)",
            "--tpslimit", "\(tpsLimit)",
            "--retries", "10",
            "--low-level-retries", "20",
            "--use-json-log",
            "--stats", "1s",
            "--stats-log-level", "INFO",
            "--log-level", "INFO"
        ]
        if clearTeamDrive {
            args.append(contentsOf: ["--drive-team-drive", ""])
        }
        if dryRun {
            args.append("--dry-run")
        }

        // 用 caffeinate -i 防止 Mac 在下載期間休眠
        let executable: String
        let finalArgs: [String]
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/caffeinate") {
            executable = "/usr/bin/caffeinate"
            finalArgs = ["-i", rclone] + args
        } else {
            executable = rclone
            finalArgs = args
        }

        appendLog("▶ 開始\(mode.rawValue) | 連線: \(selectedRemote) | ID: \(folderID)")
        appendLog("   目標路徑: \(destinationPath)\(safeFolderName != nil ? "（已包含來源資料夾名稱）" : "")")
        appendLog("   紀錄檔案: \(logURL.path)")
        appendLog("⏳ 正在掃描雲端與本機資料夾清單，請稍候...")

        runStreamingProcess(
            executable: executable,
            arguments: finalArgs,
            parseRcloneJSON: true
        ) { [weak self] exitCode in
            guard let self = self else { return }
            let wasStopped = self.stopRequested
            self.finishRun()

            if wasStopped {
                self.statusBannerIcon = "stop.circle.fill"
                self.statusBannerColor = .orange
                self.statusHeadline = "已停止\(mode.rawValue)"
                self.statusDetail = "下次只要用相同設定再按「開始下載」，就會自動斷點續傳。"
                self.appendLog("⏹ 使用者已手動停止任務（可隨時續傳）。")
                return
            }

            if exitCode == 0 {
                if dryRun {
                    self.progressValue = 1.0
                    self.hasKnownTotal = true
                    self.statusBannerIcon = "checkmark.circle.fill"
                    self.statusBannerColor = .green
                    self.statusHeadline = "✅ 空跑測試成功！（未實際下載任何檔案）"
                    self.statusDetail = "將下載至：\(destinationPath)"
                    self.appendLog("✅ 空跑測試成功！詳細紀錄已存於：\(logURL.path)")
                    self.sendNotification(title: "\(AppInfo.name) (\(AppInfo.version))", body: "空跑測試成功！可點擊「開始下載」。")
                } else {
                    self.progressValue = 1.0
                    self.hasKnownTotal = true
                    self.statusBannerIcon = "checkmark.circle.fill"
                    self.statusBannerColor = .green
                    self.statusHeadline = "✅ 正式下載完成！"
                    self.statusDetail = self.autoCheckAfterDownload ? "即將自動執行漏檔驗證…" : "所有檔案已下載至：\(destinationPath)"
                    self.appendLog("✅ 正式下載完成！（結束代碼: 0）")
                    self.recordSuccessfulDownload(
                        folderID: folderID,
                        folderName: safeFolderName,
                        remote: self.selectedRemote,
                        localPath: baseLocalPath,
                        fileCount: max(self.transferredFilesCount, self.totalFilesCount),
                        totalBytesText: self.totalBytesText == "—" ? self.transferredBytesText : self.totalBytesText
                    )
                    self.clearPendingJob()
                    if self.autoCheckAfterDownload {
                        self.startCheck(folderID: folderID, destinationPath: destinationPath, clearTeamDrive: clearTeamDrive)
                    } else {
                        self.sendNotification(title: "\(AppInfo.name) (\(AppInfo.version))", body: "正式下載完成！")
                    }
                }
            } else {
                self.statusBannerIcon = "xmark.octagon.fill"
                self.statusBannerColor = .red
                self.statusHeadline = "⚠️ \(mode.rawValue)發生錯誤（代碼: \(exitCode)）"
                self.statusDetail = "可檢視下方紀錄或開啟 Log 檔；重新點擊「開始下載」可自動續傳。"
                self.appendLog("⚠️ 執行結束，代碼: \(exitCode)。紀錄檔: \(logURL.path)")
            }
        }
    }

    private func startCheck(folderID: String, destinationPath: String, clearTeamDrive: Bool) {
        guard let rclone = rclonePath else { return }
        let logURL = makeLogFileURL(folderID: folderID, prefix: "check")
        activeLogFileURL = logURL
        openLogFileHandle(at: logURL)

        prepareRun(
            mode: .check,
            headline: "⏳ 正在執行漏檔驗證 (rclone check)…",
            detail: "比對雲端與本機檔案清單，確認是否有遺漏或大小不符。"
        )
        isScanning = true
        appendLog("⏳ 正在掃描並比對漏檔 (rclone check --one-way)，請稍候...")

        var args: [String] = [
            "check",
            "\(selectedRemote):",
            destinationPath,
            "--drive-root-folder-id", folderID,
            "--one-way",
            "--fast-list",
            "--use-json-log",
            "--log-level", "INFO"
        ]
        if clearTeamDrive {
            args.append(contentsOf: ["--drive-team-drive", ""])
        }

        runStreamingProcess(
            executable: rclone,
            arguments: args,
            parseRcloneJSON: true
        ) { [weak self] exitCode in
            guard let self = self else { return }
            self.finishRun()
            if exitCode == 0 {
                self.progressValue = 1.0
                self.hasKnownTotal = true
                self.statusBannerIcon = "checkmark.seal.fill"
                self.statusBannerColor = .green
                self.statusHeadline = "✅ 下載完成且驗證通過：無漏檔！"
                self.statusDetail = "雲端與本機檔案完全一致，可以安心使用或整理了。"
                self.appendLog("✅ 漏檔驗證通過：0 differences found！")
                self.sendNotification(title: "\(AppInfo.name) (\(AppInfo.version))", body: "下載完成且驗證無漏檔！")
            } else {
                self.statusBannerIcon = "exclamationmark.triangle.fill"
                self.statusBannerColor = .orange
                self.statusHeadline = "⚠️ 漏檔驗證發現差異（代碼: \(exitCode)）"
                self.statusDetail = "請打開 Log 檔查看詳情，或再按一次「開始下載」補齊遺漏檔案。"
                self.appendLog("⚠️ 驗證發現差異（代碼: \(exitCode)），請檢查 Log：\(logURL.path)")
            }
        }
    }

    func stopCurrentTask() {
        guard isRunning, let proc = currentProcess, proc.isRunning else { return }
        stopRequested = true
        appendLog("⏹ 正在停止目前任務...")
        proc.terminate()
    }

    // MARK: - 程序執行與 JSON 進度解析

    private func prepareRun(mode: TaskMode, headline: String, detail: String) {
        stopRequested = false
        isRunning = true
        currentMode = mode
        statusBannerIcon = "arrow.triangle.2.circlepath"
        statusBannerColor = .blue
        statusHeadline = headline
        statusDetail = detail
        transferredBytesText = "0 B"
        totalBytesText = "—"
        transferredFilesCount = 0
        totalFilesCount = 0
        listedCount = 0
        speedText = "—"
        etaText = "—"
        errorCount = 0
        progressValue = 0
        hasKnownTotal = false
        isScanning = (mode == .dryRun || mode == .download || mode == .check)
    }

    private func finishRun() {
        isRunning = false
        isScanning = false
        currentProcess = nil
        closeLogFileHandle()
    }

    private func openLogFileHandle(at url: URL) {
        closeLogFileHandle()
        FileManager.default.createFile(atPath: url.path, contents: nil)
        logFileHandle = try? FileHandle(forWritingTo: url)
    }

    private func writeRawLineToLogFile(_ line: String) {
        guard let handle = logFileHandle, let data = (line + "\n").data(using: .utf8) else { return }
        try? handle.write(contentsOf: data)
    }

    private func closeLogFileHandle() {
        if let handle = logFileHandle {
            try? handle.close()
            logFileHandle = nil
        }
        refreshHistoryLogsSize()
    }

    private func runStreamingProcess(
        executable: String,
        arguments: [String],
        parseRcloneJSON: Bool,
        completion: @escaping @MainActor (Int32) -> Void
    ) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = baseEnvPath + (env["PATH"].map { ":\($0)" } ?? "")
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        stdoutBuffer.removeAll()
        stderrBuffer.removeAll()

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            DispatchQueue.main.async {
                self?.consumeOutputData(data, isError: false, parseRcloneJSON: parseRcloneJSON)
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            DispatchQueue.main.async {
                self?.consumeOutputData(data, isError: true, parseRcloneJSON: parseRcloneJSON)
            }
        }

        proc.terminationHandler = { process in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            let code = process.terminationStatus
            DispatchQueue.main.async {
                completion(code)
            }
        }

        currentProcess = proc
        do {
            try proc.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            appendLog("❌ 無法啟動程序：\(error.localizedDescription)")
            completion(-1)
        }
    }

    private func consumeOutputData(_ data: Data, isError: Bool, parseRcloneJSON: Bool) {
        if isError {
            stderrBuffer.append(data)
            flushLines(from: &stderrBuffer, parseRcloneJSON: parseRcloneJSON)
        } else {
            stdoutBuffer.append(data)
            flushLines(from: &stdoutBuffer, parseRcloneJSON: parseRcloneJSON)
        }
    }

    private func flushLines(from buffer: inout Data, parseRcloneJSON: Bool) {
        let newline = Data([0x0A])
        while let range = buffer.range(of: newline) {
            let lineData = buffer.subdata(in: 0..<range.lowerBound)
            buffer.removeSubrange(0..<range.upperBound)
            guard let line = String(data: lineData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !line.isEmpty else { continue }

            writeRawLineToLogFile(line)
            if parseRcloneJSON && line.hasPrefix("{") && handleRcloneJSONLine(line) {
                continue
            }
            appendLog(line)
        }
    }

    private func handleRcloneJSONLine(_ line: String) -> Bool {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }

        // 解析即時統計物件
        if let stats = obj["stats"] as? [String: Any] {
            let bytes = (stats["bytes"] as? NSNumber)?.doubleValue ?? 0
            let totalBytes = (stats["totalBytes"] as? NSNumber)?.doubleValue ?? 0
            let transfers = (stats["transfers"] as? NSNumber)?.intValue ?? 0
            let totalTransfers = (stats["totalTransfers"] as? NSNumber)?.intValue ?? 0
            let listed = (stats["listed"] as? NSNumber)?.intValue ?? 0
            let elapsedSec = (stats["elapsedTime"] as? NSNumber)?.doubleValue ?? 0
            let speed = (stats["speed"] as? NSNumber)?.doubleValue ?? 0
            let eta = (stats["eta"] as? NSNumber)?.doubleValue
            let errs = (stats["errors"] as? NSNumber)?.intValue ?? 0

            transferredBytesText = Self.formatBytes(bytes)
            totalBytesText = totalBytes > 0 ? Self.formatBytes(totalBytes) : "—"
            transferredFilesCount = transfers
            totalFilesCount = totalTransfers
            listedCount = listed
            speedText = speed > 0 ? "\(Self.formatBytes(speed))/s" : "—"
            etaText = eta.map { Self.formatDuration($0) } ?? "—"
            errorCount = errs

            if totalBytes > 0 || totalTransfers > 0 {
                isScanning = false
                hasKnownTotal = totalBytes > 0
                if totalBytes > 0 {
                    progressValue = min(max(bytes / totalBytes, 0.0), 1.0)
                }
                if let mode = currentMode, mode == .download || mode == .dryRun {
                    statusHeadline = "正在執行\(mode.rawValue)…"
                    statusDetail = "已完成 \(transfers) / \(totalTransfers) 個檔案（\(transferredBytesText) / \(totalBytesText)）"
                }
                updatePendingProgressIfNeeded()
            } else if isScanning && (listed > 0 || elapsedSec > 0) {
                let elapsedText = Self.formatDuration(elapsedSec)
                if listed > 0 {
                    statusDetail = "已掃描 \(listed) 個項目（已耗時 \(elapsedText)），掃描完成後會自動開始傳輸。"
                } else {
                    statusDetail = "正在讀取雲端資料夾結構…（已耗時 \(elapsedText)）"
                }
            }
            return true
        }

        // 一般訊息 / 錯誤訊息
        if let msg = obj["msg"] as? String, !msg.isEmpty {
            let level = (obj["level"] as? String ?? "info").uppercased()
            let objectName = obj["object"] as? String
            if let name = objectName, !name.isEmpty {
                appendLog("[\(level)] \(name): \(msg)")
            } else {
                appendLog("[\(level)] \(msg)")
            }
            return true
        }

        return false
    }

    private func appendLog(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let stamped = "[\(formatter.string(from: Date()))] \(text)"
        logLines.append(stamped)
        if logLines.count > maxLogLines {
            logLines.removeFirst(logLines.count - maxLogLines)
        }
    }

    private var logsDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop/rclone_logs", isDirectory: true)
    }

    func refreshHistoryLogsSize() {
        let dir = logsDirectoryURL
        Task.detached(priority: .utility) { [weak self] in
            let fm = FileManager.default
            var totalBytes: Int64 = 0
            var count = 0
            if let urls = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                for url in urls {
                    guard url.pathExtension.lowercased() == "log",
                          let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                          values.isRegularFile == true else { continue }
                    totalBytes += Int64(values.fileSize ?? 0)
                    count += 1
                }
            }
            let text = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.historyLogsSizeText = text
                self.historyLogsFileCount = count
            }
        }
    }

    func clearHistoryLogs() {
        guard !isRunning else { return }
        let dir = logsDirectoryURL
        let fm = FileManager.default
        var removedCount = 0
        var removedBytes: Int64 = 0
        if let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in urls where url.pathExtension.lowercased() == "log" {
                let sz = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if (try? fm.removeItem(at: url)) != nil {
                    removedCount += 1
                    removedBytes += Int64(sz)
                }
            }
        }
        activeLogFileURL = nil
        let freed = ByteCountFormatter.string(fromByteCount: removedBytes, countStyle: .file)
        appendLog("🧹 已清除 \(removedCount) 個歷史日誌檔（釋放 \(freed)）。")
        refreshHistoryLogsSize()
    }

    private func makeLogFileURL(folderID: String, prefix: String) -> URL {
        let dir = logsDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        return dir.appendingPathComponent("gdrive_\(prefix)_\(folderID)_\(df.string(from: Date())).log")
    }

    private func sendNotification(title: String, body: String) {
        let escTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
        let escBody = body.replacingOccurrences(of: "\"", with: "\\\"")
        let script = "display notification \"\(escBody)\" with title \"\(escTitle)\""
        _ = Self.runQuickCommand(executable: "/usr/bin/osascript", arguments: ["-e", script])
    }

    // MARK: - 靜態工具

    nonisolated private static func sanitizeFolderName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let replaced = trimmed
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        if replaced == "." || replaced == ".." {
            return ""
        }
        return replaced
    }

    private func resolveFolderNameWithFallback(folderID: String, fetched: String?) -> String? {
        if let fetched = fetched, !fetched.isEmpty {
            return fetched
        }
        if let job = pendingJob, job.folderID == folderID, let cached = job.folderName, !cached.isEmpty {
            return cached
        }
        if let item = historyItems.first(where: { $0.folderID == folderID && ($0.folderName?.isEmpty == false) }),
           let cached = item.folderName {
            return cached
        }
        return nil
    }

    nonisolated private static func fetchGoogleDriveFolderName(rclone: String, remote: String, folderID: String) -> (name: String?, errorReason: String?) {
        let dump = runQuickCommand(executable: rclone, arguments: ["config", "dump"])
        guard dump.exitCode == 0,
              let dumpData = dump.output.data(using: .utf8),
              let allConfigs = try? JSONSerialization.jsonObject(with: dumpData) as? [String: Any],
              let remoteCfg = allConfigs[remote] as? [String: Any],
              let tokenStr = remoteCfg["token"] as? String,
              let tokenData = tokenStr.data(using: .utf8),
              let tokenObj = try? JSONSerialization.jsonObject(with: tokenData) as? [String: Any],
              let accessToken = tokenObj["access_token"] as? String,
              !accessToken.isEmpty else {
            return (nil, "無法讀取 OAuth Token")
        }

        let encodedID = folderID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? folderID
        guard let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(encodedID)?fields=id,name&supportsAllDrives=true") else {
            return (nil, "無效的資料夾 ID")
        }

        var lastReason: String? = nil
        for attempt in 1...3 {
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

            let sem = DispatchSemaphore(value: 0)
            var resultName: String? = nil
            var shouldRetry = false
            var attemptReason: String? = nil

            URLSession.shared.dataTask(with: req) { data, response, err in
                defer { sem.signal() }
                if let err = err {
                    attemptReason = err.localizedDescription
                    shouldRetry = true
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200,
                   let data = data,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let name = obj["name"] as? String {
                    let safe = sanitizeFolderName(name)
                    resultName = safe.isEmpty ? nil : safe
                    return
                }
                if status == 403 || status == 429 || status >= 500 {
                    shouldRetry = true
                    attemptReason = status == 403 || status == 429
                        ? "Google Drive API 限速（HTTP \(status)），建議於「進階傳輸參數」設定專屬 Client ID"
                        : "Google Drive API 暫時異常（HTTP \(status)）"
                } else {
                    attemptReason = "Google Drive API 回應 HTTP \(status)"
                }
            }.resume()

            _ = sem.wait(timeout: .now() + 12)
            if let name = resultName {
                return (name, nil)
            }
            lastReason = attemptReason
            if shouldRetry && attempt < 3 {
                Thread.sleep(forTimeInterval: TimeInterval(attempt))
            } else {
                break
            }
        }
        return (nil, lastReason)
    }

    nonisolated private static func findExecutable(named name: String) -> String? {
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        let which = runQuickCommand(executable: "/usr/bin/which", arguments: [name])
        let found = which.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return (which.exitCode == 0 && !found.isEmpty) ? found : nil
    }

    nonisolated private static func runQuickCommand(executable: String, arguments: [String]) -> (exitCode: Int32, output: String, errorOutput: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            proc.waitUntilExit()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            return (
                proc.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }

    private static func formatBytes(_ bytes: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = max(bytes, 0)
        var unitIdx = 0
        while value >= 1024 && unitIdx < units.count - 1 {
            value /= 1024
            unitIdx += 1
        }
        return unitIdx == 0 ? String(format: "%.0f %@", value, units[unitIdx]) : String(format: "%.2f %@", value, units[unitIdx])
    }

    private static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "—" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - 主介面

struct ContentView: View {
    @StateObject private var vm = AppViewModel()
    @State private var showAdvanced = false
    @State private var showClientIDHelp = false
    @State private var isLogExpanded = false
    @State private var measuredContentHeight: CGFloat = 0
    private let collapsedLogHeight: CGFloat = 36
    private let expandedLogHeight: CGFloat = 190

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerSection
            Divider()
            settingsSection
            actionRow
            statusAndProgressSection
            logSection
        }
        .padding(22)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        measuredContentHeight = geo.size.height
                        snapWindowBottomToContent(height: geo.size.height)
                    }
                    .onChange(of: geo.size.height) { newHeight in
                        measuredContentHeight = newHeight
                        snapWindowBottomToContent(height: newHeight)
                    }
            }
        )
        .font(.system(size: 15))
        .controlSize(.large)
        .frame(minWidth: 880)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $vm.showAddRemoteSheet) {
            AddRemoteSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showHistorySheet) {
            HistorySheet(vm: vm)
        }
        .alert("確定要刪除連線「\(vm.selectedRemote)」？", isPresented: $vm.showDeleteRemoteAlert) {
            Button("取消", role: .cancel) {}
            Button("刪除連線", role: .destructive) {
                vm.deleteSelectedRemote()
            }
        } message: {
            Text("此動作只會移除本機 rclone 設定檔中的該帳號授權，不會刪除或修改任何雲端檔案。")
        }
        .alert("偵測到上次尚未完成的下載任務", isPresented: $vm.showResumePendingAlert) {
            Button("繼續下載") {
                vm.resumePendingJob()
            }
            Button("稍後再說", role: .cancel) {}
            Button("清除紀錄", role: .destructive) {
                vm.clearPendingJob()
            }
        } message: {
            if let job = vm.pendingJob {
                Text("""
                Google 帳號：\(job.remote)
                資料夾 ID：\(job.folderID)
                本機路徑：\(job.localPath)
                上次紀錄：\(AppViewModel.formatHistoryDate(job.lastUpdatedAt))（已完成 \(job.lastFileCount) / \(job.lastTotalFiles) 檔，\(job.lastTransferredBytesText) / \(job.lastTotalBytesText)）

                要立即繼續下載未完成的檔案嗎？
                """)
            }
        }
        .alert("套用共用憑證至現有連線？", isPresented: $vm.showApplyOAuthToRemoteAlert) {
            Button("立即套用並重新授權") {
                vm.applySharedOAuthClientToSelectedRemote()
            }
            Button("稍後再說", role: .cancel) {}
        } message: {
            Text("""
            已儲存本機共用 Google API 憑證！
            偵測到目前的連線「\(vm.selectedRemote)」尚未套用這組 Client ID。

            是否要立即更新並開啟瀏覽器重新授權？（無需刪除重建，且記得先確認該 Gmail 已加入 Google Cloud 的 Test users。）
            """)
        }
        .alert("確定要清除所有歷史日誌嗎？", isPresented: $vm.showClearHistoryLogsAlert) {
            Button("取消", role: .cancel) {}
            Button("清除歷史日誌", role: .destructive) {
                vm.clearHistoryLogs()
            }
        } message: {
            Text("將永久刪除 ~/Desktop/rclone_logs/ 中的 \(vm.historyLogsFileCount) 個 .log 檔案（目前約佔 \(vm.historyLogsSizeText)）。此動作不會影響任何已下載檔案或歷史紀錄。")
        }
    }

    private var headerSection: some View {
        HStack(spacing: 14) {
            if let appIcon = NSApp.applicationIconImage {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 52, height: 52)
            } else {
                Image(systemName: "externaldrive.connected.to.line.below.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.blue)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text(AppInfo.name)
                        .font(.system(size: 26, weight: .bold))
                    Text(AppInfo.version)
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.14))
                        .foregroundStyle(.blue)
                        .clipShape(Capsule())
                    if let latest = vm.latestAvailableVersion {
                        Button {
                            NSWorkspace.shared.open(AppInfo.repoURL)
                        } label: {
                            HStack(spacing: 4) {
                                Text("GitHub 有更新")
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.18))
                            .foregroundStyle(.orange)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("最新版本：\(latest)（點擊前往 GitHub 頁面下載）")
                        .onHover { inside in
                            if inside {
                                NSCursor.pointingHand.push()
                            } else {
                                NSCursor.pop()
                            }
                        }
                    }
                }
                Text("Google Drive 資料夾批次下載工具（支援所有檔案格式、斷點續傳與自動漏檔驗證）")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if vm.rclonePath == nil {
                Button("安裝 rclone") {
                    vm.installRclone()
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.isRunning)
            } else {
                Text(vm.rcloneVersion)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Button {
                vm.refreshEnvironment()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("重新偵測 rclone 與 Google 連線")
            .disabled(vm.isRunning)
        }
    }

    private var settingsSection: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
            // 1. 帳號連線
            GridRow {
                Text("Google 帳號")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 118, alignment: .trailing)

                HStack(spacing: 10) {
                    if vm.remotes.isEmpty {
                        Text("尚未設定連線")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Picker("", selection: $vm.selectedRemote) {
                            ForEach(vm.remotes, id: \.self) { name in
                                Text(name).tag(name)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 300)
                        .disabled(vm.isRunning)
                        .onChange(of: vm.selectedRemote) { _ in
                            vm.validationState = .idle
                        }
                        Spacer()
                    }

                    Button(role: .destructive) {
                        vm.showDeleteRemoteAlert = true
                    } label: {
                        Label("刪除連線", systemImage: "trash")
                    }
                    .disabled(vm.rclonePath == nil || vm.selectedRemote.isEmpty || vm.isRunning)

                    Button {
                        vm.showAddRemoteSheet = true
                    } label: {
                        Label("新增連線", systemImage: "plus.circle")
                    }
                    .disabled(vm.rclonePath == nil || vm.isRunning)
                }
            }

            // 2. 資料夾 ID
            GridRow {
                Text("資料夾 ID")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 118, alignment: .trailing)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        TextField("貼上 Google Drive 資料夾 ID 或完整資料夾網址", text: $vm.folderInput)
                            .textFieldStyle(.roundedBorder)
                            .disabled(vm.isRunning)
                            .onChange(of: vm.folderInput) { _ in
                                if case .validating = vm.validationState { return }
                                vm.validationState = .idle
                            }

                        Button {
                            vm.showHistorySheet = true
                        } label: {
                            Label(vm.historyItems.isEmpty ? "歷史紀錄" : "歷史紀錄 (\(vm.historyItems.count))", systemImage: "clock.arrow.circlepath")
                        }
                        .disabled(vm.isRunning)
                    }
                    if let matched = vm.matchedHistoryForCurrentInput {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.fill")
                                .foregroundStyle(.orange)
                            Text("此資料夾上次成功下載：\(AppViewModel.formatHistoryDate(matched.lastSuccessAt))（\(matched.lastFileCount) 檔，\(matched.lastTotalBytesText)）")
                                .font(.system(size: 13))
                                .foregroundStyle(.orange)
                        }
                    }
                    validationBadge
                }
            }

            // 3. 本機儲存路徑
            GridRow {
                Text("本機儲存路徑")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 118, alignment: .trailing)

                HStack(spacing: 10) {
                    TextField("點擊右側「選擇資料夾…」挑選儲存位置", text: $vm.localPath)
                        .textFieldStyle(.roundedBorder)
                        .disabled(true)

                    Button("選擇資料夾…") {
                        vm.chooseLocalFolder()
                    }
                    .disabled(vm.isRunning)

                    Button {
                        vm.revealLocalFolder()
                    } label: {
                        Image(systemName: "folder")
                    }
                    .help("在 Finder 中打開此資料夾")
                    .disabled(vm.localPath.isEmpty)
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var validationBadge: some View {
        switch vm.validationState {
        case .idle:
            EmptyView()
        case .validating:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("正在驗證資料夾是否存在且有權限存取…")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        case let .valid(folderID, folderName, clearTeamDrive):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("驗證成功：\(folderName.map { "\($0)（\(folderID)）" } ?? folderID)\(clearTeamDrive ? " [跨共用硬碟]" : "")")
                    .font(.system(size: 13))
                    .foregroundStyle(.green)
            }
        case let .invalid(message):
            HStack(spacing: 6) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
                Text("驗證失敗：\(message)")
                    .font(.system(size: 13))
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
    }

    private var actionRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Toggle("完成後自動驗證漏檔", isOn: $vm.autoCheckAfterDownload)
                    .font(.system(size: 15))
                    .disabled(vm.isRunning)

                Spacer()

                if vm.isRunning {
                    Button(role: .destructive) {
                        vm.stopCurrentTask()
                    } label: {
                        Label("停止", systemImage: "stop.fill")
                    }
                }

                Button {
                    vm.validateAndStart(dryRun: true)
                } label: {
                    Label("驗證並測試", systemImage: "play.square")
                }
                .disabled(!vm.canStartTask)

                Button {
                    vm.validateAndStart(dryRun: false)
                } label: {
                    Label("開始下載", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!vm.canStartTask)
            }

            VStack(alignment: .leading, spacing: 0) {
                Button {
                    showAdvanced.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showAdvanced ? "chevron.down" : "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                        Text("進階傳輸參數（預設已針對 Google Drive API 防限速最佳化）")
                            .font(.system(size: 14))
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showAdvanced {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 22) {
                            Stepper("同時下載數：\(vm.transfers)", value: $vm.transfers, in: 1...16)
                            Stepper("檢查執行緒：\(vm.checkers)", value: $vm.checkers, in: 1...32)
                            Stepper("API 限速 (tps)：\(vm.tpsLimit)", value: $vm.tpsLimit, in: 1...20)
                        }
                        .font(.system(size: 14))
                        .disabled(vm.isRunning)

                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text("共用 Google API 憑證（選填，套用於所有新連線）")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.secondary)

                                Button {
                                    showClientIDHelp.toggle()
                                } label: {
                                    Image(systemName: "questionmark.circle")
                                        .font(.system(size: 15))
                                        .foregroundStyle(.blue)
                                }
                                .buttonStyle(.plain)
                                .help("查看用途說明")
                                .popover(isPresented: $showClientIDHelp, arrowEdge: .trailing) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("為什麼建議設定共用 Client ID？")
                                            .font(.system(size: 14, weight: .bold))
                                        Text("• 留空時會使用 rclone 共用金鑰（2027/4/1 起將大幅限速）。\n• 免費在 Google Cloud 建立一組 OAuth 用戶端 ID（免綁信用卡、不計費），設定一次即可讓所有新增連線共用。\n• 憑證僅存於本機（oauth_client.json / rclone.conf），不會上傳或分享。")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Button("查看申請教學（GitHub Readme）") {
                                            NSWorkspace.shared.open(AppInfo.repoURL)
                                        }
                                        .font(.system(size: 13))
                                        .controlSize(.small)
                                    }
                                    .padding(14)
                                    .frame(width: 350)
                                }

                                Spacer()

                                if vm.hasValidSharedOAuthClient {
                                    Text("已設定共用憑證")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.green)
                                }
                            }

                            HStack(spacing: 10) {
                                Text("Client ID")
                                    .font(.system(size: 13.5))
                                    .frame(width: 92, alignment: .trailing)
                                TextField("留空使用預設（選填）", text: $vm.sharedClientID)
                                    .textFieldStyle(.roundedBorder)
                                    .disabled(vm.isRunning)
                            }

                            HStack(spacing: 10) {
                                Text("Client Secret")
                                    .font(.system(size: 13.5))
                                    .frame(width: 92, alignment: .trailing)
                                SecureField("留空使用預設（選填）", text: $vm.sharedClientSecret)
                                    .textFieldStyle(.roundedBorder)
                                    .disabled(vm.isRunning)

                                Button("清除", role: .destructive) {
                                    vm.clearSharedOAuthClient()
                                }
                                .controlSize(.regular)
                                .disabled(vm.isRunning || (vm.sharedClientID.isEmpty && vm.sharedClientSecret.isEmpty))

                                Button("儲存") {
                                    vm.saveSharedOAuthClient()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.regular)
                                .disabled(vm.isRunning)
                            }
                        }
                    }
                    .padding(.top, 10)
                    .padding(.leading, 18)
                }
            }
        }
    }

    private var isTaskActive: Bool {
        vm.isRunning && vm.statusBannerIcon == "arrow.triangle.2.circlepath"
    }

    private var statusAndProgressSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                RotatingStatusIcon(
                    systemName: vm.statusBannerIcon,
                    color: vm.statusBannerColor,
                    isSpinning: isTaskActive
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(vm.statusHeadline)
                        .font(.system(size: 18, weight: .semibold))
                    Text(vm.statusDetail)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if vm.isRunning && !vm.hasKnownTotal {
                ProgressView()
                    .progressViewStyle(.linear)
            } else {
                ProgressView(value: vm.progressValue, total: 1.0)
                    .progressViewStyle(.linear)
            }

            HStack(spacing: 24) {
                statItem(label: "已傳輸", value: "\(vm.transferredBytesText) / \(vm.totalBytesText)")
                statItem(
                    label: vm.isScanning && vm.totalFilesCount == 0 && vm.listedCount > 0 ? "已掃描" : "檔案數",
                    value: vm.isScanning && vm.totalFilesCount == 0 && vm.listedCount > 0
                        ? "\(vm.listedCount) 個項目"
                        : "\(vm.transferredFilesCount) / \(vm.totalFilesCount)"
                )
                statItem(label: "速度", value: vm.speedText)
                statItem(label: "預估剩餘", value: vm.etaText)
                if vm.errorCount > 0 {
                    statItem(label: "錯誤", value: "\(vm.errorCount)", valueColor: .red)
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func statItem(label: String, value: String, valueColor: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .medium).monospacedDigit())
                .foregroundStyle(valueColor)
        }
    }

    private func snapWindowBottomToContent(height: CGFloat) {
        guard height > 100 else { return }
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else {
                return
            }
            var frame = window.frame
            let targetFrame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: frame.width, height: height))
            guard abs(targetFrame.height - frame.height) > 1 else { return }
            let topEdge = frame.maxY
            frame.size.height = targetFrame.height
            frame.origin.y = topEdge - targetFrame.height
            window.setFrame(frame, display: true, animate: false)
        }
    }

    private func toggleLogExpanded() {
        isLogExpanded.toggle()
    }

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    toggleLogExpanded()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isLogExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                        Text("執行紀錄")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isLogExpanded ? "收合執行紀錄（只顯示最新一行）" : "展開完整執行紀錄")

                Spacer()
                if vm.activeLogFileURL != nil {
                    Button("打開完整 Log 檔") {
                        vm.openActiveLogFile()
                    }
                    .font(.system(size: 13))
                    .controlSize(.regular)
                }
                Text("日誌 \(vm.historyLogsSizeText)")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .help("~/Desktop/rclone_logs/ 目前共 \(vm.historyLogsFileCount) 個日誌檔，佔用 \(vm.historyLogsSizeText)")
                Button("清除歷史日誌") {
                    vm.showClearHistoryLogsAlert = true
                }
                .font(.system(size: 13))
                .controlSize(.regular)
                .disabled(vm.isRunning || vm.historyLogsFileCount == 0)
                Button("清空畫面") {
                    vm.clearLogs()
                }
                .font(.system(size: 13))
                .controlSize(.regular)
            }

            if isLogExpanded {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(vm.logLines.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(.system(size: 13.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(idx)
                            }
                        }
                        .padding(10)
                    }
                    .frame(height: expandedLogHeight)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        TapGesture(count: 2).onEnded {
                            toggleLogExpanded()
                        }
                    )
                    .help("雙擊可收合執行紀錄")
                    .onChange(of: vm.logLines.count) { count in
                        if count > 0 {
                            proxy.scrollTo(count - 1, anchor: .bottom)
                        }
                    }
                }
            } else {
                Text(vm.logLines.last ?? "尚未有執行紀錄")
                    .font(.system(size: 13.5, design: .monospaced))
                    .foregroundStyle(vm.logLines.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: collapsedLogHeight, maxHeight: collapsedLogHeight, alignment: .leading)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        TapGesture(count: 2).onEnded {
                            toggleLogExpanded()
                        }
                    )
                    .help("雙擊可展開完整執行紀錄")
            }
        }
    }
}

struct RotatingStatusIcon: View {
    let systemName: String
    let color: Color
    let isSpinning: Bool
    @State private var angle: Double = 0

    var body: some View {
        if isSpinning && systemName == "arrow.triangle.2.circlepath" {
            Image(systemName: systemName)
                .font(.system(size: 24))
                .foregroundStyle(color)
                .rotationEffect(.degrees(angle))
                .onAppear {
                    angle = 0
                    withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                        angle = 360
                    }
                }
                .onDisappear {
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        angle = 0
                    }
                }
        } else {
            Image(systemName: systemName)
                .font(.system(size: 24))
                .foregroundStyle(color)
        }
    }
}

struct AddRemoteSheet: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新增 Google Drive 連線")
                .font(.system(size: 19, weight: .bold))

            Text("按下「開始授權」後會自動開啟瀏覽器，只需登入要使用的 Google 帳號並按「允許」即可。多個帳號可取不同名稱並隨時切換，不會覆蓋既有帳號。")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)

            HStack {
                Text("連線名稱")
                    .font(.system(size: 15))
                    .frame(width: 86, alignment: .trailing)
                TextField("例如: gdrive 或 gdrive_work", text: $vm.newRemoteName)
                    .textFieldStyle(.roundedBorder)
            }

            HStack(alignment: .top) {
                Text("存取權限")
                    .font(.system(size: 15))
                    .frame(width: 86, alignment: .trailing)
                Picker("", selection: $vm.newRemoteReadOnly) {
                    Text("唯讀（推薦，只能下載、最防誤刪）").tag(true)
                    Text("完整存取（可下載／上傳／修改）").tag(false)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }

            HStack(spacing: 6) {
                Image(systemName: vm.hasValidSharedOAuthClient ? "checkmark.shield.fill" : "info.circle")
                    .foregroundStyle(vm.hasValidSharedOAuthClient ? .green : .secondary)
                Text(vm.hasValidSharedOAuthClient
                     ? "將自動套用你在「進階傳輸參數」儲存的共用 Client ID。"
                     : "目前使用預設 rclone 共用金鑰（如需自訂，請於主畫面「進階傳輸參數」設定一次即可共用）。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("取消") {
                    vm.showAddRemoteSheet = false
                }
                Button("開始授權") {
                    vm.createRemote()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .font(.system(size: 15))
        .controlSize(.large)
        .padding(24)
        .frame(width: 540)
    }
}

struct HistorySheet: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("資料夾下載歷史紀錄")
                    .font(.system(size: 19, weight: .bold))
                Spacer()
                if !vm.historyItems.isEmpty {
                    Button("清空紀錄", role: .destructive) {
                        vm.clearAllHistory()
                    }
                }
            }

            Text("以下紀錄只儲存在本機（不含帳號密碼或授權金鑰），可快速判斷該資料夾是否曾經複製成功並一鍵帶入設定。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            if vm.historyItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text("目前還沒有成功下載的紀錄")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(vm.historyItems) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(item.folderName.map { "\($0)  (\(item.folderID))" } ?? item.folderID)
                                        .font(.system(size: 14, weight: .semibold))
                                        .textSelection(.enabled)
                                    Spacer()
                                    Text(AppViewModel.formatHistoryDate(item.lastSuccessAt))
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.green)
                                }
                                Text("連線：\(item.remote)  •  檔案數：\(item.lastFileCount)  •  容量：\(item.lastTotalBytesText)")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                Text("本機路徑：\(item.localPath)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                HStack {
                                    Spacer()
                                    Button("刪除", role: .destructive) {
                                        vm.deleteHistoryItem(item)
                                    }
                                    .controlSize(.small)
                                    Button("帶入設定") {
                                        vm.applyHistoryItem(item)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                            .padding(12)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                            )
                        }
                    }
                }
                .frame(maxHeight: 320)
            }

            HStack {
                Spacer()
                Button("關閉") {
                    vm.showHistorySheet = false
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .font(.system(size: 14))
        .controlSize(.large)
        .padding(22)
        .frame(width: 620)
    }
}

// MARK: - App 進入點

@main
struct GDriveBatchDownloaderApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowResizability(.contentMinSize)
    }
}
