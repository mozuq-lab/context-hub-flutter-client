import 'dart:async';

import 'package:flutter/foundation.dart';

import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../storage/vault_access.dart';
import '../storage/capture_service.dart';
import '../storage/draft_store.dart';
import '../storage/error_log.dart';
import '../storage/template_store.dart';
import '../storage/basket_store.dart';
import '../storage/recent_store.dart';
import '../storage/item_op_store.dart';
import '../storage/state_read_failures.dart';
import '../core/record_list.dart' show RecordBook;
import '../core/repository.dart';
import '../core/work_screen.dart';
import '../core/work_activation.dart';
import '../core/work_sync.dart';
import '../core/work_change.dart';
import '../core/appearance.dart';
import '../core/attention.dart';
import '../core/confirm_list.dart';
import '../core/home_widget.dart';
import '../core/item_ops.dart';
import '../core/load_timing.dart';
import '../core/snapshot_cache.dart';
import '../core/today.dart';
import '../core/capture_progress.dart';
import '../core/review_candidates.dart';
import '../core/intake_features.dart' show unassignedScope;
import '../storage/review_service.dart';
import '../core/people.dart';
import '../core/models.dart';
import '../core/preferences.dart';
import '../core/templates.dart';
import '../core/decision_checks.dart';
import '../core/decisions.dart';
import '../core/memo_splits.dart';
import '../core/periods.dart';
import '../core/reflection.dart';

import 'dart:math' show Random, min;

import '../core/parser.dart' show clip, parseMarkdown, projectIdPattern;
import '../core/secrets.dart' show SecretPolicy, privacyPatternsPath;
import '../ai/guided_services.dart';
import '../app_version.dart';
import '../remote/remote_vault_access.dart' show RemoteVault;

part 'controller/preferences.dart';
part 'controller/home_state.dart';
part 'controller/context_basket.dart';
part 'controller/capture.dart';
part 'controller/review_requests.dart';
part 'controller/project_requests.dart';
part 'controller/item_requests.dart';
part 'controller/answers.dart';
part 'controller/item_marks.dart';
part 'controller/item_ops.dart';
part 'controller/item_mark_requests.dart';
part 'controller/day_week.dart';
part 'controller/other_requests.dart';
part 'controller/seen.dart';
part 'controller/recent.dart';
part 'controller/snapshot_cache.dart';
part 'controller/work.dart';
part 'controller/work_switch.dart';
part 'controller/excerpts_metrics.dart';
part 'controller/concerns.dart';
part 'controller/goals.dart';

/// 行動をまとめて追加した結果。[saved]は保存できた件数、[total]は頼んだ件数。
/// [last]は、最後に結果の分かった依頼。すべて保存できたときは最後の依頼、保存を確認できずに止まったときはその依頼、
/// 途中の失敗で止まったときは、その前に保存できた最後の依頼。[error]は、途中の失敗で止まったときの理由（それ以外はnull）。
typedef ActionBatch = ({
  int saved,
  int total,
  CaptureResult last,
  Object? error,
});

class ReviewConfirmation {
  ReviewConfirmation(
    this.candidate,
    this.shown,
    this.identity,
    this.epoch, {
    this.target,
    this.retiring = false,
    this.covers = const [],
  });
  final ReviewCandidate candidate;

  /// 確認の画面に見せた候補の中身（[ReviewRepository.shownAs]）。
  final String shown;
  final String identity;
  final int epoch;
  final AdoptionTarget? target;
  final bool retiring;

  /// 同じ対象を指す案として、同じ判断にまとめるプロジェクト案。確認の画面で内容を示す。
  final List<ReviewCandidate> covers;
}

/// まとめて判断した（方針にした・外した・「やらない」にした・元に戻した）結果。送りながら数える。[K]は、1件を指すもの
/// （候補のIDなど）。
class BulkResult<K> {
  /// 依頼を保存した件数。
  int saved = 0;

  /// 確認の後に内容や状況が変わっていて、依頼しなかった件数。
  int changed = 0;

  /// 変わってはいないが、ほかの理由で依頼しなかった件数（理由 → 件数）。
  final held = <String, int>{};

  /// 保存できなかった件数（理由 → 件数。ほかの依頼は続けている）。
  final failures = <String, int>{};

  /// 保存できたか確かめられなかった件数。0でなければ、そこで止めている。
  int unsure = 0;

  /// 途中で止めたために、まだ依頼していない件数。
  int left = 0;

  /// 1件ごとの、保存した依頼（送った順。1つの依頼にまとめたものは、同じ依頼を指す）。方針にした候補に添えて外した、
  /// ほぼ同じ候補の分も含む。
  final sent = <K, CaptureResult>{};

  /// 依頼しなかった件数。
  int get skipped => held.values.fold(changed, (n, held) => n + held);

  /// 保存できなかった件数。
  int get failed => failures.values.fold(0, (n, failed) => n + failed);

  static void _count(Map<String, int> into, String why, int count) =>
      into.update(why, (n) => n + count, ifAbsent: () => count);

  void _hold(String why) => _count(held, why, 1);

  void _fail(Object error, [int count = 1]) =>
      _count(failures, HubController.message(error), count);

  /// 続けて送った分の結果[more]を足す。
  void _add(BulkResult<K> more) {
    sent.addAll(more.sent);
    saved += more.saved;
    changed += more.changed;
    unsure += more.unsure;
    left += more.left;
    more.held.forEach((why, count) => _count(held, why, count));
    more.failures.forEach((why, count) => _count(failures, why, count));
  }

  /// 保存した依頼（まとめて取り消すときに使う）。
  List<CaptureResult> get requests => [
    ...{...sent.values},
  ];
}

