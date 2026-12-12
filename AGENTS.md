# ContextHub Client 開発ガイド

利用者向けの説明・ビルド手順は[README](README.md)にあります。このファイルは開発時だけに必要な規約・構成・検証手順をまとめます。

## 開発規約

- 対象はMac（Apple Silicon）とAndroid。iPad/iOSは対象外。Flutter/Dartで共通画面を作る。
- 日本語で報告・文書・コメントを書く。識別子は英語。既存Markdownが正本で、SQLiteは追加しない。
- 本体の固定公開版をvendor/context-hubへ置く。個人運用repo・実Vault・秘密・端末IDをコピーしない。
- 原文と生成物は編集しない。書込は本人操作に対応したInputの新しいcapture要求と、候補を明示確認した採用・却下・適用停止要求、定義hashに結び付けたプロジェクト状態変更要求（休止・完了には、本体の`project_status_note`にあるときだけ締めのひとことを本文に添えられる）と名前・別名・キーワードの変更要求、統合元と統合先の定義hashに結び付けたプロジェクトの統合・取り消し（project-merge・project-unmerge）要求、名前の重なりを確かめた新しいプロジェクトの作成要求、NOW.mdのhashに結び付けた「NOWを生成版に戻す」要求、NOW項目キーに結び付けた完了報告・誤りとして外す報告（理由と一言）と期日・見直す日（と繰り返し）・手間の目安（item-effort）の依頼、確認した回の期日に結び付けた定例の今回の完了・見送り（item-occurrence）要求、繰り返しのある項目の項目キーに結び付けた続いていない定例の「そのまま」（item-round-keep）要求、本人が入力した問いの記録に聞く（ask）要求、本人が有効にしたVaultでの好み（ピン留めと並び順・ひな形・かごの上限）をそろえる（client-preferences）要求、下書きhashに結び付けた見送り要求、訂正チェーンの最新の入力IDに結び付けた訂正（correct）要求、確認した時点のアイデアのhashに結び付けた束ねる・別の話にする（idea-link）要求、今週の気づきの実行IDと項目キーに結び付けた反応（insight-reaction）要求、person.mdのhashに結び付けた人の名前・呼び名の変更と外す要求と名前の重なりを確かめた人の登録（person-definition）要求だけ。今週の気づきの問いへの答えは、meta（`capture_mode: insight-answer`など）を付けたcapture要求として送る。メモの続きは、前のメモの入力IDを`continues`に付けたcapture要求として送る。本人が次の一手に直接足す行動は、`kind: action`のcapture要求（プロジェクトを決めない行動は`project`を省く・作業ツールなし・本文は1行200文字以内。AIの読み取りを引き取るときは元の行を`meta`の`action_from_input`・`action_from_text`・`action_from_key`に付ける。新しく足す行動には、本体の`action_fields`にあるときだけ、手間の目安・札・期日`due`・定例の繰り返し`repeat`を添えられる）として送る。まとめて追加するときも、1行ごとに別の操作IDのcapture要求にする。model/Gateway/Syncthing設定・サービス管理を追加しない（本体側の設定のこと。選んで深掘りで端末から呼ぶモデルとEffortの選択は、アプリ専用領域の`guided.json`だけに置く）。
- Androidは選択したローカルフォルダーへのSAF権限を利用。全ストレージ権限を要求しない。Macは選択したVaultの通常ファイルのみを扱い、symlinkとパス逸脱を拒否する。
- 読取は1ファイル1MiB、合計64MiB、読むファイル20000件・走査100000エントリー、深さ12。アプリが参照しない本体の記録（`snapshotSkippedPaths`）は数えず読まない。表示の再読込は更新時刻と大きさが変わらないファイルを前回の本文から引き継ぎ、確認を伴う操作（コピー・採用・依頼）は全体を読み直す。Androidは起動時にも引き継げるよう、読んだ内容の写しをアプリのキャッシュ領域に1つだけ残す（本人が設定で外せる。Vaultを選び直したとき・Vaultを読めなかったときは消す。写しは起動時の表示にだけ使い、確認を伴う操作には使わない。残すものを増やすときは[SECURITY.md](SECURITY.md)も直す）。部分読取の注意、出典、未検証、訂正、競合、受付と整理の状態を保持する。
- 保存は操作IDとfingerprintを先にアプリ専用領域へ耐久記録。同じ操作を再作成しない。結果不明は確認のみ。Inputに依頼のファイルがないと確かめられた操作だけは、本人の操作で破棄できる（journalを`discarded`にし、同じ操作IDでは保存し直さない。自動では破棄しない。画面の言葉は「破棄する」。保存済みの依頼を消す「取り下げる」、フォームを閉じる「やめる」と分ける）。壊れた確認情報は新規保存を止め、閲覧は継続する。
- 保存確認・同期・Mini受領・整理完了を区別する。読込時刻を同期完了と表示しない。
- 生HTML・外部画像を実行/取得しない。内部リンクは取得済みの記録だけ、外部http(s)は明示操作のみ。
- fixtureはサンプル/一時Vaultのみ。回帰はRED→GREEN。flutter analyze、flutter test、両OSのbuild、実アプリ検証を行い、未検証を明記する。
- 実Vault書込、モデル課金、環境設定/常駐サービス変更、公開・pushは別途対象と影響を示して承認を得る。可逆な開発とサンプル検証は継続する。
- ネットワークへ接続するのは選んで深掘りだけで、本人が登録したAPIキーでClaude APIを呼ぶ。呼び出しは`lib/ai/`に閉じ、ほかの機能から使わない。テストは偽の`ModelClient`・`HttpTransport`・`SecretStore`を使い、実APIを呼ばない（実際の呼び出しはモデル課金にあたる）。APIキーをVault・状態ファイル・ログ・エラー表示に出さない。
- ツールが生成する設計・実装計画・途中レビュー・進捗ログなどの中間成果物は `.agent-work/` などのGit対象外領域へ保存し、コミットしません。`docs/superpowers/`・`docs/reviews/`・作業用の計画/判断ログも公開対象外です。README・利用手順・構成説明・現在の制限・最終的な検証状況は公開資料として整え、途中経過を残しません。

