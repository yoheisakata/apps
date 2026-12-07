import Foundation

// 予算・定期支払い(サブスク)・通知・月次レポート。すべてローカル計算(外部送信なし)。
// 集計の元データは History と Dashboard。ここに置くのは「判断を助ける」ための派生機能だけ。

// MARK: - 予算の保存先

// カテゴリ別の月次予算。~/Library/Application Support/MyNetWorth/budgets.json
// キーは Dashboard.categoryList のアイコン(= カテゴリ識別子)、値は月額の上限(USD)。
enum BudgetFile {
    static var url: URL { HistoryFile.directory.appendingPathComponent("budgets.json") }

    static func load() -> [String: Double] {
        guard let data = try? Data(contentsOf: url),
              let v = try? JSONDecoder().decode([String: Double].self, from: data)
        else { return [:] }
        return v
    }

    static func save(_ budgets: [String: Double]) throws {
        try FileManager.default.createDirectory(at: HistoryFile.directory,
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(budgets).write(to: url, options: .atomic)
    }
}

// 通知の重複防止用。前回の実行で通知済みの ID を保持する。
// 現在も有効なものだけ残すので、解消後に再発したら改めて通知される。
enum NotifiedFile {
    static var url: URL { HistoryFile.directory.appendingPathComponent("notified.json") }

    static func load() -> Set<String> {
        guard let data = try? Data(contentsOf: url),
              let v = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(v)
    }

    static func save(_ ids: Set<String>) {
        try? FileManager.default.createDirectory(at: HistoryFile.directory,
                                                 withIntermediateDirectories: true)
        try? JSONEncoder().encode(ids.sorted()).write(to: url, options: .atomic)
    }
}

enum Smart {
    static let fmt = History.dayFormatter

    static func payeeName(_ t: Txn) -> String { t.payee.isEmpty ? t.detail : t.payee }

    // 「支出」として数える取引(振込・カード支払いなどは除外)。Dashboard と同じ基準。
    static func spends(_ h: History) -> [Txn] {
        h.transactions.values.filter { $0.amount < 0 && !Dashboard.isTransfer($0) }
    }

    static func monthKey(_ date: Date) -> String { String(fmt.string(from: date).prefix(7)) }

    static func previousMonthKey(_ today: Date) -> String {
        let prev = Calendar.current.date(byAdding: .month, value: -1, to: today) ?? today
        return monthKey(prev)
    }

    // MARK: 予算

    struct BudgetStatus: Identifiable {
        var id: String { icon }
        var icon: String
        var label: String
        var spent: Double
        var limit: Double   // 0 は未設定
        var ratio: Double { limit > 0 ? spent / limit : 0 }
    }

    // 指定月(yyyy-MM)のカテゴリ別支出と予算。未設定カテゴリも含めて返す。
    static func budgetStatus(_ h: History, budgets: [String: Double], month: String) -> [BudgetStatus] {
        var spent: [String: Double] = [:]
        for t in spends(h) where t.posted.hasPrefix(month) {
            spent[Dashboard.categoryIcon(t), default: 0] += -t.amount
        }
        return Dashboard.categoryList.map { c in
            BudgetStatus(icon: c.icon, label: c.label,
                         spent: spent[c.icon] ?? 0, limit: budgets[c.icon] ?? 0)
        }
    }

    // MARK: 定期支払い(サブスク)

    struct Subscription: Identifiable {
        var id: String { name }
        var name: String
        var monthly: Double     // 直近の請求額
        var lastDate: String    // 直近の請求日
        var nextDate: String    // 次回の目安(直近請求日の1か月後)
        var months: Int         // 検出に使った月数
        var changed: Double?    // 直前の月からの差額(金額が変わった場合のみ)
    }