/// 確認待ちの候補を、まとめて判断した結果。
typedef BulkReviewResult = BulkResult<String>;

/// 既読判定に使うNOWの1行。hashは欄と本文（出典・訂正の注記を除く）から作る。
/// textは外れた項目の表示用で、記録の容量を抑えるため短く切り、容量を超えると空にする。
class SeenItem {
  const SeenItem(this.section, this.hash, this.text);
  final String section, hash, text;
  String get id => '$section/$hash';

  static final _link = RegExp(r' ?\[IN-[0-9A-HJKMNP-TV-Z]{26}\]\(');

  /// 本体が行の頭に付ける、区分の語。
  static final _label = RegExp(
    r'^(?:分類候補task・要確認|AI提案|提案・判断待ち|提案|未確認|未解決|過去の報告との差異（矛盾・時点差は未確認）|本人が追加した問い|本人が追加): ',
  );

  /// 画面に出す文。欄の名前と一緒に出すので、区分の語は重ねない。
  String get shown => text.replaceFirst(_label, '');

  /// 出典のない行（「不明」「残っている次の一手はありません」などの定型文）はnull。
  static SeenItem? of(String section, NowEntry entry) {
    final match = _link.firstMatch(entry.raw);
    if (match == null || entry.references.isEmpty) return null;
    final body = entry.raw.substring(0, match.start).trim();
    return SeenItem(
      section,
      digest('$section\u001f$body').substring(0, 16),
      clip(body, 60),
    );
  }
}

class ProjectChanges {
  const ProjectChanges({required this.added, required this.removed});
  final List<SeenItem> added, removed;
  bool get isEmpty => added.isEmpty && removed.isEmpty;
}

class HubController extends ChangeNotifier {
  HubController(
    this.access, {
    required this.sampleLoader,
    GuidedServices? guided,
    this.autoReloadInterval,
    this.snapshotCacheDelay = const Duration(seconds: 2),
    ErrorLog? errorLog,
  }) : guidedServices = guided ?? GuidedServices.native(),
       errorLog = errorLog ?? ErrorLog(access, version: appVersion) {
    remote?.status.addListener(_remoteChanged);
  }
  final VaultAccess access;

  /// Mac miniの窓口につなぐ端末（iPad）なら、その操作。Vaultのフォルダーを開く端末ではnull。
  RemoteVault? get remote => switch (access) {
    final RemoteVault remote => remote,
    _ => null,
  };
  void _remoteChanged() {
    if (!_disposed) _notifyListeners();
  }

  /// 最後にVaultの記録を確かめられた時刻。窓口につなぐ端末では、つながって受け取れた時刻。
  DateTime? get confirmedAt =>
      remote == null ? lastCheckedAt : remote!.status.value.contactAt;
  final Future<Map<String, String>> Function() sampleLoader;

  /// 「AIと考える」が使うClaude APIとAPIキーの保管場所。使うときだけ呼ぶ。
  final GuidedServices guidedServices;

  /// 想定外のエラーの記録（端末内のみ）。残すのは`main`が`captureErrors`をつないだときだけ。
  final ErrorLog errorLog;
  VaultLocation? location;
  WorkState? _work;
  WorkActivation? _activation;
  bool _workSwitching = false, _workReady = false, _workApproved = false;
  Future<void> _switchQueue = Future.value();
  Future<void> _workQueue = Future.value();
  HubRepository? _repository;
  HubRepository? get repository => _repository;

  /// 読み直した記録にも、この端末のピン留めの並びを渡す。
  set repository(HubRepository? value) {
    _repository = value;
    _applyPins();
    _syncRecordBook();
  }

  // 検索でも端末で確認した本人の一覧を使う。一式が届いていないときは旧項目に戻さない。
  void _syncRecordBook() {
    if (_repository case final repo?) {
      RecordBook.useWork(repo, workSwitching ? work.view : null);
    }
  }

  ReviewRepository? get review => repository?.review;
  final Map<String, String> _reviewOperations = {};
  bool loading = false, saving = false;

  /// 書き直しの続き（前の依頼の取り下げ）を止めている数（[holdRewrites]）。
  int _rewriteHolds = 0;

  /// 書き直した後に端末から消せなかった、受け付けられなかった依頼。読み込みのたびには試さない。
  final _unretired = <String>{};

  /// 本人の操作で保存した依頼を受け取る先（[collectSaved]）。
  final List<List<CaptureResult>> _collecting = [];
  bool _composing = false;

  /// 入力フォーム・確認を開いているか。閉じたときに、待たせていた知らせ（保存したメモの受付・整理）を出せるよう通知する。
  bool get composing => _composing;
  set composing(bool value) {
    if (_composing == value) return;
    _composing = value;
    // フォームを閉じる処理の途中（画面の組み立て中のこともある）で通知しないよう、少し後にする。
    if (!value && _notices.isNotEmpty) {
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
    }
  }

  String? error, captureWarning;
  List<CaptureResult> pending = [];

  /// この端末のjournalがある依頼（受付IDから操作IDへ）。取り下げを出す依頼を決めるのに使う。
  Map<String, String> ownRequests = const {};

  /// このVaultでこの端末が取り下げた依頼（古い順）。
  List<WithdrawnRequest> withdrawnRequests = const [];
  int _epoch = 0;