## コード構成

- `lib/core/`: 上限付きsnapshotのMarkdown/frontmatter・receipt・訂正の読取、検索、context、候補一覧と方針の読取、選んで深掘りの依頼の組み立てと出力の検証（`guided.dart`）、秘密情報らしい文字列の検出（`secrets.dart`。本体と同じ規則）、メモに書いた #タグ の拾い方と本体のタグの一覧の型（`tags.dart`。本体と同じ規則で、本体の`tag-cases.json`で照合する）、Androidのホーム画面ウィジェットに出す内容（`home_widget.dart`）、判断待ちの一覧と既読の記録・通知の文（`attention.dart`）、期日の通知で数える項目と通知の文（`due_notice.dart`）、期日が重なる日の数え方と期日を選んだ日の見通し（`due_load.dart`。本体の`item-load.ts`と同じ規則で、数え方は本体の`due_load`から読む）、読込にかかった時間の内訳と表示の行（`load_timing.dart`）、端末に残す前回の内容の形と確かめ（`snapshot_cache.dart`）。
  - `lib/core/repository.dart`の`HubRepository`（Vaultのsnapshotから画面に出すものを読み取る）は、フィールド（遅延して求める値を含む）・コンストラクター（読み込みの順序）・読み込みの問題の記録（`copyBlocked`など）・静的メンバーだけを持ち、読み取りの中身は`lib/core/repository/`の`part`ファイルに読み取りの種類ごとの拡張（`extension HubRepositoryNowItems on HubRepository`など）として置く。`intake.dart`（受付・訂正のチェーン・整理のやり直し）・`now_items.dart`（NOWの項目・完了と外す報告・先に済ませることの先の項目）・`item_mark_records.dart`（項目の印の記録の種類ごとの定義と、その読み取り）・`item_marks.dart`（期日・手間・札・手順・連絡待ち・次に話すこと・取りかかり中・いつかやるの印と1日の締め）・`item_detail.dart`（項目の詳細画面に出す経緯と、この項目を先に済ませることに選んでいる項目）・`projects.dart`（プロジェクトの定義・状態・領域・統合・作成・ピン留め）・`unassigned.dart`（プロジェクト未定と本人が足した・移した行動）・`references.dart`（資料と人）・`reviews.dart`（週次レビュー・増えた・片付けたの推移・いつかやるの一覧・今週の気づき・まとめ・バックアップの確認）・`ideas.dart`（アイデア・記録に聞く・好み・いま有効な方針・下書き）・`search.dart`（検索と別AIへ渡す資料）・`day_view.dart`（日付から振り返る画面の、日ごとのメモ・完了・定例の回）・`tags.dart`（本体のタグの一覧・記録ごとのタグ・選べるタグ）。
  - 項目の印の記録（`90_system/item-schedules/SCH-*.json`など、期日・手間・札・資料・手順・先に済ませること・連絡待ち・次に話すこと・定例の「そのまま」・取りかかり中・いつかやる）は、置き場・記録IDの接頭辞・欄の形・項目ごとの最新の記録を覚えるかを持つ定義（`_ItemMarkRecords`）を`item_mark_records.dart`の一覧`_itemMarkRecordKinds`に並べ、`_readItemMarkRecords`がVaultのファイルを1回だけ走査して読む。作成時刻は`_markTimes`、項目ごとの最新の記録IDは`_latestMarks`に種類ごとに入る（`latestScheduleIdFor`などはここから引く）。新しい印は定義を1つ足して一覧に並べ、受付の定義（`intake/items.dart`の`_itemMarkKind`）には同じ定義を`records:`で渡す（受領の記録IDの接頭辞と、反映を確かめる作成時刻に使う）。`test/item_mark_records_test.dart`の`markCases`にも足す。完了・外す報告（`item-resolutions`）は外す記録と統合先への読み替えを持つので、`now_items.dart`の`_readResolutions`で別に読む。
  - 受付の依頼（`Input/`）は、依頼の種類ごとの定義（`_IntakeKind`: 操作名・形の確認・見出し・受領結果の確認・断られたときの説明・反映待ちの記録）を`lib/core/repository/intake/`に置き、`kinds.dart`の登録表`_intakeKinds`に並べる。`intake.dart`の`_readIntake`は操作名で定義へ振り分け、受付と断りの記録の共通の確かめだけを行う。定義のファイルは本体の登録表（`packages/core/src/intake/operations/`）と同じまとまり: `memos.dart`（メモ・訂正・資料・整理のやり直し）・`decisions.dart`（候補と方針の判断）・`projects.dart`（プロジェクト）・`items.dart`（項目の報告と印）・`reviews.dart`（見直し・1日の締め・アイデアの束ね・気づきへの反応）・`others.dart`（下書きの見送り・現状を戻す・記録に聞く・好み・人）。新しい依頼は定義を1つ足して登録表に並べ、`_readIntake`には手を入れない。複数の依頼を読み終えてからまとめて決めるもの（アイデアの組・語彙・気づきへの反応）は`_IntakeScan`に集める。
  - 拡張はフィールドを持てないので、状態を足すときは`repository.dart`の`HubRepository`にフィールドを足し、読み取りは該当する`part`ファイル（なければ新しいファイル）に書く。同じライブラリなので`_`で始まるメンバーはそのまま使える。拡張から`HubRepository`の静的メンバーを使うときは`HubRepository.`を付け、ほかの拡張に置いた静的メンバーは拡張の名前（`HubRepositoryUnassigned._actionSourceOf`など）を付ける。拡張の中では、修飾しない名前はトップレベルの関数・変数（`repository.dart`と、それが読み込むライブラリ）が`HubRepository`のメンバーより先に見つかる。トップレベルに`HubRepository`のメンバーと同じ名前の関数・変数を足すと、型が合えば解析で示されないまま呼び先が変わるので、同じ名前を付けない。拡張のメソッドは`repository.dart`を読み込んだファイルからしか見えないため、`HubRepository`のメソッドを使うファイルでは`repository.dart`を読み込む（読み込みがないと「定義されていない」と解析で示される）。
  - `lib/core/models.dart`（画面とVaultの読み取りが共有する型・定数・小さな関数）は、ライブラリの入口として`import`・`export`・`part`と、snapshotと記録の基本（`digest`・`recordId`・読まない記録の一覧・上位の版と読取上限の注意・`newerSchema`・`SnapshotTimings`・`VaultSnapshot`・`HubRecord`・`NowEntry`）だけを持ち、ほかは`lib/core/models/`の`part`ファイルに領域ごとに置く。`items.dart`（NOWの項目と定例の続き具合（`ItemRounds`）、外す理由・手間の目安・取りかかり中・先に済ませること・手順・場所と道具の札・連絡待ち・次に話すことの印、本人が追加する行動、プロジェクト未定のメモ）・`schedules.dart`（期日・見直す日・定例の繰り返しと日本時間の暦日の計算）・`projects.dart`（プロジェクトの定義・状態・統合・領域・作成の依頼・望む結果）・`reviews.dart`（1日の締め・まとめ・今週の気づき・いつかやる・しまったアイデア・週次レビュー・増えた・片付けたの推移（`ItemFlow`））・`records.dart`（記録に聞く・検索の絞り込み・似ているアイデア・資料棚）・`system.dart`（バックアップの確認・作業記録の下書き・受付の状況・生成物の競合・人の登録の依頼）。`part`ファイルは`import`を持てないので、使うパッケージは`models.dart`で読み込む。読み込む側は今までどおり`models.dart`だけを`import`する。