    // 直近12か月で「毎月1回・ほぼ同額」の請求が3か月以上続いた店を定期支払いとみなす。
    static func subscriptions(_ h: History, today: Date = Date()) -> [Subscription] {
        let cal = Calendar.current
        let cut = fmt.string(from: cal.date(byAdding: .month, value: -12, to: today) ?? today)
        var byPayee: [String: [Txn]] = [:]
        for t in spends(h) where t.posted >= cut {
            byPayee[payeeName(t), default: []].append(t)
        }

        var out: [Subscription] = []
        for (name, txns) in byPayee {
            // 同じ月に複数回の請求があるものは定期ではない(買い物など)。
            let byMonth = Dictionary(grouping: txns) { String($0.posted.prefix(7)) }
            guard byMonth.count >= 3, byMonth.values.allSatisfy({ $0.count == 1 }) else { continue }
            let months = byMonth.keys.sorted()

            // 直近の請求が45日より前なら、もう止まった支払いとして除外する。
            let recentCut = fmt.string(from: cal.date(byAdding: .day, value: -45, to: today) ?? today)
            guard byMonth[months.last!]![0].posted >= recentCut else { continue }

            // 月の抜けが多いものは除外(隣接しない月が2つ以上ある)。
            let gaps = zip(months, months.dropFirst()).filter { a, b in
                monthDistance(a, b) > 1
            }.count
            guard gaps <= 1 else { continue }

            let amounts = months.map { -byMonth[$0]![0].amount }
            let last = amounts.last!
            let prev = amounts.dropLast()
            // 金額は ±15% 以内、または直近1回だけ変わった(値上げ)場合に限る。
            let stable = (amounts.max()! <= amounts.min()! * 1.15)
            let onlyLastChanged = Set(prev.map { ($0 * 100).rounded() }).count == 1
            guard stable || onlyLastChanged else { continue }

            let lastTxn = byMonth[months.last!]![0]
            let changed: Double? = (onlyLastChanged && abs(last - prev.last!) >= 0.5)
                ? last - prev.last! : nil
            out.append(Subscription(
                name: Dashboard.cleanName(name),
                monthly: last,
                lastDate: lastTxn.posted,
                nextDate: nextMonthDay(lastTxn.posted),
                months: months.count,
                changed: changed))
        }
        return out.sorted { $0.monthly > $1.monthly }
    }

    // "yyyy-MM" 同士の月差
    private static func monthDistance(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: "-").compactMap { Int($0) }
        let pb = b.split(separator: "-").compactMap { Int($0) }
        guard pa.count == 2, pb.count == 2 else { return 99 }
        return (pb[0] - pa[0]) * 12 + (pb[1] - pa[1])
    }

    private static func nextMonthDay(_ day: String) -> String {
        guard let d = fmt.date(from: day),
              let next = Calendar.current.date(byAdding: .month, value: 1, to: d)
        else { return "" }
        return fmt.string(from: next)
    }

    // MARK: 同期が止まっている口座

    // 2日以上残高が更新されていない口座(SimpleFIN 接続切れや同期失敗の見分け用)。
    static func staleAccounts(_ h: History, today: Date = Date()) -> [AccountInfo] {
        let cut = fmt.string(from: Calendar.current.date(byAdding: .day, value: -2, to: today) ?? today)
        return h.accounts.filter { a in
            guard let last = h.balances[a.id]?.keys.max() else { return true }
            return last < cut
        }
    }

    // MARK: 通知(--fetch の後に launchd から呼ぶ)