  /// 再読込の世代（[reload]ごとに進める）。
  int _reloads = 0;
  bool _disposed = false;
  void _changed() {
    if (!_disposed) {
      // 確認のための読み直しなどで記録が入れ替わったら、もう出た判断待ちの記録も作り直す。
      if (_seenLoaded &&
          repository != null &&
          !identical(repository, _attentionFor) &&
          _syncAttention()) {
        _writeSettings().catchError((Object _) {});
      }
      // どの読み直しで記録が入れ替わっても、保存したメモの段階が進んだかを確かめる。
      if (repository != null && !identical(repository, _progressFor)) {
        _progressFor = repository;
        _syncProgress();
      }
      // 読み直して内容が入れ替わったら、端末に残す前回の内容も新しくする（残せる端末だけ）。
      final snapshot = repository?.snapshot;
      if (snapshot != null && !identical(snapshot, _keptFor)) {
        _keptFor = snapshot;
        _keepSnapshotLater(snapshot);
      }
      _syncHomeWidget();
      _syncDockBadge();
      _shownClock = _clock;
      notifyListeners();
    }
  }

  /// 拡張から聞き手へ知らせる（[notifyListeners]は拡張から呼べないため）。
  void _notifyListeners() => notifyListeners();

  // ---- プロジェクトのピン留めと並び順（端末ごと・Vaultごと。Vaultには書かない） ----
  // settings.jsonの`pins`に、Vaultのidentityごとのピン留めしたプロジェクトIDを、本人が決めた順に保存する。
  static const maxPins = 30;
  Map<String, dynamic> _pins = {};

  // ---- 好みを端末間でそろえる（ピン留めと並び順・ひな形・かごの上限・今日やること） ----
  // settings.jsonの`preferenceSync`に、この端末の名前（device）と、Vaultのidentityごとに
  // まとまりごとの「この端末が持っている版の日時」（times）、まだ送れていないまとまり（dirty）、
  // 最後に送った受付ID（sent。ほかの端末の版を取り込んだら消す）、送っている途中の操作（ops）を残す。Vaultごとに本人が有効にする。
  //
  // どちらが新しいかは、本体が記録した日時（受け付けた時刻より先の日時は丸められる）で決める。
  // - 本人の変更には、端末の時計と、知っている版の日時の1ミリ秒後の遅い方を付ける（時計の遅れた端末の変更が負けないように）。
  // - 自分が送った版がVaultに記録されたら、その日時（丸めた後）を持っている版の日時にする（時計の進んだ端末が、ほかの端末の後の変更を取りこぼさないように）。
  // - 選び直したのではない変更（今日やることの残りを外す・締める・行の名前が変わった）には、持っている版の1ミリ秒後を付ける（ほかの端末で選んだものに負けるように）。
  // - そろえ始めるときに送る今日やることには、いまの日時ではなく、本人が決めた日時を付ける（2台がそれぞれ始めても、後から決めたほうになるように。[_todayVersion]）。
  // - まとまりごとに別の受付ファイルで送る（1つが断られても、ほかのまとまりは届く）。
  Map<String, dynamic> _preferenceSync = {};
  Timer? _preferenceTimer;

  /// 送っている途中の好み。終わるとnull。
  Future<void>? _preferenceSending;

  /// 好みを送れなかったときに、次に試すまでの間隔。送れていればnull。
  Duration? _preferenceRetry;
  bool _todayReplaced = false;
  String? todayStorageProblem;

  /// 今日を締めたときに付けた、今日やることの版（`at`）と、その前の版・未送信の印。締めたことを送る前に取り消したら、前の版に戻す。
  ({String vault, DateTime? at, DateTime? before, bool unsent})? _closedToday;

  /// 送らなかった・送れなかったときの知らせ（ひな形の秘密情報らしい文字列など）。なければnull。
  String? preferenceNotice;

  // ---- 同期で届いた変更の自動の読込（端末ごと。Vaultには書かない） ----
  /// アプリを前面に出している間に、Vaultが変わっていないかを確かめる間隔。nullなら確かめない（テストの既定）。
  /// 前面に戻ったときの確認は、この値に関わらず[autoReload]が有効なら行う。
  final Duration? autoReloadInterval;

  /// 同期で届いた変更を自動で読み込むか。settings.jsonの`autoReload`（既定は有効）。
  bool autoReload = true;

  /// 次の一手の完了と、定例の今回の完了・見送りの前に確認の画面を出すか。settings.jsonの`confirmComplete`（既定は出さない）。
  bool confirmComplete = false;

  /// 明るさと、自分の文の書体。settings.jsonの`look`（既定は端末に合わせる・明朝）。
  /// アプリの土台（MaterialApp）だけが組み立て直すよう、ほかの変化とは分けて知らせる。
  final appearance = ValueNotifier(const HubAppearance());

  /// 取り消そうとしたが、Mac miniが既に受け取っていて、反映を待っている答え（送った依頼のIDと、何についての答えか。最後の1つだけ）。
  /// 反映されたら「元に戻す」を案内する。アプリを開いている間だけ覚える。
  ({List<String> requests, String about})? _reversalOffer;

  /// 未解決に足して、反映を待っている問い（最後の1件だけ）。載ったら「選択肢を並べる」を案内する。アプリを開いている間だけ覚える。
  ({String projectId, String requestId})? _optionsOffer;

  /// 自動の読込を実行中か。前の読込が終わるまで次を始めない（大きなVaultで読み続けないように）。
  bool _quietRunning = false;

  /// 最後にVaultが変わっていないかを確かめた（または読み込んだ）時刻。前面に戻ったときの間引きに使う。
  DateTime? lastCheckedAt;

  // ---- 読込にかかった時間（アプリを開いている間だけ。端末にもVaultにも保存しない） ----
  /// アプリを開いて最初の読込、いちばん最近の読込、いちばん最近の確認の読み直し（保存・コピー・破棄の前にVault全体を読む）。
  /// 開いているVaultの記録だけを持つ（Vaultを選び直したら消す）。
  /// 設定の「読み込みにかかった時間」に出し、遅いときにどこで時間がかかっているかを端末で確かめられるようにする。
  LoadTiming? startupLoad, lastLoad, lastFullRead;