- `lib/ai/`: 選んで深掘りのClaude API呼び出し（HTTPS）と、テストで差し替える外部とのやり取りの束ね（`GuidedServices`）。
- `lib/storage/`: OSアクセス契約、本文を含まない操作journal、固定REQ IDによる保存確認、候補の採用・却下・適用停止要求の保存、選んで深掘りの途中の状態（`guided.json`）とAPIキーの保管、文脈かご（`basket.json`）、メモのひな形（`templates.json`）。状態ファイルを増やすときは、Dart・Swift・Kotlinの操作journalから除く一覧（`nonJournalStates`）にも加える。Androidが残す前回の内容の写し（`vault-snapshot.json`）は状態ファイルではなく、キャッシュ領域に置く（`readSnapshotCache`・`writeSnapshotCache`）。
  - `lib/storage/capture_service.dart`の`CaptureService`（Inputへ依頼を書く）は、フィールド・直列化（`_serial`）・操作journalの読み書きと確認（`_readJournal`・`_confirm`・`confirm`・`journalState`・`pending`・`journalRequests`）・依頼の保存に共通の`_saveRequest`・`nonJournalStates`だけを持ち、依頼ごとの`save*`は`lib/storage/capture/`の`part`ファイルに依頼の種類ごとの拡張（`extension CaptureServiceItemMarks on CaptureService`など）として置く。`capture.dart`（メモ・作業要約の保存と`CaptureDraft`・行動・訂正）・`review_requests.dart`（候補の採用・却下・適用停止・方針の「まだ有効」・今週の気づきへの反応・アイデアを束ねる・下書きの見送り）・`project_requests.dart`（プロジェクトの状態・統合・作成・NOWを生成版に戻す・領域・定義と`ProjectDefinitionDraft`）・`item_requests.dart`（完了・解決・外す報告と「片付いたかも」の見送り）・`item_marks.dart`（期日・手間・手順・札・いつかやる・連絡待ち・次に話すこと・取りかかり中・定例の回と「そのまま」・先に済ませること）・`day_week.dart`（いつかやるの見直し・週次レビュー・1日の締め）・`other_requests.dart`（整理のやり直し・資料・人・記録に聞く・好み）・`withdraw.dart`（取り下げと`WithdrawnRequest`）。
  - 新しい依頼は該当する`part`ファイル（なければ新しいファイル）に拡張のメソッドとして足し、`_serial`の中で形を確かめてから`_saveRequest`へ渡す。`part`ファイルは`import`を持てないので、使うライブラリは`capture_service.dart`で読み込む。操作IDの形（`_uuid`）はトップレベルに置いているので、拡張からもそのまま使える。拡張のメソッドは`capture_service.dart`を読み込んだファイルからしか見えず、差し替え（`implements`）では上書きできない。
