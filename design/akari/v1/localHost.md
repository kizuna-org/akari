# ローカル本番の構成と本人確認

[技術設計](README.md) / [本番運用](operations.md) / [モデルと予算](inference.md)

## 境界

macOS の本人アカウントで一つの Go バイナリをユーザー LaunchAgent として動かす。
Web と API は同一プロセスの `https://127.0.0.1:18443` のみ。外部 DNS、トンネル、LAN 公開、コンテナへのポート転送、外部 IdP は使わない。
ブラウザを閉じても、本人が Mac にログインしてホストが稼働している間は活動と配達を続ける。
Mac のスリープ、ログアウト、電源断の間は実行できない。スリープ防止や代理端末からの配達は初回には設けない。

ローカル限定は画面とデータ保管、操作権限に適用する。モデル推論のための Google への通信は別に本人の許可を要する。
プロセスのアプリケーション通信は設定されたモデルの HTTPS 宛てに限る。リダイレクトは追わず、モデル出力から接続先を変更しない。
ブラウザは外部スクリプト、解析、フォント、リンクの先読みを使用しない。

## 配置と起動の契約

下記は実装する管理コマンドの仕様。現在の CLI で実行済みの操作ではない。

| 項目 | 値、検査 |
| --- | --- |
| 本体 | `~/Library/Application Support/Akari/v1/` 配下に bin、state、run、config。ディレクトリ 0700、私有ファイル 0600。所有者相違、共有可能な秘密ファイルは拒否 |
| DB | `state/akari.sqlite3`。一つの書込プロセス。起動中は run/host.lock を排他保持 |
| 設定 | config/host.json に下記の公開設定だけを保存。未知のキーは拒否。初回設定以降は保存済み DB を初期値で上書きしない |
| 秘密 | macOS キーチェーンにアカウント別の API キー、セッション用秘密、照合鍵、バックアップ鍵を個別保管。CLI 引数、環境の一覧、ブラウザへ出さない |
| TLS | 初回セットアップで 127.0.0.1 の IP SAN を持つ本人専用証明書を作り、本人のログインキーチェーンで当該証明書だけを信頼する手順を示す。未信頼や期限切れでは警告回避や平文への自動切替をしない |
| LaunchAgent | ログイン時起動、異常終了の再試行間隔 30 秒、終了猶予 20 秒。停止フラグを復元するまで処理を開かない |
| バックアップ | 本人が指定する別のローカル暗号化ボリューム。鍵の復旧手段を同一 Mac の外にも保管。未接続なら劣化を表示し、クラウドへ退避しない |

```json
{
  "configVersion": 1,
  "listen": "127.0.0.1:18443",
  "zone": "Asia/Tokyo",
  "provider": "gemini",
  "model": "gemini-4-neon",
  "secretRef": "keychain:akari-v1/gemini",
  "tariff": "neon-standard-20261231",
  "monthLimitMicros": 10000000,
  "selfMonthLimitMicros": 2000000,
  "externalTools": false
}
```

- `akari init` は空の保存先にのみ初期化し、自分の OS ユーザーの ID、ローカル発行元、ランダムな本人 ID と Akari ID を固定する。画面から本人登録や二人目の追加はできない。API キー未登録時は推論停止で起動できる。
- `akari serve` は所有者、TLS、単一起動、スキーマ、失効情報を検査して待受を開始する。許可以外の listen、externalTools=true、月額の上限引き上げ、未登録の provider は起動時に拒否する。
- `akari login-code`、`akari status`、`akari stop-all` は run/control.sock の本人専用 Unix ソケットに接続する。接続元 UID を検査し、ファイルの権限と合わせて制御する。CLI から秘密や会話本文を取得させない。
- `akari stop-all` は Web と同じ停止処理を実行する。DB 障害で停止を保証できなければ OS 側で LaunchAgent を停止し、次回は復旧確認まで起動しない。管理用の停止とログアウトは連動させない。

## ログインとセッション

1. 本人の端末に乱数 128 ビットのコードを一度だけ表示する。5 分で失効、再発行で旧コードを無効化。ホストは照合値だけをメモリ上に保持し、再起動で破棄する。5 回の失敗で失効し次の発行まで 30 秒待つ。
2. Host と変更系の Origin が固定したオリジンに一致することを検査する。クロスオリジン要求や転送ヘッダーによる本人判定を許さない。POST /session の本文でのみコードを受け、成功時に単一処理で消費する。URL やアクセスログに入れない。
3. 256 ビット乱数のセッション ID を `__Host-akari` Cookie に設定する。Secure、HttpOnly、SameSite=Strict、Path=/、Domain なし。DB にはダイジェストだけを保存。CSRF 用の値はセッション ID と別鍵から標準 HMAC で生成し、GET /session で返し、変更時に専用ヘッダーと照合する。
4. 無操作 30 分、絶対期限 12 時間。SSE の維持だけでは延長しない。ログアウト、起動し直し、本人の変更でセッションを失効。本人確認が切れても合意した通知までは解除しない。
5. 全 API と私有画面は Cache-Control: no-store。CSP は default-src と connect-src を self、frame-ancestors、object-src、base-uri を none とし、インライン実行を許可しない。ログに Cookie、コード、本文、検索語を残さない。

セッション管理の参考は [OWASP Session Management Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Session_Management_Cheat_Sheet.html)。
本人と同じ権限で任意の処理を実行できる侵害済みの Mac は保護範囲外とする。

## 初回の試用判定

別の OS ユーザー、未認証の別ブラウザ、不正な Origin、失効コード、期限切れセッションでは私信を読めないことを確認する。
IPv4 のループバック以外で待ち受けていないこと、ネットワーク遮断中も履歴、停止、既存予約が使えること、
スリープ復帰、鍵未設定、証明書失効、別媒体の取り外しを個別に試す。ローカル認証の検証と Gemini への接続確認は別々に記録する。