  /// 端末に残した保存先を確かめている（起動してから、読み込むVaultがあるかが分かるまで）。
  bool restoring = false;

  // ---- 前回読んだ内容を端末に残す（Androidだけ。アプリのキャッシュ領域に置き、Vaultには書かない） ----
  /// 前回読んだ内容を端末に残し、次に開いたときに変わったファイルだけを読むか。settings.jsonの`keepSnapshot`（既定は有効）。
  bool keepSnapshot = true;

  /// 内容が入れ替わってから端末に残すまでの待ち時間（続けて読み直したときに1回にまとめ、読込の直後の画面を止めない）。
  final Duration snapshotCacheDelay;
  Timer? _snapshotCacheTimer;

  /// 端末に残すかを最後に確かめたsnapshot。
  VaultSnapshot? _keptFor;

  /// 端末に残してある内容のstamp。残していない・分からないときはnull。
  Map<String, String>? _keptStamps;

  /// 端末に残した内容を消すたびに進める。消す前に始めた書き込みの結果を、消した後に使わないため。
  int _keptEpoch = 0;

  /// 端末に残す・消す処理の並び（重ねて書かない）。
  Future<void> _snapshotCacheWork = Future.value();

  /// 一度だけ出す知らせのうち、もう閉じたもの（[nextIntro]など）。settings.jsonの`readNotes`。
  Set<String> readNotes = {};

  /// 「AIが拾っただけの行は、やることの候補に分けた」という知らせ。
  static const nextIntro = 'next-candidates';

  /// 「今日やることを、ほかの端末とそろえられる」という知らせ。
  static const todaySyncIntro = 'today-sync';

  // ---- この端末から保存したメモの進み具合（アプリを開いている間だけ。どこにも保存しない） ----
  final Map<String, CaptureStage> _tracked = {};

  /// 反映待ちの間に書き直したメモの、前の依頼と、書き直した後の依頼（[currentRequest]）。アプリを開いている間だけ覚えておく。
  final Map<String, String> _rewrittenAs = {};

  /// 段階を確かめた記録。記録が入れ替わったら確かめ直す。
  HubRepository? _progressFor;
  final List<CaptureNotice> _notices = [];

  // ---- 今日やること（端末ごと・Vaultごと。Vaultには書かない） ----
  Map<String, dynamic> _today = {};

  // ---- Androidのホーム画面ウィジェット（端末の表示だけ。Vaultには書かない） ----
  /// 表示設定はVaultごとに持つ。サンプルや別のVaultで選んだ設定を、ほかのVaultへ持ち込まない。
  Map<String, dynamic> _homeWidgets = {};
  String? _homeWidgetSent;
  bool _homeWidgetEverSent = false;

  // ---- 端末の通知（端末ごと。Vaultには書かない） ----
  /// アプリを開いている間に出た判断待ちの記録（もう通知しなくてよいもの）。
  AttentionState _attention = const AttentionState();

  /// アプリを閉じている間の「確認することが増えた」の通知を使う設定（Androidだけ）。
  bool attentionNotify = false;

  /// 設定は有効だが、端末で通知が許可されていない（起動時に確かめた結果）。
  bool attentionNotifyBlocked = false;

  /// アプリを閉じている間の期日の通知を使う設定（Androidだけ）。[attentionNotify]とは別に切り替える。
  bool dueNotify = false;

  /// 期日の通知の設定は有効だが、端末で通知が許可されていない（起動時に確かめた結果）。
  bool dueNotifyBlocked = false;

  /// 記録の画面でタグを押した回数と、押したタグ（比べる形）。外枠は回数が増えたら、タグを受け取り（nullに戻して）、
  /// 「記録」をそのタグだけで絞って開く。
  int tagSearches = 0;
  String? tagSearch;

  /// 記録の本文の [[ ]] リンクからプロジェクト・人の画面を開いた回数と、開く画面（`project:ID`・`person:ID`）。
  /// 外枠は回数が増えたら詳細を閉じてその画面を開く。
  int pageRequests = 0;
  String? pageRequest;
  int? _dockBadgeSent;

  /// 最後に知らせたときの[_clock]。
  Object? _shownClock;
  bool _attentionScheduleChecked = false;

  /// [_attention]に反映した記録。記録が入れ替わったら反映し直す。
  HubRepository? _attentionFor;

  /// 文脈かご（端末内のみ）。
  late final BasketStore baskets = BasketStore(access);
  Basket basket = const Basket();

  /// [basket]を読み込んだVaultのidentity。読む前にかごを書き換えて、残したかごを消さないようにする。
  String? _basketFor;

  /// 最近開いたもの（端末内のみ・新しい順）。
  late final RecentStore recentStore = RecentStore(access);
  List<RecentEntry> recents = const [];

  /// [recents]を読み込んだVaultのidentity。読む前に書き換えて、残した履歴を消さないようにする。
  String? _recentsFor;

  /// 項目の「ほか」でよく使う操作（端末内のみ。項目や置き場の情報は持たないので、Vaultを切り替えても変えない）。
  late final ItemOpStore itemOpStore = ItemOpStore(access);
  ItemOpHabits itemOps = const ItemOpHabits();
  bool _itemOpsLoaded = false;

  /// 書きかけのメモ（端末内のみ）。
  late final DraftStore drafts = DraftStore(access);

  /// メモのひな形（端末内のみ）。
  late final TemplateStore templates = TemplateStore(access);