- `lib/app/` / `lib/ui/`: 共通画面、Vault切替の応答管理、安全なMarkdownリンク。`lib/app/attention_check.dart`は、Androidでアプリを閉じている間に動く確認待ちと期日の確認（`lib/main.dart`の`attentionCheck`から呼ぶ。読むだけで書かない）。`lib/ui/views.dart`はホームの画面・ダイアログ・表示用の関数をまとめて公開する入口（`export`だけ）で、中身は下の`lib/ui/hub/`・`lib/ui/dialogs/`などに分けている。ほかの画面とテストは`views.dart`を読み込めばよい。
  - `lib/app/controller.dart`の`HubController`（画面からの操作を受けて読み込み・保存・依頼をする）は、フィールド・コンストラクター・通知（`_changed`と、拡張から通知するための`_notifyListeners`）・Vaultの選択と読み込み（`activate`・`reload`・確かめるための読み直し`_verifiedRepository`）・破棄・記録の中のリンクの解決（`resolveLink`）と、拡張をまたいで使う静的メンバー（`message`・`_refuseMerged`など）だけを持つ。操作の中身は`lib/app/controller/`の`part`ファイルに機能ごとの拡張（`extension HubControllerItemMarks on HubController`など）として置く。`preferences.dart`（ピン留めと並び順・好みを端末間でそろえる・ひな形・自動の読込・メニューの欄の開閉）・`home_state.dart`（保存したメモの進み具合・今日の3つ・ホーム画面ウィジェット・判断待ちと通知）・`context_basket.dart`（contextと文脈かご）・`capture.dart`（メモの保存・訂正・保存の確認・添えるファイル・依頼の保存に共通の`_confirmedRequest`）・`review_requests.dart`（候補の採用・却下と方針の「まだ有効」）・`project_requests.dart`（プロジェクトの状態・統合・定義・領域・作成）・`item_requests.dart`（完了・解決・外す報告、行動の追加と移動）・`item_marks.dart`（期日・手間・手順・先に済ませること・札・いつかやる・連絡待ち・取りかかり中・定例の回と「そのまま」）・`day_week.dart`（1日の締めと週次レビュー）・`other_requests.dart`（整理のやり直し・資料・人・取り下げ・記録に聞く・競合・アイデア・今週の気づき・下書きの見送り）・`seen.dart`（端末の設定ファイルの読み書きと前回見てからの変化）・`snapshot_cache.dart`（前回読んだ内容を端末に残す・起動時に読み出す・消す）。
  - 拡張の決まりは`HubRepository`と同じ。状態を足すときは`HubController`にフィールドを足し、操作は該当する`part`ファイル（なければ新しいファイル）に書く。拡張から`HubController`の静的メンバーを使うときは`HubController.`を付け、文字列の中では`${HubController.maxPins}`のように書く。1つの拡張だけで使う静的メンバーはその拡張に置く。`notifyListeners`は拡張から呼べないので`_notifyListeners`を通す。トップレベルに`HubController`のメンバーと同じ名前の関数・変数を足さない。拡張のメソッドは`controller.dart`を読み込んだファイルからしか見えないため、`HubController`の操作を使うファイルでは`controller.dart`を読み込む。
  - `lib/ui/hub/`: ホームの各画面。`hub_view.dart`の`HubViewState`が状態（検索条件・表示件数・絞り込み）と画面の切り替え（`build`）だけを持ち、画面ごとの組み立てと操作は同じフォルダーの拡張（`extension HubNext on HubViewState`など）に置く。拡張から描き直すときは`setState`ではなく`refresh`を呼び、状態を足すときは`HubViewState`にフィールドを足す。画面は`home_page.dart`（ホーム）・`next_page.dart`（次の一手）・`project_page.dart`（プロジェクト）・`projects_page.dart`（メニューの「すべて表示」から開くプロジェクト一覧。メニューに並べる件数`menuProjectLimit`もここ）・`search_page.dart`（検索・文脈かご）・`weekly_page.dart`（週次レビュー。段の順番・進み方と、段ごとの中身と残りの件数を引く表`weeklyStepTable`だけを置き、各段の中身は`weekly/`のpartファイル（`rows.dart`は点検の行の選び方と行・面・見出しの部品、ほかは段ごと）の`weeklyXxxStep`に書く。段を足すときは`models/reviews.dart`の`weeklySteps`・`weeklyStepLabels`と表に1行ずつ足す）・`someday_page.dart`（いつかやる）・`people_page.dart`（人ごとの見返し）・`intake_page.dart`（保存と反映）、項目の行とボタンは`item_rows.dart`、項目への操作は`item_actions.dart`、1つの項目の詳細画面は`item_detail_page.dart`（印の横の操作は、行の「…」と同じ`itemMenu`・`unassignedMenu`の項目を鍵で探して使う。操作を足すときは「…」に足せば詳細にも出る）、次の一手の追加は`action_add.dart`（画面の外の入口からも呼ぶので、拡張ではなく関数）、プロジェクトへの操作は`project_actions.dart`。ホームと「次の一手」に出す欄は`today_section.dart`（今日の3つ）・`day_close_section.dart`（1日の締め）・`insights_section.dart`（今週の気づき）・`flow_section.dart`（ふりかえりとプロジェクトの画面の、増えた・片付けたの週ごとの推移）・`unassigned_section.dart`（プロジェクト未定）・`progress_section.dart`（取りかかり中と、作業したAIの名指しの行）・`due_load_section.dart`（期日が重なる日。ホーム・次の一手・週次レビューの「期日」の段）、画面をまたいで使う部品（見出し・確認・ページ送りなど）は`hub_common.dart`。
  - `lib/ui/app.dart`の`_HubShellState`（アプリの外枠: 画面の切り替え・サイドバー・ショートカット・設定）は、フィールド・`initState`・`dispose`・`build`と本文の領域（`_main`・`_welcome`・`_loadingView`）、画面の切り替え（`show`・`goTo`・`closeDetails`）、リスナーに渡すメソッド（`keepFocus`・`_announce`。拡張のメソッドを切り取ると毎回別の関数になり、`removeListener`で外せないため）、静的メンバー（`topRoute`・`primaryPages`など）だけを持つ。ほかは`lib/ui/shell/`の`part`ファイルの拡張に置く。`lifecycle.dart`（起動時の操作と同期の自動の読込）・`menus.dart`（キーボード・Macのメニューバーからの操作と「このアプリについて」）・`navigation.dart`（サイドバー・下のタブ・右下の「メモを追加」・メニューの件数）・`settings.dart`（設定の画面）。拡張から静的メンバーを使うときは`_HubShellState.`を付ける。拡張からは`setState`を呼べないので、描き直しが要る操作は`_HubShellState`に置く。設定の画面から開くダイアログ（ホーム画面ウィジェット・確認待ちの通知・期日の通知・読み込みにかかった時間）は`lib/ui/dialogs/settings_dialogs.dart`。
  - `lib/ui/dialogs/`: 入力・確認のダイアログ（1つのダイアログに1ファイル）。メモ入力の`capture_dialog.dart`は、`showCapture`・`CaptureDialog`と、`_CaptureDialogState`の状態の欄・静的メンバー（`_editTemplates`）・`initState`・`dispose`・`build`の骨組み・最初の状態に戻す`_initial`と、入力やアプリの状態の監視に渡すメソッド（`_schedulePersist`・`_scheduleRelated`・`_persistNow`。拡張のメソッドを切り取ると毎回別の関数になり外せないため）、拡張から描き直すための`_update`など小さなものだけを持ち、ほかは`lib/ui/dialogs/capture/`の`part`ファイルの拡張に置く。`attachments.dart`（添えるファイルと資料として保存）・`happened.dart`（出来事の日付）・`related.dart`（関係ありそうな過去の記録）・`templates.dart`（ひな形と種類）・`drafts.dart`（書きかけの復元・保存・破棄）・`submit.dart`（保存と「同じ操作を確認」）・`tags.dart`（本文に書きかけた #タグ の候補）・`form.dart`（buildから呼ぶ欄の組み立て。下のボタンは閉じるボタンと同じ処理かを`test/dialog_close_test.dart`が同じダイアログの中で見比べるので、buildに置く。描き直しの範囲を変えないよう、Widgetのクラスにはせずメソッドで返す）。拡張からは`setState`を呼べないので`_update`を通し、静的メンバーは`_CaptureDialogState.`を付けて使う。状態を足すときは`_CaptureDialogState`にフィールドを足す。日付の欄と繰り返しの札は、日付の画面と次の一手を追加する画面で共有する（`schedule_fields.dart`）。
  - 選んで深掘りの`lib/ui/guided_view.dart`は、`showGuided`・`GuidedPage`と、`_GuidedPageState`の状態の欄・`initState`・`dispose`・`build`と、監視に渡すメソッド（`_sync`・`_hubChanged`。拡張のメソッドを切り取ると毎回別の関数になり外せないため）、送る資料の組み立て（`_materialOf`・`_materialShown`）・確認（`_confirm`）、拡張から描き直すための`_update`だけを持ち、段ごとの組み立てと操作は`lib/ui/guided/`の`part`ファイルの拡張に置く。`setup.dart`（始める前の段と始める・破棄する）・`question.dart`（問答の段）・`summary.dart`（まとめの確認と保存）。設定（APIキー・上限・モデル・Effort）のダイアログと開く関数（`showGuidedSettings`）は`lib/ui/dialogs/guided_settings_dialog.dart`、画面と設定で共有する小さな文字（`guidedSmall`）と今月の利用の内訳（`usageLines`）は`lib/ui/guided/shared.dart`。
  - 確認待ちの`lib/ui/review_view.dart`は、`ReviewView`（一覧）・`ReviewDetail`と、`_ReviewDetailState`の状態の欄・`build`（詳細画面の組み立て）と、拡張から描き直すための`_update`だけを持ち、ほかは`lib/ui/review/`の`part`ファイルに置く。`row_labels.dart`（一覧の行と詳細に添える表示の関数と`adoptMeaning`）・`requests.dart`（採用・却下・適用停止の判断と方針の「まだ有効」の依頼。`_ReviewDetailState`の拡張）・`target_picker.dart`（方針の見直しの欄と使う場所の選択。同じく拡張）・`content.dart`（`ReviewContent`・`ReviewBody`）。読み込む側は今までどおり`review_view.dart`だけを`import`する。
  - 記録の画面の`lib/ui/record_view.dart`は、`RecordView`の入口（記録を開く`open`と、開いたことを最近開いたものに残す`build`）と、開いたときに1回だけ知らせる`_RecentVisit`だけを持ち、ほかは`lib/ui/record/`の`part`ファイルに置く。`scaffold.dart`（画面の骨組み: 見出し・本文の面・記録の種類ごとに並べる欄・出典）・`tags_corrections.dart`（#タグと訂正・続きを書くの欄）・`attachments_references.dart`（添えたファイルと資料棚の欄）・`retry_continuation.dart`（整理のやり直しと前のメモ・続きの欄）・`idea_panels.dart`（アイデアのいつかやる・しまう、似ているアイデアと束ねたアイデアの欄と、その依頼の関数`sendIdeaSomeday`・`sendIdeaClose`・`sendIdeaLink`）・`basket_toggle.dart`（文脈かごに入れる・外すボタン`BasketToggle`。一覧の行でも使う）。`basket_toggle.dart`のほかは`RecordView`の拡張（`extension _RecordScaffold on RecordView`など）で、拡張は`_`で始まるので、欄のメソッドはこのライブラリの外から呼べない。拡張の中では、修飾しない名前（`open`・`controller`・`record`や欄のメソッド）より、トップレベルと`record_view.dart`が読み込むライブラリの同じ名前の関数・変数が先に見つかり、型が合えば解析で示されないまま呼び先が変わるので、同じ名前をトップレベルに足さない。欄を足すときは、役目の近い`part`ファイル（なければ新しいファイル）に`RecordView`の拡張のメソッドとして書き、`scaffold.dart`の`_panels`に記録の種類の条件と一緒に並べる。`part`ファイルは`import`を持てないので、使うライブラリは`record_view.dart`で読み込む。読み込む側は今までどおり`views.dart`（または`record_view.dart`）を`import`する。
  - `lib/ui/labels.dart`（日時・状態の表示の文言）、`lib/ui/save_checks.dart`（保存前の秘密情報の確認と注意の枠）。
  - 1ファイルの目安は1,500行。`scripts/check_file_sizes.sh`（`scripts/verify.sh`とCIから呼ぶ）が超えたファイルを警告として示す（検証は止めない）。機能を足すときは、既存のファイルに追記し続けずに、画面・ダイアログ・機能ごとのファイルに分ける。
