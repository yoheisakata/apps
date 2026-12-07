# MyNetWorth — 資産トラッカー(macOS ネイティブ)

Bank of America・Fidelity など全口座の残高を SimpleFIN 経由で取得し、
純資産の推移・支出・保有銘柄・固定収支・レシート(Schedule C)まで
1つにまとめた macOS アプリ。**macOS 26 以降が必要**(レシートタブの
FoundationModels がオンデバイス LLM を使うため)。

## タブ構成

| タブ | 内容 |
|------|------|
| メイン | 総資産と推移グラフ(カーソルをかざすとその日の日付と金額を表示)、口座ごとの残高・増減(合計行は総資産と一致、モーゲージのトグルにも連動)、支出アラート、カテゴリ別の月次推移 |
| 週 | 週単位の収支・内訳・日毎の支出明細 |
| 月 | 月単位の収支・内訳・日毎の支出明細 |
| 投資 | 株・投資の推移と保有銘柄一覧(口座ごとにグループ化・小計付き)。Yahoo Finance の現在株価で時価・損益を 株数×現在値 に補正 |
| 固定収支 | `mynetworth/2026_Sakata_支出表.md` を軽量 Markdown パーサーで表示。md を編集して「再読込」すれば反映 |
| レシート | Schedule C(個人事業主)向けレシート管理。下記参照 |

### レシートタブ (Schedule C 経費整理)

- レシートの写真/PDF をドロップ(またはファイル・フォルダ選択)で取り込み
- **Vision OCR + FoundationModels(オンデバイス LLM)** で店名・日付・金額・
  カテゴリー・購入商品を自動抽出。外部 API には一切送らない
- カテゴリーは Form 1040 **Schedule C Part II の行(Line 8〜27a)に対応**。
  集計画面では行単位のロールアップ + 控除見込額(飲食費は50%)を表示
- 年別の CSV エクスポート(Excel 対応の BOM 付き UTF-8)
- 重複取り込みはハッシュで自動スキップ。削除時の元画像はゴミ箱へ
- データは `~/Library/Application Support/Receipts/` に保存
  (元は単体アプリ receipts-mac のデータをそのまま引き継ぐ)

## データの置き場所

- SimpleFIN のアクセスURL(読み取り専用) → **Keychain**
- 残高・取引の履歴 → `~/Library/Application Support/MyNetWorth/history.json`
- レシート → `~/Library/Application Support/Receipts/`

リポジトリには秘密情報も金融データも入らない。

## ビルドと初回セットアップ

```bash
cd mynetworth
./build_app.sh                       # release ビルド + ad-hoc 署名
./install.sh                        # ビルド → /Applications/MyApplications へインストール
open /Applications/MyApplications/MyNetWorth.app
```

バージョンは `Sources/MyNetWorth/Main.swift` の `appVersion` が唯一の定義で、
`build_app.sh` が Info.plist に反映する。リリース時はここだけ上げる。

1. https://bridge.simplefin.org でアカウント作成(年 $15)、Bank of America / Fidelity を接続
2. 「New App Connection」でセットアップトークンを発行
3. アプリの設定画面(⚙)に貼り付けて「接続」

SimpleFIN 契約前でも「デモデータで試す」で UI を確認できる。

## 毎朝の自動記録(任意)

アプリを開いた時に毎回最新を取得するが、開かない日も記録したい場合:

```bash
cp com.yoheisakata.mynetworth-fetch.plist ~/Library/LaunchAgents/
launchctl load ~/Library/LaunchAgents/com.yoheisakata.mynetworth-fetch.plist
```

毎朝 7:00 に `MyNetWorth --fetch` を実行する(ログ: `/tmp/mynetworth-fetch.log`)。

## 注意

- 残高スナップショットは1日1回。推移グラフは記録を始めた日から貯まっていく
- 「支出」はカード引き落とし・送金・給与・配当再投資などを正規表現で除外する
  簡易方式(`Dashboard.transferPattern`)。誤分類があればパターンを調整する
- 現在株価は Yahoo Finance の公開 chart API(API キー不要)。取得できない銘柄は
  SimpleFIN の同期値のまま表示する
- レシートの自動抽出は Apple Intelligence が有効な環境でのみ動く。
  FoundationModels へのプロンプトは**英語必須**(言語設定と一致しないと拒否される)
- ビルドのたびにアドホック署名が変わるため、再ビルド後の初回起動時に
  Keychain へのアクセス許可を求められることがある

## v0.6.0 の追加機能

- **増減の内訳**(メインタブ): 直近30日の増減を口座カテゴリ別に表示。
- **予算**(月タブ): カテゴリ別の月額予算と今月の進捗。「予算を編集」で設定(`budgets.json` に保存)。
- **定期支払い**(月タブ): 直近12か月で毎月ほぼ同額の請求を検出し、年額換算・次回目安・値上がりを表示。
- **通知**: 毎朝の `--fetch` で新しい支出アラート・予算超過・同期が止まった口座を macOS 通知センターに出す(同じ通知は繰り返さない)。
- **月次レポート**: 毎月の初回取得時に先月分を `~/Library/Application Support/MyNetWorth/reports/yyyy-MM.md` に書き出す(既存ファイルは上書きしない)。
