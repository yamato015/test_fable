# エキココ iPhoneアプリ（試作）

最初の版の範囲（2026-12-07の決定）:
1. 乗っている路線と降りる駅を選ぶ
2. ロック画面（ライブアクティビティ）に、路線上の現在位置と到着までの目安を出す
3. 降りる駅の1つ手前で通知する

位置情報は端末の中だけで使い、外部には一切送らない（通信をしないアプリ）。

## Macで動かす手順（初回だけ）

ターミナル（アプリケーション → ユーティリティ → ターミナル）で順に実行する。

1. Homebrew を入れる（入っていなければ。https://brew.sh の1行を貼り付けて実行）
2. XcodeGen を入れる
   ```
   brew install xcodegen
   ```
3. コードを取ってきて、Xcodeのプロジェクトを作る
   ```
   git clone -b claude/ios-app https://github.com/yamato015/test_fable.git
   cd test_fable/ios
   xcodegen
   open EkiKoko.xcodeproj
   ```

## 自分のiPhoneに入れる（無料のApple IDでできる）

1. Xcode → 設定 → Accounts → 「＋」で自分のApple IDを追加
2. 左の一覧で一番上の「EkiKoko」→ TARGETS の **EkiKoko** →「Signing & Capabilities」→ Team で自分の名前（Personal Team）を選ぶ
3. TARGETS の **EkiKokoWidget** でも同じように Team を選ぶ
   - 「Bundle Identifier が使えない」と出たら、両方の末尾に自分だけの文字を足す
     （例: `app.ekikoko.ios.taro` と `app.ekikoko.ios.taro.widget`。ウィジェットは必ず本体の後ろに `.widget`）
4. iPhoneをケーブルでMacにつなぐ。iPhoneの 設定 → プライバシーとセキュリティ →「デベロッパモード」をオン（再起動あり）
5. Xcode上部の実行先で自分のiPhoneを選び、▶（または ⌘R）
6. 初回は iPhoneで 設定 → 一般 → VPNとデバイス管理 → 自分のApple ID →「信頼」

無料のApple IDで入れたアプリは7日で起動できなくなる。そのときは手順5をもう一度。

## iPhone自体の機能で知らせる

- **電波がなくても動く**: 駅データはアプリの中にあり、通信をしない
- **振動**: 降りる駅の1つ手前で3回振動（設定でオフにできる）
- **読み上げ**: 「次は、荻窪です。降りる準備をしてください。」と日本語で読み上げる。
  標準は「イヤホンのときだけ」（車内で周りに聞こえないように）。駅を出るたびに「次は◯◯」も選べる
- **ショートカット・Siri**: 「エキココでいつもの電車」で、いちばん最近の区間で乗車を始める
- **Suicaで自動開始**: ショートカットアプリ →「オートメーション」→「＋」→「取引」→ Suica を選ぶ →
  アクションに「エキココ」の「いつもの区間で乗車を始める」を追加 →「すぐに実行」。
  改札でタッチすると、エキココが乗車を始める（出場時にも動くので、そのときは「終了」を押す）

保存はSwiftData（よく使う区間と乗車の記録）。iOS 17以上が必要。

## 試し方

1. 電車に乗ったらアプリを開き、乗っている路線を選ぶ → 降りる駅をタップ
2. 位置情報は「アプリの使用中は許可」、通知は「許可」
3. 画面を消してロック画面を見る。路線・次の駅・降りる駅まで約何分が出ていれば成功
4. 降りる駅の1つ手前で通知が来るか確認

## 更新の取り込み

```
cd test_fable && git pull && cd ios && xcodegen
```
そのあとXcodeで ▶。

## データ

`EkiKoko/Resources/lines.json` は `node tools/build_ios_data.mjs` で `stations.js` から作る（手編集しない）。