- `macos/Runner/VaultBridge.swift` / `android/app/src/main/kotlin/.../VaultBridge.kt`: 限定されたネイティブアクセス（MethodChannel）。`HomeScreen.kt`はAndroidのホーム画面ウィジェットとアイコン長押しのショートカット。`AttentionCheck.kt`はAndroidの確認待ちと期日の通知（数時間おきの確認の登録と、お知らせの種類ごとの通知の表示）。
- `vendor/context-hub`: 本体の公開commitをsubmoduleで固定。protocol検査とfixture生成に使う。
- `scripts/`: 検証（`verify.sh`）、ファイルの行数の確認（`check_file_sizes.sh`）、release生成（`build.sh`）、protocol検査とfixture生成のNodeスクリプト、MacのSwift snapshot検査（`test_macos_snapshot.py`）、両OSのアプリアイコンの書き出し（`generate_icons.mjs`。PNGの描画にPlaywrightのChromiumを使う）。

データ処理と保存の設計は[構成と制限](docs/architecture.md)、権限とデータ保全は[SECURITY.md](SECURITY.md)を参照してください。

## 開発環境

- Flutter 3.47.9 / Dart 3.13.7、Node 24 / npm、MacはXcode、AndroidはSDKとJDK 21。
- Nodeは上流protocolの開発時検証とアプリアイコンの書き出し（`scripts/generate_icons.mjs`）専用で、端末アプリには同梱しない。
- MacはプロジェクトでSwift Package Managerを有効にしている（`pubspec.yaml` の `enable-swift-package-manager`）。現行のMac依存にCocoaPodsは不要。Xcode 27.2のSDKが対応するmacOS 12以降・arm64を明示し、Intel用ビルドは対象外。FlutterやXcodeのグローバル設定は切り替えない。
- `FLUTTER_BIN`・`JAVA_HOME`・`DEVELOPER_DIR` はコマンド単位で指定する。スクリプトはXcode規約に自動同意せず、グローバルのXcode選択も変更しない。

