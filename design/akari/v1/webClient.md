# Web クライアント詳細設計

[画面仕様](../../../docs/akari/v1/webChat.md) / [API](apiContract.md)

## 構成と表示

初回は Go の埋め込み静的ファイル、HTML、CSS、標準ブラウザ API の ES modules を使う。すべて同一オリジンで配信する。
ルーターは History API、状態は一つのメモリ内ストア。通信、表示、入力中の下書きを分離する。取得した本文を HTML として解釈しない。

- 背景は白磁色 #F8FAFC、本文 #182A3A、補足 #495D70、参照とフォーカス #145F71、本人の発言背景 #E2F0F2、停止と失敗 #A0273B。リンクは下線付き。選択中の話題には線と文字の太さも使う。
- 本文はヒラギノ角ゴシック系 16px、行高 1.8、補足 14px、見出し 20px。会話は最大 42em。本人の文は右寄せの面に左揃え、Akari の文は左揃え。感情の数値や毎回の根拠ラベルで本文を埋めない。
- 1200px 以上は左 248px、中央可変、開いた詳細 352px。768〜1199px は左 208px、詳細は重ねて開く。767px 以下は一画面。320px 幅でも本文を折り返す。縦は 100dvh、入力欄と上部操作は固定し、会話だけをスクロールする。
- 操作領域は 44px 四方以上、キーボードフォーカスは 3px の輪郭。日本語入力中は Enter で送らない。デスクトップは Enter 送信、Shift+Enter 改行。タッチ端末は改行と送信ボタンを分ける。Escape で詳細を閉じ、呼出元にフォーカスを戻す。
- 返信確定と未達は一回だけ読み上げる。時間経過や SSE 再接続を逐次読み上げない。全停止はモーダル内からも直接実行できる。動きを減らす設定ではスクロール補間を切る。

## 画面と通信の対応

| 経路 | 読み込み | 書き込み・復帰 |
| --- | --- | --- |
| /login、/setup | getSession、getProfile、getControls、listGrants | login、updateProfile、updateControls、createGrant。途中で離れたら未確定の項目だけ再表示 |
| /chat/:id | listThreads、listMessages、getReceipt | createThread、sendMessage、cancelReply。返信再生成は retryReply を使い元の入力に紐付ける |
| /activities、/activities/:id | listActivities、getActivity、getArtifact | commandActivity。変更時には常に詳細の最新版を読む |
| /inbox、/inbox/:id | listNotifications、getNotification | 詳細表示成功後に readNotification。受信だけで既読化しない |
| /memories、/memories/:id | listMemories、searchMemories、getMemory | commandMemory、getReceipt。失効時に関連する表示を破棄 |
| /profile | getProfile | updateProfile。初回確定後は初期値の再送を許さない |
| /settings | getControls、listGrants | updateControls、createGrant、revokeGrant、stopAll、resume、logout |

初期表示は session の eventCursor を起点に watchEvents を開き、並行して現在の画面を読む。より新しい版が来た部分だけ再取得する。
URL には ID だけを置き、検索語、本文、コードを置かない。ブラウザの恒久ストレージ、Service Worker、外部フォント、アクセス解析に私信を残さない。
履歴の位置は画面内の先頭発言 ID とずれ幅で保持する。ログアウト、401、閉じた画面の再表示では本人を再確認し、未認証ならストアと DOM を消す。

## テスト

幅 320、390、1024、1440px、文字拡大 200%、日本語 IME、Tab のみ、VoiceOver で、初回設定から[短編の場面](../../../docs/akari/v1/scenarios.md)を通す。
長文と改行のない URL、低速応答中の連投、二つのタブでの既読と停止、メモリ削除直後の戻る操作、通信断直後の再送を含める。
合格には、本文の横切れなし、停止が常に操作可能、下書きの別話題への混入なし、失効した本文の再表示なし、誤送信ゼロを要する。