  /// 送れないまま画面がなくなった書きかけ（書いたVaultと、何を書いていたかごと。[keepWritten]）。端末のメモリにだけ持つ。
  final Map<(String?, String), Object> _written = {};

  // ---- 週次レビューの途中の進み具合（端末ごと・Vaultごと。Vaultには書かない） ----
  Map<String, dynamic> _weekly = {};

  // ---- 前回見てからの変化（端末ごと・Vaultごと。Vaultには書かない） ----
  Map<String, dynamic> _seen = {};
  bool _seenLoaded = false;

  /// 端末の設定ファイルを続けて読めないか（[StateReadFailures]）。
  final _settingsReadFailures = StateReadFailures();
  final Map<String, List<SeenItem>?> _visits = {};

  @override
  void dispose() {
    _disposed = true;
    remote?.status.removeListener(_remoteChanged);
    _preferenceTimer?.cancel();
    _snapshotCacheTimer?.cancel();
    errorLog.dispose();
    appearance.dispose();
    _epoch++;
    super.dispose();
  }

  void _maySwitch() {
    if (composing || saving) {
      throw StateError('入力フォームを閉じてからVaultを切り替えてください。');
    }
  }

  /// 入力や確認の画面を開いているか。画面の土台が渡す。
  bool Function()? dialogOpen;

  /// 保存した後の読み直しの途中のもの（[_settle]）。
  int _settling = 0;

  /// 保存を終えて、読み直す。
  Future<void> _settle() async {
    saving = false;
    _settling++;
    try {
      if (!_disposed) await reload();
    } finally {
      _settling--;
    }
    _changed();
  }

  /// 本人がVaultを切り替えられるか。
  ///
  /// 入力や確認の画面を開いている間と、保存した後の読み直しが終わるまでは断る。操作の続き（残りの依頼を送る・次の画面を開く・書いた文を
  /// 片付ける）は、読み直しが終わるとすぐに始まるので、それまで待てば、別のVaultの上で動くことがない。Vaultを選ぶ画面（Mac）を
  /// 出している間も、変えたばかりの好みを送るのを待つ間（[_sendBeforeLeaving]）も操作できるので、切り替える直前にも確かめる
  /// （[_leaveFor]）。[connecting]は、つなぐ画面からの切り替え（その画面のほかには、何も開けない）。
  void _mayLeave({bool connecting = false}) {
    _maySwitch();
    if (_settling > 0) {
      throw StateError('保存したものを読み直しています。終わってから、もう一度Vaultを切り替えてください。');
    }
    if (!connecting && (dialogOpen?.call() ?? false)) {
      throw StateError('開いている入力や確認を閉じてから、もう一度Vaultを切り替えてください。');
    }
  }

  Future<void> restore() async {
    final watch = Stopwatch()..start();
    restoring = true;
    try {
      final raw = await access.readState('settings.json');
      if (raw == null) {
        // 保存先がないのに残っている前回の内容は、持ち主のVaultが分からないので消す。
        unawaited(_forgetKeptSnapshot());
        return;
      }
      final value = jsonDecode(raw) as Map<String, dynamic>;
      // 残りの設定は読み込んだ後に読む（[_loadSeen]）。端末に残した前回の内容を使うかは、読み始める前に要る。
      keepSnapshot = value['keepSnapshot'] != false;
      // 見た目も、読み終わるのを待たずに合わせる（開いた直後に明るさが変わって見えないように）。
      appearance.value = HubAppearance.fromJson(value['look']);
      await activate(VaultLocation.fromJson(value), since: watch);
      // 端末の写しで先に画面を出したときは、続けてMac miniから受け取る。
      if (remote?.takeOpenedFromCopy() ?? false) unawaited(refreshQuietly());
    } catch (e) {
      error = message(e);
      _changed();
    } finally {
      // 保存先がなかったとき・読めなかったときも、確かめ終えたことを画面へ伝える。
      // 記録は変わっていないので、ウィジェットやドックの件数は送り直さない（Vaultを選ぶ前に空の内容を送らない）。
      if (restoring) {
        restoring = false;
        if (!_disposed) _notifyListeners();
      }
    }
  }

  /// 確認のためにVault全体を読み直す。かかった時間を残す（[lastFullRead]）。
  Future<VaultSnapshot> _readAll(VaultLocation target) async {
    final watch = Stopwatch()..start();
    final data = await access.readSnapshot(target);
    _inheritFullRead(data, null);
    // 読んでいる間にVaultを切り替えていたら、前のVaultの時間は残さない。
    if (location?.identity == target.identity) {
      lastFullRead = LoadTiming.of(data, watch.elapsedMilliseconds);
    }
    return data;
  }

  Future<void> useSample() async {
    _mayLeave();
    await _leaveFor(await access.sampleVault(await sampleLoader()));
  }

  Future<void> chooseVault() async {
    _mayLeave();
    final target = await access.pickVault();
    if (target != null) await _leaveFor(target);
  }

  /// 本人が選んだ[target]を開く。
  Future<void> _leaveFor(VaultLocation target) async {
    if (location?.identity != target.identity) await _sendBeforeLeaving();
    _mayLeave();
    await activate(target, sent: true);
  }

  /// Mac miniの窓口につなぎ、記録を受け取って開く。[token]が空なら、前に入れた合鍵を使う。
  Future<void> connectRemote(String url, String token) async {
    // つなぐと合鍵が替わるので、変えたばかりの好みは、その前に、いまつないでいる先へ送る。
    await _sendBeforeLeaving();
    _mayLeave(connecting: true);
    await activate(await remote!.connect(url, token), sent: true);
  }