## 基本検証

```sh
git submodule update --init
scripts/verify.sh
```

`scripts/verify.sh` は次を順に行います。

1. submoduleを取得し、`vendor/context-hub` が固定commitであることを確認する。
2. `npm ci --ignore-scripts` と `npm run build:protocol` で本体のcoreをビルドする。
3. `scripts/check_file_sizes.sh` で、`lib/` のDartファイルが目安の行数（1,500行）を超えていないかを確かめる（超えても警告だけ）。
4. `flutter pub get`、`flutter analyze --no-pub`、`flutter test --no-pub` を実行する。
5. Macでは `scripts/test_macos_snapshot.py` でSwiftのsnapshot検査を行う。

`flutter test` のprotocolテストは、Dartが保存したcapture・採用・却下（同じ対象を指すプロジェクト案をまとめた採用・却下と、先に届いた採用の後のまとめた依頼を本体が受け付ける場合・受け付けられない場合の記録を含む）・適用停止・プロジェクト作成・プロジェクト状態変更・プロジェクトの統合と取り消し・NOWを生成版に戻す依頼・完了報告・誤りとして外す報告・期日と見直す日の依頼・下書きの見送りと入力化・アイデアを束ねる・別の話にする依頼・今週の気づきへの反応と問いへの答え（meta付きのcapture）・人の登録・変更・外す依頼・本人が次の一手に足す行動（`kind: action`のcapture。AIの読み取りを引き取るものを含む）のREQを固定参照の本体（Node）へ渡し、受理・本文/出典一致・重複排除・方針と履歴の再同期を確認します。実モデルは使いません。

