import SwiftUI

// 増減の内訳(メインタブ): 直近30日の残高の変化を口座カテゴリ別に分けて表示する。
// 数値は口座一覧の「今月」列と同じ(残高の差)。負債は残高がマイナスなので、
// 見出しを赤にする(口座一覧と同じ表示)。残高の差がプラスなら借金が減ったことを表す。
struct AttributionCard: View {
    var d: Dashboard

    var body: some View {
        let groups = d.accountGroups.filter { !$0.rows.isEmpty }
        let total = groups.reduce(0) { $0 + $1.month }
        Card(title: "増減の内訳(直近30日)") {
            ForEach(groups) { g in
                HStack {
                    Text(g.title)
                        .font(.callout)
                        .foregroundStyle(g.category.isLiability ? Color.red : Color.primary)
                    Spacer()
                    Text(usdSigned(g.month))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(deltaColor(g.month))
                }
            }
            Divider()
            HStack {
                Text("合計").font(.callout.weight(.bold))
                Spacer()
                Text(usdSigned(total))
                    .font(.callout.monospacedDigit().weight(.bold))
                    .foregroundStyle(deltaColor(total))
            }
            Text("※ 負債は残高がマイナス。プラスは借金が減ったこと、マイナスは借金が増えたことを表します。投資口座は入出金と評価変動が混ざった値です。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// 今月の予算と進捗(月タブ)。予算は未設定カテゴリも含めて支出だけ表示する。
struct BudgetCard: View {
    @EnvironmentObject var store: FinanceStore
    @State private var editing = false

    var body: some View {
        let month = Smart.monthKey(Date())
        let rows = Smart.budgetStatus(store.history, budgets: store.budgets, month: month)
        let hasAny = rows.contains { $0.limit > 0 }
        Card(title: "今月の予算(\(month))") {
            if rows.allSatisfy({ $0.spent == 0 && $0.limit == 0 }) {
                Text("今月の支出はまだありません").foregroundStyle(.secondary)
            }
            ForEach(rows.filter { $0.limit > 0 || $0.spent > 0 }) { r in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(r.icon) \(r.label)").font(.callout)
                        Spacer()
                        if r.limit > 0 {
                            Text("\(usd(r.spent)) / \(usd(r.limit))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(r.spent > r.limit ? .red : .secondary)
                        } else {
                            Text(usd(r.spent))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    if r.limit > 0 {
                        ProgressView(value: min(r.ratio, 1))
                            .tint(r.ratio > 1 ? .red : (r.ratio > 0.8 ? .orange : .green))
                    }
                }
                .padding(.vertical, 2)
            }
            Button(hasAny ? "予算を編集" : "予算を設定") { editing = true }
                .buttonStyle(.bordered)
            Text("※ 支出は振込・カード支払いを除いた集計。超過は通知センターにも出ます(--fetch 時)。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .sheet(isPresented: $editing) {
            BudgetEditor()
                .environmentObject(store)
        }
    }
}

// 予算の編集シート。空欄・0 は未設定として保存する。
struct BudgetEditor: View {
    @EnvironmentObject var store: FinanceStore
    @Environment(\.dismiss) private var dismiss
    @State private var texts: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("カテゴリ別の月額予算(USD)").font(.headline)
            Text("空欄にするとそのカテゴリは予算なしになります。")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Dashboard.categoryList, id: \.icon) { c in
                        HStack {
                            Text("\(c.icon) \(c.label)")
                            Spacer()
                            TextField("未設定", text: binding(for: c.icon))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 120)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                Button("保存") {
                    var out: [String: Double] = [:]
                    for (icon, text) in texts {
                        if let v = Double(text.replacingOccurrences(of: ",", with: "")), v > 0 {
                            out[icon] = v
                        }
                    }
                    store.saveBudgets(out)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380, height: 520)
        .onAppear {
            texts = store.budgets.mapValues { v in
                v.rounded() == v ? String(Int(v)) : String(v)
            }
        }
    }

    private func binding(for icon: String) -> Binding<String> {
        Binding(get: { texts[icon] ?? "" },
                set: { texts[icon] = $0 })
    }
}

// 定期支払い(サブスク)の一覧(月タブ)。金額が変わったものは赤で示す。
struct SubscriptionsCard: View {
    var subs: [Smart.Subscription]

    var body: some View {
        Card(title: "定期支払い(直近12か月)") {
            if subs.isEmpty {
                Text("毎月同額の支払いはまだ見つかりませんでした")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                let yearly = subs.reduce(0) { $0 + $1.monthly * 12 }
                HStack {
                    Text("年額換算 合計").font(.callout)
                    Spacer()
                    Text(usd(yearly)).font(.callout.monospacedDigit().weight(.bold))
                }
                Divider()
                ForEach(subs) { s in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.name).font(.callout).lineLimit(1)
                            Text("次回目安 \(s.nextDate)・\(s.months)か月分")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(usd(s.monthly))/月")
                                .font(.callout.monospacedDigit())
                            if let c = s.changed {
                                Text("前回から \(usdSigned(c))")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(c > 0 ? .red : .green)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}