  /// 変えたばかりの好みを、開いているVaultを離れる前に送る（離れると、次に開くまで、ほかの端末に届かない）。長くは待たせない。
  Future<void> _sendBeforeLeaving() async {
    if (_unsent(location?.identity).isEmpty) return;
    await flushPreferences().timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    );
  }

  Future<void> _pending(
    VaultLocation target,
    int epoch, [
    bool Function()? current,
  ]) async {
    bool still() => epoch == _epoch && (current?.call() ?? true);
    try {
      final service = CaptureService(access, target);
      final list = await _settlePreferences(service, await service.pending());
      if (still()) {
        pending = list;
        captureWarning = null;
      }
      // 取り下げの表示に使う。読めなくても保存は止めない（取り下げを出さないだけ）。
      try {
        final own = await service.journalRequests(),
            withdrawn = await service.withdrawn();
        if (still()) {
          ownRequests = own;
          withdrawnRequests = withdrawn;
        }
      } catch (_) {
        if (still()) {
          ownRequests = const {};
          withdrawnRequests = const [];
        }
        return;
      }
      // 付けられなかった印は、次の読み込みでもう一度試す。
      if (still()) {
        await _markOldRewrites(service, target).catchError((Object _) {});
      }
      if (still()) await _resumeRewrites(service, target, still);
    } catch (e) {
      if (still()) {
        captureWarning = message(e);
        pending = [];
      }
    }
  }

  /// [since]は、起動時の復元で始めた計測（[restore]）。起動して最初の読込の時間として残す。[sent]は、離れるVaultの好みを、呼ぶ側で
  /// もう送ったか。
  Future<void> activate(
    VaultLocation target, {
    Stopwatch? since,
    bool sent = false,
  }) async {
    _maySwitch();
    if (!sent && location?.identity != target.identity) {
      await _sendBeforeLeaving();
      _maySwitch();
    }
    final epoch = ++_epoch;
    final watch = since ?? (Stopwatch()..start());
    LoadTiming? timing;
    loading = true;
    // 読み込むVaultが決まったので、ここからは読込中として示す。
    restoring = false;
    error = null;
    repository = null;
    location = target;
    _work = null;
    _workSwitching = _workReady = _workApproved = false;
    _activation = null;
    pending = [];
    ownRequests = const {};
    withdrawnRequests = const [];
    captureWarning = null;
    // 好みの知らせは開いていたVaultのもの。切り替えたら持ち越さない。
    preferenceNotice = null;
    _preferenceRetry = null;
    _todayReplaced = false;
    todayStorageProblem = null;
    basket = const Basket();
    _basketFor = null;
    recents = const [];
    _recentsFor = null;
    // 前のVaultで保存したメモの知らせは、別のVaultで出さない。
    _tracked.clear();
    _rewrittenAs.clear();
    _notices.clear();
    _reversalOffer = null;
    _optionsOffer = null;
    // 読込にかかった時間も、開いているVaultのものだけを残す。
    startupLoad = null;
    lastLoad = null;
    lastFullRead = null;
    _changed();
    try {
      // 起動時は、端末に残した前回の内容があれば、変わっていないファイルを開かずに引き継ぐ。
      final begun = watch.elapsedMilliseconds;
      final tryKept = since != null && _keepsSnapshot(target);
      // 残した内容を使わないとき（本人がVaultを選び直した・残さない設定・架空サンプル）は、読み始める前に消す。
      // 前に開いていたVaultの内容や、前に消せなかった内容を端末に残さない。消せなくても読み込みは続ける。
      if (!tryKept && access.snapshotCacheSupported) {
        try {
          await _forgetKeptSnapshot();
        } catch (_) {}
      }
      final kept = tryKept ? await _keptSnapshot(target) : null;
      final asked = watch.elapsedMilliseconds;
      final VaultSnapshot data;
      try {
        data = kept == null
            ? await access.readSnapshot(target)
            : await access.refreshSnapshot(target, kept);
      } catch (_) {
        // Vaultを読めないとき（権限が外れた・フォルダーがなくなったなど）は、その内容の写しも端末に残さない。
        unawaited(_forgetKeptSnapshot());
        rethrow;
      }
      _inheritFullRead(data, kept);
      final read = watch.elapsedMilliseconds;
      if (epoch != _epoch) {
        return;
      }
      repository = HubRepository(data);
      timing = LoadTiming.of(
        data,
        read - asked,
        parseMs: watch.elapsedMilliseconds - read,
        leadMs: asked,
        keptMs: tryKept ? asked - begun : null,
        startup: since != null,
      );
      lastCheckedAt = DateTime.now();
      _visits.clear();
      await _ensureBasket(target);
      await _ensureRecents(target);
      if (epoch != _epoch) return;
      await _loadSeen();
      await _syncWorkSwitch(target);
      if (epoch != _epoch) return;
      _initializeSeen();
      _syncAttention();
      _syncToday();
      // 設定を書けなくても（端末の設定を読めない間も含む）、保存できていない操作の確認は飛ばさない。
      Object? settingsError;
      try {
        await _writeSettings();
      } catch (e) {
        settingsError = e;
      }
      if (settingsError == null) await _syncPreferences();
      await _pending(target, epoch);
      if (settingsError != null) throw settingsError;
    } catch (e) {
      if (epoch == _epoch) {
        error = message(e);
      }
    } finally {
      if (epoch == _epoch) {
        loading = false;
        if (timing != null) {
          lastLoad = timing.finished(watch.elapsedMilliseconds);
          if (since != null) startupLoad ??= lastLoad;
        }
        _changed();
      }
    }
  }

  Future<void> reload() async {
    final target = location;
    if (target == null) {
      return;
    }
    // Vaultの切替（_epoch）とは別に、再読込の世代を数える。後から始めた再読込があれば、
    // 先に始めた再読込の結果は使わない（遅れて終わった古い読取で新しい表示を上書きしない）。
    final epoch = _epoch, generation = ++_reloads;
    bool current() => epoch == _epoch && generation == _reloads;
    final previous = repository?.snapshot;
    final watch = Stopwatch()..start();
    LoadTiming? timing;
    loading = true;
    error = null;
    // 送れなくて間をあけている好みも、読み直したらすぐに送り直す。
    _preferenceRetry = null;
    _changed();
    try {
      // 表示の更新では、変わっていないファイルを読み直さない。
      final VaultSnapshot data;
      try {
        data = previous == null
            ? await access.readSnapshot(target)
            : await access.refreshSnapshot(target, previous);
      } catch (_) {
        // 本人が読み直してVaultを読めなかったときも、その内容の写しを端末に残さない。
        if (current()) unawaited(_forgetKeptSnapshot());
        rethrow;
      }
      _inheritFullRead(data, previous);
      final read = watch.elapsedMilliseconds;
      if (!current()) return;
      repository = HubRepository(data);
      timing = LoadTiming.of(
        data,
        read,
        parseMs: watch.elapsedMilliseconds - read,
      );
      lastCheckedAt = DateTime.now();
      // Vaultを開くのに失敗した後の再読込でも、残したかごを読んでから使う（空のかごで上書きしない）。
      await _ensureBasket(target);
      await _ensureRecents(target);
      // Vaultを開くのに失敗した後の再読込でも、残した設定（既読・ピン留め・ウィジェット・判断待ち）を読んでから書く（空の設定で上書きしない）。
      await _loadSeen();
      if (!current()) return;
      await _syncWorkSwitch(target);
      if (!current()) return;
      final seen = _initializeSeen(),
          attended = _syncAttention(),
          rolled = _syncToday();
      if (seen || attended || rolled) {
        try {
          await _writeSettings();
        } catch (_) {
          // 既読の記録に失敗しても閲覧は続ける。
        }
      }
      if (current()) await _syncPreferences();
      await _pending(target, epoch, current);
    } catch (e) {
      if (current()) {
        error = message(e);
        _pauseWork();
      }
    } finally {
      if (current()) {
        loading = false;
        if (timing != null) {
          lastLoad = timing.finished(watch.elapsedMilliseconds);
        }
        _changed();
      }
    }
  }

  /// 前の読み込みに失敗したままなら、送る・コピーする前に、もう一度だけ読む（読めるようになっていれば、そのまま続けられる）。
  Future<void> _readAgain() async {
    final epoch = _epoch;
    if (repository != null && !loading && !saving) await reload();
    if (epoch != _epoch) throw StateError('Vaultが切り替わりました。');
  }

  /// コピーする内容が変わったかを見分ける、Vaultの内容の指紋。アプリが自動で送る、好みをそろえる依頼のファイルは除く（コピーする内容に
  /// 関わらず、今日やることを選んだ後のコピーなどを、変更があったとして断らないため）。
  static String _copyFingerprint(VaultSnapshot vault) => VaultSnapshot({
    for (final MapEntry(key: path, value: raw) in vault.files.entries)
      if (!_sharesPreferences(path, raw)) path: raw,
  }).fingerprint;

  static bool _sharesPreferences(String path, String raw) {
    if (!path.startsWith('Input/REQ-') || !raw.contains('client-preferences')) {
      return false;
    }
    try {
      final request = parseMarkdown(raw);
      return request.meta['operation'] == 'client-preferences' &&
          preferenceSharingOf(request.body) != null;
    } catch (_) {
      return false;
    }
  }

  /// コピーの直前に読み直し、表示中の内容と同じで、確認の間にも変わっていないVaultを返す。
  /// 変わっていれば表示を更新して止める（内容を確かめてからもう一度コピーしてもらう）。
  Future<HubRepository> _verifiedRepository() async {
    if (error != null) await _readAgain();
    final target = location, old = repository;
    final epoch = _epoch;
    if (target == null || old == null || loading || error != null) {
      throw StateError(error ?? '先にVaultを読み直してください。');
    }
    final fresh = await _readAll(target);
    if (epoch != _epoch || _disposed) {
      throw StateError('Vaultが切り替わりました。');
    }
    final parsed = HubRepository(fresh);
    repository = parsed;
    _changed();
    if (_copyFingerprint(old.snapshot) != _copyFingerprint(fresh)) {
      throw StateError('Vaultに変更がありました。表示を更新したので、内容を確認してからコピーしてください。');
    }
    // 列挙後に届いた採用・停止を、別の走査でもう一度照合する。
    final confirmed = await _readAll(target);
    if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
    // 読取の注意の有無は、読み直した内容（parsed）でコピーする資料ごとに判断する。
    // 確認の走査で注意が変わったときは、判断の前提が変わったので止める。
    if (!confirmed.recognized ||
        confirmed.warnings.join('\n') != fresh.warnings.join('\n') ||
        _copyFingerprint(fresh) != _copyFingerprint(confirmed)) {
      repository = HubRepository(confirmed);
      _changed();
      throw StateError('コピーを確かめている間に、同期された記録が変わりました。内容を確かめてから、もう一度コピーしてください。');
    }
    // つながらない間は端末の写しを2回読んだだけなので、確かめたことにしない。
    if (target.handle != 'sample' && remote?.status.value.problem != null) {
      throw StateError('Mac miniとやり取りできないため、最新の記録かを確かめられません。つながってから、もう一度コピーしてください。');
    }
    return parsed;
  }

  String? resolveLink(String sourcePath, String href) {
    try {
      final uri = Uri.parse(href);
      if (uri.hasScheme ||
          uri.hasAuthority ||
          uri.path.startsWith('/') ||
          uri.path.contains('\\')) {
        return null;
      }
      final path = p.posix.normalize(
        p.posix.join(p.posix.dirname(sourcePath), uri.path),
      );
      return repository?.records.values
          .where((r) => r.path == path)
          .firstOrNull
          ?.id;
    } catch (_) {
      return null;
    }
  }

  static String message(Object e) => e is WithdrawUnsureError
      ? message(e.cause)
      : e is StateError
      ? e.message.toString()
      : e is FormatException
      ? e.message
      : 'アクセスに失敗しました。保存先と権限を確認してください。';

  /// 統合済みのプロジェクトと、統合・取り消しの反映を待っているプロジェクトへの定義の変更を止める。
  static void _refuseMerged(HubRepository parsed, HubProject project) {
    if (parsed.projectMergeRequestIdFor(project.id) != null) {
      throw StateError('統合の依頼が反映されるまで待ってから依頼してください。');
    }
    final target = project.mergeTarget;
    if (target != null) {
      throw StateError(
        'このプロジェクトは「${parsed.projects[target]?.title ?? target}」に統合済みです。統合先で操作してください。',
      );
    }
  }

  /// 再開を考える日を付けた・外す依頼を、対応する本体にだけ、選べる範囲の日で送る。[on]がnullなら日を外す。
  static void _checkResume(HubRepository parsed, String? on, String today) {
    final limits = parsed.intakeFeatures.resumeLimits;
    if (!parsed.intakeFeatures.projectResume || limits == null) {
      throw StateError('Mac miniの本体が「また始めるかを考える日」に対応していません。本体を更新してください。');
    }
    if (on != null && !projectResumeDateAllowed(on, today, limits.maxDays)) {
      throw StateError('また始めるかを考える日は、明日から${limits.maxDays}日以内の日にしてください。');
    }
  }

  /// 新しいプロジェクトの最初の次の一手として引き継ぐ依頼をした行には、反映されるまで、ほかの依頼を重ねない
  /// （作成が反映されると行は元の一覧から外れ、後から届いた依頼を本体が断るため）。
  static NowItemRef? _refuseTaken(HubRepository parsed, NowItemRef? item) {
    if (item != null && parsed.projectCreationTaking(item) != null) {
      throw StateError('この行は、新しいプロジェクトの次の一手にする依頼をしています。反映されるまで待ってください。');
    }
    return item;
  }

  /// 先に済ませることを付けられる項目（プロジェクトの、片付いていない次の一手・未解決）を、選べる先の項目と一緒に返す。
  /// 先の項目は、進行中・休止中のプロジェクトの片付いていない項目と、プロジェクト未定の本人の行動。
  /// [item]自身と、[item]を（ほかの項目を通して）待っている項目は選べない（互いに待つと、どちらも動けなくなる）。
  static List<(String scope, NowItemRef item)> prerequisiteChoices(
    HubRepository repo,
    String projectId,
    NowItemRef item,
  ) {
    final waiting = waitersOf(repo, item.key);
    return [
      for (final p in repo.orderedProjects)
        if (!p.merged && p.nowItemsGeneratedAt != null)
          for (final i in p.nowItems)
            if (!i.resolved && i.key != item.key && !waiting.contains(i.key))
              (p.id, i),
      if (repo.intakeFeatures.unassignedActions)
        for (final i in repo.unassignedItems)
          if (i.action && !i.resolved && !waiting.contains(i.key))
            (unassignedScope, i),
    ];
  }

  /// [itemKey]を（ほかの項目を通して）先に済ませることとして待っている項目のキー。
  static Set<String> waitersOf(HubRepository repo, String itemKey) {
    final all = [
      for (final p in repo.projects.values) ...p.nowItems,
      ...repo.unassignedItems,
    ];
    final found = <String>{}, queue = [itemKey];
    while (queue.isNotEmpty) {
      final key = queue.removeLast();
      for (final i in all) {
        final after = i.after;
        if (after == null || i.resolved || found.contains(i.key)) continue;
        if (after.items.any(
          (a) => (repo.findPrerequisite(a)?.key ?? a.itemKey) == key,
        )) {
          found.add(i.key);
          queue.add(i.key);
        }
      }
    }
    return found;
  }

  static List<SeenItem> seenItemsOf(HubProject project) => [
    for (final section in ['current', 'next', 'open'])
      for (final entry in project.sections[section]!)
        // 本人が書いた現在地は、読んで確かめる変化に数えない。
        if (!entry.own) ?SeenItem.of(section, entry),
  ];
}

/// 反映待ちのメモを書き直せず、書き直した依頼を消した（消せたか、まだ確かめられないこともある）。その操作IDはもう使えないので、
/// フォームは新しい操作IDで送り直す。
class RewriteDropped extends StateError {
  RewriteDropped(super.message);
}

/// 前に保存した書き直し（[requestId]）が残っていて、いま送ろうとした文とは違う。フォームは、その依頼を編集の対象にする。
class RewriteAlreadySaved extends StateError {
  RewriteAlreadySaved(this.requestId) : super('途中まで書いた文が、先に保存されています。');
  final String requestId;
}

/// 訂正を書いている間に、同じメモへ新しい訂正が届いた。書いている面は、直した文を残したまま、いまの文を編集の対象にする。
class CorrectionTargetChanged extends StateError {
  CorrectionTargetChanged()
    : super('このメモには、別の編集が届いています。いまの文を確かめてから、編集し直してください。');
}