## 本体（submodule）とfixture

読取テストのfixture（`assets/*.json`、`test/fixtures/numeric-policy.json`、`test/fixtures/unassigned-and-proposals.json`、`test/fixtures/insights.json`）は本体の生成物です。`scripts/check_fixture_drift.mjs` が固定参照の本体で再生成した出力と比較します。日時・ULID・hash・所要時間（`elapsed_ms`）だけを置換し、記録の種類・frontmatter/JSONの値・本文の書式・期待値の差を検出します。`flutter test`（`test/fixture_drift_test.dart`、`scripts/verify.sh` も含む）から実行されます。fixtureに含まれない `Input/`・`90_system/intake/`・`90_system/associations/` は対象外で、書き込み側はprotocolテストが確認します。

本体のcommitを進めるときは、次をそろえて変更します。

1. `vendor/context-hub` を新しい本体commitへ更新する。
2. `scripts/verify.sh` の固定commit（`git -C vendor/context-hub rev-parse HEAD` との比較）を同じcommitへ更新する。
3. `flutter test` でfixtureとの差分が出た場合は、`node scripts/prepare_policy_fixtures.mjs`・`node scripts/prepare_numeric_policy_fixture.mjs`・`node scripts/prepare_inbox_fixture.mjs`・`node scripts/prepare_insights_fixture.mjs` で再生成し、Dart側の読取を合わせる。

