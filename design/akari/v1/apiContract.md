# HTTP、イベント、再試行の詳細契約

[技術設計](README.md) / [OpenAPI 3.1 定義](openapi.yaml) / [保存契約](storage.md) / [認証](localHost.md)

パス、必須項目、型、列挙値、ヘッダー、成功時の応答は OpenAPI の 31 操作を正とする。
以下はスキーマだけで表せない制約。すべて JSON、イベント購読だけ text/event-stream。
時刻はオフセット必須、サーバーの返却は UTC の Z 表記。ID は安定した不透明文字列とし、表示名や本文を含めない。

## 受付、版、再送

- セッション作成は未認証で一回コードを検証する。その他の API は本人のセッション必須。すべての POST、PATCH、DELETE で Origin を検査し、ログイン以外では CSRF トークンも要求する。
- 検索は検索語を URL に残さない読み取り専用 POST。これとログイン以外の変更に Idempotency-Key を付ける。キーは一操作一 UUID、同一ブラウザの再送では同じものを使う。
- 本人と現在の開示権限を確認し、メソッド、パス、正規化した入力、If-Match の組をサーバー秘密鍵でダイジェスト化する。同一キーの照合は新しい版の検査より先に行う。受理済みなら副作用は追加せず保存した受付結果を返す。失効した本文は再送しない。別入力なら 409。キーの記録を期限で捨てて古い操作を再実行しない。
- 単一資源の revision は 1 始まりの整数。ETag は例えば `"7"`。既存値の更新はその値を If-Match に指定する。配列の項目にも revision を返す。GET なしの変更は一覧にある版を使う。追加、全停止、セッション終了に古い版を要求しない。
- PATCH /controls の対象は preferences 全体。PATCH /profile の update はキーが一致する軸だけを更新し、未指定の軸を維持する。重複軸、未知の軸、初期化済みへの initialize は拒否。設定変更では学習済みの現在値を再計算しない。
- GET /profile は初期化前に initialized=false と ownerName=null を返す。初期化後は initialized=true と登録済みの呼び名を返す。
- JSON の未知キー、同名キーの重複、非有限数、空白だけの本文を拒否する。リクエスト上限 64 KiB、発言は 8,000 Unicode 符号位置以内かつ UTF-8 32,000 バイト以内。原文は保存し、検索用表現だけを正規化する。

## 発言と活動

```http
POST /api/v1/threads/t1/messages HTTP/1.1
Host: 127.0.0.1:18443
Origin: https://127.0.0.1:18443
Cookie: __Host-akari=<session>
X-CSRF-Token: <token>
Idempotency-Key: a9b03bce-864e-4ac1-a7d4-3f4dde33768d
Content-Type: application/json

{"text":"明日の朝8時に最後の一行を見直すと教えて"}
```

202 で下記を返す。この時点で確定しているのは発言の保存まで。会話の受付 ID は Receipt.id を指す。

```json
{"id":"r1","revision":1,"state":"accepted","resourceIds":["m1"],"reasonCode":null}
```

- 受付状態は accepted → running → done、cancelled、failed のいずれか。確認待ちの質問が必要なら、質問と proposed の活動を保存して受付を done にできる。受付の完了と依頼の達成は別々に表示する。
- 返信停止は未配達の生成だけを対象にする。再生成は failed または cancelled の返信に限る。元の発言を新規入力として追加せず、確定済みの予定、学習、実行操作を再利用し、表現だけを新規受付でやり直す。
- 話題や発言の ID が同じ本人のものでも別スレッド宛ての replyTo は拒否。sourceIds は再表示可能な根拠だけを含め、開示不可や失効済みは除く。成果物が self のままなら本人からの直接取得も拒否する。
- Activity.id は goal_id。約束のある目標は一対一の commitments を結合する。commandActivity では目標と約束を同じ取引で更新する。range=next は未消化の先頭一回だけ、series は以後全回。単発は next のみ。趣味は series の休止、再開、取消だけを受け付ける。
- startAt の UTC オフセットと zone の対応を検査する。until は最後に許可された時刻を含み、開始より前は禁止。weekly は開始と同じ現地曜日。undecided では同じ本人の依存先 ID が必要。exception はその回に対応する本人の明示許可がなければ無効。
- 変更で時間帯をまたぐ場合は確認済みの一回分の例外か時刻変更を要求。禁止中の予約をまとめて解除しない。全停止は stopGeneration を一度進めて、既に停止中なら現状を返す。再開には最新の版と同じ世代が必要。
- 記憶の correct.once は元の事実を置き換えずその話題の該当場面だけに適用する。forget.memory は記憶と派生先を遮断し、元発言を保持する場合にも再抽出を禁止。forget.source は原文から派生先までを対象にする。confirmImpact が現時点の affectedIds と異なれば 409 で再提示。202 は利用停止の確定、done は削除と再計算、別保管への失効記録の反映後。
- 許可対象は model と autonomy なら本人の Akari ID と設定版、notify なら活動 ID と活動版。発行時には申請された送信先と目的、または通知先と対象回を現在の設定や依頼と照合し、正規化した条件を保存する。本人の明確な予約依頼は会話内で同じ許可を作れる。連絡停止の例外は任意の雑談に流用できない。

## 差分と復帰

一覧は既定 30、最大 100。時刻降順と ID の複合キー、発言は sequence の新しい側からページを切り、ページ内は昇順で返す。
カーソルには対象、フィルターのダイジェスト、最初の確定位置と最終キーを含める。無効時は先頭から再取得。
記憶検索の本文と検索語は URL、アクセスログ、イベントに出さない。

```text
id: 23
event: change
data: {"seq":23,"kind":"notification","resourceId":"n1","revision":1}

```

初回 after、再接続は Last-Event-ID を優先。15 秒ごとにコメントを送る。changes を 24 時間残し、指定位置より後を昇順で再送する。
古すぎる位置、復元後の未来位置、配信待ちが 256 件超なら kind=reset、resourceId=session、現行の seq と設定版を返し全再読込。
同一 seq は重複適用しない。失効や停止はキャッシュを破棄してから再読込。セッション終了時は購読を閉じる。

## エラー

| HTTP | code の例 | クライアントの扱い |
| --- | --- | --- |
| 400 / 413 / 415 / 422 | invalid_json、too_large、unsupported_type、invalid_field | 入力を保持し該当箇所を示す |
| 401 / 403 / 404 | login_required、denied、not_found | 再認証、許可の確認、または表示破棄。非公開資源の存在を他者に明かさない |
| 409 | key_conflict、impact_changed、stopped、already_completed | 自動再送せず状態を再取得 |
| 412 / 428 | stale_revision、revision_required | 変更差分を示し、再確認後は新しいキーで送信 |
| 429 / 503 | rate_limited、storage_unavailable | Retry-After と同一キーを使う。保存不能時は未受理表示 |
| 500 | internal_error | requestId で照合。受理済みか不明なら同じキーのまま再確認 |

予算不足や推論失敗が受付後に判明したら Receipt.reasonCode に budget_exhausted、model_unavailable、invalid_output などを返す。HTTP の再送で推論を重ねない。
