import Foundation
import AppKit

@MainActor
final class SyncViewModel: ObservableObject {
    @Published var sourcePath: String
    @Published var targetPath: String
    @Published var lastDiff: SyncDiff?
    /// 直近の差分確認で見つかった追加/更新/削除ファイル(親ディレクトリを`folder`にする)。
    @Published var fileChanges: [OneDriveSyncViewModel.FileChange] = []
    @Published var showConfirm = false
    @Published var errorMessage: String?

    init() {
        sourcePath = UserDefaults.standard.string(forKey: "sync.source") ?? "/Volumes/backup1"
        targetPath = UserDefaults.standard.string(forKey: "sync.target") ?? "/Volumes/backup2"
    }

    var sourceExists: Bool { FileManager.default.fileExists(atPath: sourcePath) }
    var targetExists: Bool { FileManager.default.fileExists(atPath: targetPath) }

    func pickSource() {
        guard let url = choose() else { return }
        sourcePath = url.path
        UserDefaults.standard.set(sourcePath, forKey: "sync.source")
        lastDiff = nil
        fileChanges = []
    }

    func pickTarget() {
        guard let url = choose() else { return }
        targetPath = url.path
        UserDefaults.standard.set(targetPath, forKey: "sync.target")
        lastDiff = nil
        fileChanges = []
    }

    private func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    func checkDiff() {
        UserDefaults.standard.set(sourcePath, forKey: "sync.source")
        UserDefaults.standard.set(targetPath, forKey: "sync.target")
        lastDiff = nil
        fileChanges = []
        errorMessage = nil
        let source = URL(fileURLWithPath: sourcePath)
        let target = URL(fileURLWithPath: targetPath)

        JobRunner.shared.run(kind: .sync, title: "同期差分確認") { [weak self] handle in
            let diff = try await RsyncSync.checkDiff(
                source: source, target: target,
                progress: { handle.appendLog($0) },
                onCancel: { handle.onCancel($0) },
                checkCancel: { try Task.checkCancellation() }
            )
            let changes = Self.fileChanges(from: diff, source: source, target: target)
            for change in changes {
                switch change.kind {
                case .added: handle.appendLog("  + \(change.path)")
                case .modified: handle.appendLog("  ~ \(change.path)" + (change.reason.map { "  (\($0))" } ?? ""))
                case .deleted: handle.appendLog("  - \(change.path)")
                }
            }
            handle.appendLog("\n差分: 追加=\(diff.addCount) 更新=\(diff.modCount) 削除=\(diff.delCount)")
            await MainActor.run {
                self?.lastDiff = diff
                self?.fileChanges = changes
            }
        }
    }

    /// rsyncのitemize行を一覧表示用に変換する。グループ分けのキーは親ディレクトリ(相対)、
    /// `path`は絶対パス — 追加/更新はソース側、削除はターゲット側(ターゲットにしか無いため)。
    nonisolated private static func fileChanges(from diff: SyncDiff, source: URL, target: URL) -> [OneDriveSyncViewModel.FileChange] {
        func make(_ lines: [String], _ kind: OneDriveSyncViewModel.FileChange.Kind) -> [OneDriveSyncViewModel.FileChange] {
            let base = kind == .deleted ? target : source
            return lines.compactMap { (line: String) -> OneDriveSyncViewModel.FileChange? in
                guard let path = RsyncSync.extractPath(from: line) else { return nil }
                let reason = kind == .modified ? RsyncSync.changeReason(from: line) : ""
                return OneDriveSyncViewModel.FileChange(
                    folder: (path as NSString).deletingLastPathComponent,
                    kind: kind,
                    path: base.appendingPathComponent(path).path,
                    reason: reason.isEmpty ? nil : reason
                )
            }
        }
        return make(diff.addedLines, .added) + make(diff.modifiedLines, .modified) + make(diff.deletedLines, .deleted)
    }

    /// 差分確認済みであることが前提。確認ダイアログを開く。
    func requestSync() {
        guard lastDiff != nil else { return }
        showConfirm = true
    }

    func confirmSync() {
        showConfirm = false
        let source = URL(fileURLWithPath: sourcePath)
        let target = URL(fileURLWithPath: targetPath)
        let diff = lastDiff ?? SyncDiff()

        JobRunner.shared.run(kind: .sync, title: "同期実行") { handle in
            // 差分確認で出た転送予定ファイルのサイズから全体量を見積もる(MainActorの外で stat する)。
            let tracker = await Task.detached {
                SyncProgressTracker(items: [(folder: "", source: source, diff: diff)])
            }.value
            _ = try await RsyncSync.sync(
                source: source, target: target,
                progress: { line in
                    handle.appendLog(line)
                    tracker.feed(line)?.report(to: handle)
                },
                onCancel: { handle.onCancel($0) }
            )
            tracker.endFolder().report(to: handle)
        }
    }

    func saveReport() {
        guard let diff = lastDiff else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "sync_backups_report_\(Date().formatted("yyyyMMdd_HHmmss")).txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = RsyncSync.buildReportText(
            source: URL(fileURLWithPath: sourcePath),
            target: URL(fileURLWithPath: targetPath),
            diff: diff
        )
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}