本体のCI（`client-contract` ジョブ）は、このクライアントの既定ブランチを取得し、submoduleの代わりに本体の対象commitを置いてfixture比較とDartテストを実行します（`continue-on-error` で、失敗しても本体のPRは止めません）。本体の変更で失敗した場合は、本体のmerge後にこのリポジトリでfixtureの再生成と読取の更新を行います。

## 実機・実アプリのテスト

実Vaultをテストに使わないでください。結果は[検証状況](docs/verification.md)に、実施済みと未検証を分けて記載します。

- サンプルの実アプリ検査: `flutter test integration_test/app_test.dart -d <device>`
- 候補操作と方針: `integration_test/review_test.dart`・`integration_test/scoped_policy_test.dart`
- Android SAF: 専用の架空Vaultを用意し、`integration_test/saf_test.dart` の実行中にOSの選択画面で選ぶ。
- Mac bookmark: `integration_test/macos_bookmark_test.dart` を `--dart-define=MAC_TEST_PHASE=choose`、プロセス終了後に `--dart-define=MAC_TEST_PHASE=restore` の順で実行する。両方へ同じ `--dart-define=MAC_TEST_OPERATION=<UUID>` を渡し、OSの画面で同じ専用Vaultを選ぶ。専用Vaultには `90_system/mac-test-marker.json`（`{"purpose":"context-hub-native-bookmark-test"}`）、別の架空ファイルへの `00_inbox/outside-link.md` symlink、1MiB超の `00_inbox/oversized.md` を用意する。テストはマーカーを確認してからInputへ保存する。

## release成果物

- `scripts/build.sh [all|macos|android]` で `artifacts/` へ生成する。`artifacts/` はGit対象外。
- `make macos`・`make android` は上記スクリプトを呼び、`make verify` は基本検証を行う。Macはアプリに加えてZIPも生成する。`MACOS_BUILD_METHOD=project` ではFlutterの設定生成後、同じRelease設定でXcode projectをビルドする。
- Androidは `.local-signing/context-hub-test.jks` にcheckout専用の検証鍵を作り、APK v2で署名する。鍵はGitへ含めない（`.gitignore` 済み）。
- Macはad-hoc署名で、`codesign --verify --deep --strict` で成果物を確認する。増分ビルドで外側の署名sealが古く残る場合は、Flutterのbuild出力をcleanしてから再生成する。署名identityやグローバル設定を変更して回避しない。
- `make macos-signed` は実行時の環境変数`MACOS_SIGN_IDENTITY`で指定した証明書を使う。名義・Team ID・証明書hash・個人の絶対パスをコードや資料へ埋め込まない。frameworkから先に署名し、Release entitlementsとhardened runtimeを適用して検証する。タイムスタンプ取得失敗時は停止し、ローカル確認で省略するときだけ`MACOS_TIMESTAMP=none`を明示する。署名済み成果物には証明書の名義などが含まれる。
- Macの公証、Intel Mac、Play公開は未対応。