    // 新しく発生した通知対象だけを macOS 通知センターに出す。
    // 対象: 支出アラート / 予算超過 / 同期の止まった口座。
    static func afterFetch(_ h: History, today: Date = Date()) {
        let d = Dashboard(h)
        let budgets = BudgetFile.load()
        let month = monthKey(today)

        var candidates: [(id: String, title: String, body: String)] = d.alerts.map {
            (id: $0.id, title: "\($0.icon) \($0.title)", body: $0.detail)
        }
        for s in budgetStatus(h, budgets: budgets, month: month)
        where s.limit > 0 && s.spent > s.limit {
            candidates.append((
                id: "budget-\(s.icon)-\(month)",
                title: "🚨 予算超過: \(s.label) \(usd(s.spent)) / \(usd(s.limit))",
                body: "今月の予算を超えています"))
        }
        for a in staleAccounts(h, today: today) {
            candidates.append((
                id: "stale-\(a.id)",
                title: "⏰ 口座が未同期: \(Dashboard.shortName(a))",
                body: "2日以上残高が更新されていません。SimpleFIN の接続を確認してください"))
        }

        let notified = NotifiedFile.load()
        let fresh = candidates.filter { !notified.contains($0.id) }
        for c in fresh.prefix(3) {
            notify(title: c.title, body: c.body)
        }
        if fresh.count > 3 {
            notify(title: "MyNetWorth: 新しい通知が \(fresh.count) 件あります",
                   body: "アプリを開いて確認してください")
        }
        NotifiedFile.save(Set(candidates.map(\.id)))

        writeMonthlyReportIfNeeded(h, d: d, budgets: budgets, today: today)
    }

    // osascript 経由。launchd から実行しても通知センターに出せる(UNUserNotificationCenter の
    // 権限ダイアログを避けるため)。
    static func notify(title: String, body: String) {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
        }
        let script = "display notification \"\(esc(body))\" with title \"\(esc(title))\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        try? p.run()
        p.waitUntilExit()
    }

    // MARK: 月次レポート

    // 先月分のレポートを、まだ無ければ reports/yyyy-MM.md に書き出す(既存は上書きしない)。
    static func writeMonthlyReportIfNeeded(_ h: History, d: Dashboard,
                                           budgets: [String: Double], today: Date) {
        let month = previousMonthKey(today)
        let dir = HistoryFile.directory.appendingPathComponent("reports", isDirectory: true)
        let file = dir.appendingPathComponent("\(month).md")
        guard !FileManager.default.fileExists(atPath: file.path),
              d.monthly.rows.contains(where: { $0.month == month })
        else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let md = reportMarkdown(month: month, h: h, d: d, budgets: budgets)
        try? md.write(to: file, atomically: true, encoding: .utf8)
    }

    static func reportMarkdown(month: String, h: History, d: Dashboard,
                               budgets: [String: Double]) -> String {
        var lines: [String] = []
        lines.append("# 月次レポート \(month)")
        lines.append("")
        lines.append("_MyNetWorth が自動生成(\(fmt.string(from: Date())) 時点)_")
        lines.append("")

        if let row = d.monthly.rows.first(where: { $0.month == month }) {
            lines.append("## 収支")
            lines.append("")
            lines.append("- 収入: \(usd(row.income))")
            lines.append("- 支出: \(usd(row.spend))")
            lines.append("- 差引: \(usdSigned(row.net))")
            lines.append("")
        }

        let budgetRows = budgetStatus(h, budgets: budgets, month: month).filter { $0.limit > 0 }
        if !budgetRows.isEmpty {
            lines.append("## 予算")
            lines.append("")
            lines.append("| カテゴリ | 支出 | 予算 | 達成率 |")
            lines.append("|---|---:|---:|---:|")
            for b in budgetRows {
                lines.append("| \(b.icon) \(b.label) | \(usd(b.spent)) | \(usd(b.limit)) | \(Int((b.ratio * 100).rounded()))% |")
            }
            lines.append("")
        }

        if let spend = d.monthly.spend[month], !spend.isEmpty {
            lines.append("## 支出先 上位10")
            lines.append("")
            for s in spend.prefix(10) {
                lines.append("- \(s.name): \(usd(s.total))(\(s.count)件)")
            }
            lines.append("")
        }

        let subs = subscriptions(h)
        if !subs.isEmpty {
            lines.append("## 定期支払い(直近12か月)")
            lines.append("")
            let yearly = subs.reduce(0) { $0 + $1.monthly * 12 }
            lines.append("年額換算 合計: \(usd(yearly))")
            lines.append("")
            for s in subs {
                let change = s.changed.map { "・前回から \(usdSigned($0))" } ?? ""
                lines.append("- \(s.name): \(usd(s.monthly))/月 (次回目安 \(s.nextDate))\(change)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}
