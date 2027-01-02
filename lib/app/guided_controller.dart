import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../ai/claude_client.dart';
import '../ai/guided_services.dart';
import '../core/guided.dart';
import '../core/option_ideas.dart';
import '../core/repository.dart';
import '../core/secrets.dart';
import '../storage/capture_service.dart';
import '../storage/guided_store.dart';
import '../storage/secret_store.dart';
import 'controller.dart';

/// AIへ送るVaultの資料。[label]はproject・vault・none、[reason]は資料を作れなかった理由。
class GuidedContext {
  const GuidedContext(this.text, this.label) : reason = null;
  const GuidedContext.none([this.reason]) : text = '', label = 'none';
  final String text, label;
  final String? reason;

  /// 従来の資料の出力時刻だけは、作り直すたびに変わる。方針や本文の変更は無視しない。
  bool matches(String saved) {
    final time = RegExp(
      r'\n\n出力時点: \d{4}-\d\d-\d\d \d\d:\d\d JST\n以下は出典付き資料です。',
    );
    String words(String value) => value.replaceFirst(time, '\n');
    return words(text) == words(saved);
  }
}

enum GuidedPhase { setup, question, summary }

/// 「AIと考える」の進行。問いとまとめはClaude APIで作り、保存は本人の確認後にInputへ行う。
///
/// 途中の状態は端末の`guided.json`に残し、閉じても続きから再開できる。
/// 画面ごとに作り、閉じたら[dispose]で実行中の依頼を打ち切る。
class GuidedController extends ChangeNotifier {
  GuidedController(this.hub)
    : services = hub.guidedServices,
      store = GuidedStore(hub.access);
  final HubController hub;
  final GuidedServices services;
  final GuidedStore store;

  /// 端末の状態。読み込むまでnull。
  GuidedState? state;

  /// 進行中の深掘り。始める前はnull。
  GuidedSession? active;

  /// 再開できる前回の深掘り（同じVaultのもの）。
  GuidedSession? resumable;

  /// 別のVaultで始めた深掘りが残っているか。新しく始めると破棄する。
  bool otherVault = false;
  GuidedPhase phase = GuidedPhase.setup;
  bool busy = false, saving = false;

  /// 画面を開いている間だけ持つAPIキー。Macのキーチェーンの確認を問いのたびに出さないよう、
  /// 読むのは開いたとき・読み出し直すとき・登録したときだけにする。
  String? _key;

  /// APIキーを読み出せなかった理由（アクセスの拒否・保管場所の故障）。キーがないだけならnull。
  String? keyProblem;
  bool get hasKey => _key != null;

  /// 途中の状態を端末に残せなかったか（大きすぎる・書込失敗）。
  bool persistFailed = false;

  /// 保存結果が不明な操作を、一度でも確認したか。確認するまでは破棄できない。
  bool confirmedOnce = false;
  String? error;
  CaptureResult? result;
  int _epoch = 0;
  bool _disposed = false;
  Timer? _debounce;

  bool get ready => state != null;

  /// 保存を試みた後か。結果が分かるまで、本文を変えず同じ操作IDで確認だけを行う。
  bool get locked => active?.operationId != null;

  /// 別のVaultの深掘りに、保存結果を確かめていない操作が残っているか。
  /// 本人が破棄を選ぶまで、新しく始めない（同じ内容を別の操作で保存し直さないため）。
  bool get otherVaultLocked =>
      otherVault && state?.session?.operationId != null;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _key = null;
    if (busy) {
      _epoch++;
      services.model.abort();
    }
    final pending = _debounce?.isActive == true;
    _debounce?.cancel();
    if (pending && state != null) store.write(state!);
    super.dispose();
  }

  /// 案を出すときは、途中の深掘りを再開・破棄せずそのまま残す。
  Future<void> load({bool forIdeas = false}) async {
    final loaded = await store.read(services.clock());
    await _loadKey();
    if (_disposed) return;
    if (forIdeas) {
      state = loaded;
      _changed();
      return;
    }
    final stored = loaded.session;
    var dirty = false;
    if (stored != null && stored.vault == hub.location?.identity) {
      final op = stored.operationId;
      final saved = op == null ? null : await hub.operationState(op);
      if (saved == 'saved') {
        loaded.session = null;
        dirty = true;
      } else {
        // 書き込む前に止まった保存（journalなし）は、内容を直して保存し直せる。
        if (op != null && saved == null) {
          stored.operationId = null;
          dirty = true;
        }
        resumable = stored;
      }
    } else if (stored != null) {
      otherVault = true;
    }
    if (_disposed) return;
    state = loaded;
    if (dirty) await _persist();
    // 保存結果が不明な深掘りは、確認画面へ直接戻す（新しく始めて同じ内容を送り直さないため）。
    if (resumable?.operationId != null) {
      resume();
    } else {
      _changed();
    }
  }

  Future<void> _loadKey() async {
    try {
      final value = await services.secrets.read();
      _key = value == null || value.isEmpty ? null : value;
      keyProblem = null;
    } catch (_) {
      _key = null;
      keyProblem = 'この端末の保管場所からAPIキーを読み出せませんでした。Macでキーチェーンの確認が出たときは「常に許可」を選んでください。「もう一度読み出す」で試し直すか、AIの設定で登録し直せます。';
    }
  }

  /// APIキーを読み出し直す（キーチェーンのアクセスを拒否した後など）。
  Future<void> reloadKey() async {
    if (busy) return;
    await _loadKey();
    _changed();
  }

  /// 伏せ字の規則（本体の設定で追加した規則を含む）。確かめられなければ[SecretPolicy.problem]を持ち、
  /// その間はClaude APIを呼ばない（追加規則で伏せるはずの内容を送らないため）。
  SecretPolicy get secretPolicy =>
      hub.repository?.secretPolicy ??
      SecretPolicy.unavailable('Vaultを読み込めていません');

  String? _title(GuidedSession s) => s.project == null || hub.workSwitching
      ? null
      : hub.repository?.projects[s.project]?.title;

  /// プロジェクト（nullならVault全体）の資料。始める前に本人へ見せ、そのまま送る。
  GuidedContext buildContext(String? project) {
    final repo = hub.repository;
    if (repo == null) return const GuidedContext.none('Vaultを読み込めていません。');
    try {
      return GuidedContext(
        hub.aiContext(repo, project, maxChars: guidedContextChars),
        project == null ? 'vault' : 'project',
      );
    } on FormatException catch (e) {
      return GuidedContext.none(e.message);
    } catch (_) {
      return const GuidedContext.none('資料を作れませんでした。');
    }
  }

  /// 前回の深掘りを続ける。問いがなければ次の問いを作る。
  void resume() {
    final s = resumable, st = state;
    if (s == null || st == null || busy) return;
    active = s;
    st.session = s;
    resumable = null;
    error = null;
    confirmedOnce = false;
    result = s.operationId == null
        ? null
        : CaptureResult(s.operationId!, '', 'uncertain');
    if (s.operationId != null || s.summary != null) {
      phase = GuidedPhase.summary;
      _changed();
    } else if (s.current == null && s.steps.length >= guidedMaxQuestions) {
      summarize();
    } else {
      phase = GuidedPhase.question;
      if (s.current == null) {
        ask();
      } else {
        _changed();
      }
    }
  }

  /// 残っている前回の深掘り（別のVaultのものを含む）を捨てる。
  /// 同じVaultで保存結果が不明なものは、確かめるまで捨てない。別のVaultのものは、
  /// そのVaultを開けない場合に備えて捨てられる（操作の記録は残り、そのVaultの受付状況で確かめられる）。
  Future<void> dropStored() async {
    final st = state;
    if (st == null || busy || active != null) return;
    if (resumable?.operationId != null) return;
    st.session = null;
    resumable = null;
    otherVault = false;
    await _persist();
    _changed();
  }

  Future<void> start(
    GuidedPurpose purpose, {
    String? project,
    String seed = '',
    GuidedContext context = const GuidedContext.none(),
  }) async {
    final st = state, identity = hub.location?.identity;
    if (st == null || identity == null || busy || active != null) return;
    if (resumable?.operationId != null || otherVaultLocked) return;
    final text = seed.trim();
    if (text.length > guidedSeedChars) {
      error = 'きっかけは$guidedSeedChars字以内にしてください。';
      _changed();
      return;
    }
    final included =
        context.text.isNotEmpty && context.text.length <= guidedContextChars;
    final s = GuidedSession(
      id: const Uuid().v4(),
      vault: identity,
      purpose: purpose,
      project: project,
      seed: text,
      context: included ? context.text : '',
      contextLabel: included ? context.label : 'none',
      contextProject: included && context.label == 'project' ? project : null,
      startedAt: services.clock(),
    );
    active = s;
    st.session = s;
    resumable = null;
    otherVault = false;
    result = null;
    error = null;
    confirmedOnce = false;
    phase = GuidedPhase.question;
    await ask();
  }

  /// 最新の資料を見てから差し替える。それまでの問答・資料を作った範囲は変えない。
  GuidedContext? updatedMaterial;
  Future<void> useUpdatedMaterial(GuidedContext seen) async {
    final s = active;
    if (s == null || busy || locked || !identical(seen, updatedMaterial)) {
      return;
    }
    s.context = seen.text;
    updatedMaterial = null;
    if (phase == GuidedPhase.summary) {
      await summarize();
    } else {
      await ask();
    }
  }

  /// 続きや再試行も含め、送る直前に毎回、保存していた資料と同じかを確かめる。
  Future<void> _verifyMaterial(GuidedSession session, int epoch) async {
    try {
      final verified = await hub.verifiedForIdeas();
      if (epoch != _epoch ||
          session.vault != hub.location?.identity ||
          !identical(verified, hub.repository)) {
        throw const FormatException('資料を確認できませんでした。もう一度試してください。');
      }
      final fresh = buildContext(session.contextProject);
      if (fresh.text.isEmpty) {
        throw FormatException(fresh.reason ?? '資料を作れませんでした。');
      }
      if (fresh.label != session.contextLabel ||
          !fresh.matches(session.context)) {
        if (fresh.label == session.contextLabel) updatedMaterial = fresh;
        throw const FormatException('資料が変わったため送信を止めました。新しい資料を確認してください。');
      }
    } on FormatException catch (e) {
      throw ModelException(e.message);
    }
  }

  /// Claude APIを1回呼ぶ。月の上限を超えるなら呼ばない。回数は送る前に数える。
  /// 伏せ字の追加規則を確かめられなければ呼ばない（回数も数えない）。
  Future<ModelReply> _call(
    GuidedPrompt Function(SecretPolicy secrets) build,
    int epoch,
  ) async {
    final st = state!;
    if (st.unreadable) {
      throw const ModelException(
        '端末内の「AIと考える」の状態（今月の利用回数など）を読み出せませんでした。画面を開き直してください。',
      );
    }
    final secrets = secretPolicy;
    if (!secrets.usable) throw ModelException(secrets.problem!);
    updatedMaterial = null;
    final usage = st.usage.current(services.clock());
    if (usage.calls >= st.monthlyLimit) {
      throw ModelException(
        st.monthlyLimit == 0
            ? '月の呼び出し上限が0回になっています。AIの設定で上限を変えてください。'
            : '今月の呼び出しが上限（${st.monthlyLimit}回）に達しました。AIの設定で上限を変えられます。',
      );
    }
    final key = _key;
    if (key == null) {
      throw const ModelException('APIキーが設定されていません。AIの設定で登録してください。');
    }
    st.usage = usage.add(services.clock(), calls: 1);
    // 強制終了されても回答と回数を失わないよう、送る前に残す。残せなかったとき、残す間に
    // 中止・終了されたときは送らず（課金しない）、送らなかった1回は数えない。
    final kept = await _persist();
    ModelException? problem;
    final session = active;
    if (kept &&
        epoch == _epoch &&
        session != null &&
        session.context.isNotEmpty) {
      try {
        await _verifyMaterial(session, epoch);
      } on ModelException catch (e) {
        problem = e;
      }
    }
    if (!kept || epoch != _epoch || problem != null) {
      st.usage = st.usage.add(services.clock(), calls: -1);
      // 画面を閉じた後も、利用回数は端末に残す（使った分を数え漏らさない）。
      if (kept) await _persist();
      if (problem != null) throw problem;
      throw ModelException(
        kept
            ? '中止しました。'
            : '端末に利用回数を残せなかったため、Claudeへ送りませんでした。端末の空き容量を確かめるか、回答やまとめを短くしてください。',
      );
    }
    try {
      final reply = await services.model.send(build(secretPolicy), apiKey: key);
      st.usage = st.usage.add(services.clock(), used: reply.usage);
      if (epoch != _epoch) _persist();
      return reply;
    } on ModelException catch (e) {
      // 断られた・途中で止まった応答も、使ったトークンは数える。途中で途切れて数え切れない
      // ときは、費用が発生した可能性がある呼び出しとして別に数える。
      st.usage = st.usage.add(
        services.clock(),
        used: e.usage,
        uncertain: e.costUncertain,
      );
      // 中止した後に届いた失敗は画面に出さないが、使った分は残す。
      if (epoch != _epoch) _persist();
      rethrow;
    }
  }

  /// 本人が送る範囲を確かめた問いに、1回だけ案を頼む。案は端末に残さず、利用量だけを記録する。
  Future<OptionIdeas?> suggestOptions(
    IdeaInput Function(HubRepository) readInput,
    IdeaInput seen,
  ) async {
    final st = state;
    if (_disposed || st == null || busy || active != null) return null;
    final epoch = ++_epoch;
    busy = true;
    error = null;
    _changed();
    try {
      final verified = await hub.verifiedForIdeas();
      if (epoch != _epoch) return null;
      final current = readInput(verified);
      if (seen != current || hub.repository != verified) {
        throw const FormatException('送る内容が変わりました。開き直して、もう一度確認してください。');
      }
      final reply = await _call(
        (_) => guidedOptionsPrompt(
          question: current.question,
          memo: current.memo,
          model: st.model,
          effort: st.questionEffort,
        ),
        epoch,
      );
      if (epoch != _epoch) return null;
      try {
        return parseOptionIdeas(reply.text);
      } on FormatException {
        error = '案の形式を確認できませんでした。必要ならもう一度依頼できます。';
      }
    } on FormatException catch (e) {
      if (epoch == _epoch) error = e.message;
    } on ModelException catch (e) {
      if (epoch == _epoch) error = e.message;
    } catch (_) {
      if (epoch == _epoch) error = '案を出せませんでした。時間をおいてもう一度試してください。';
    } finally {
      if (epoch == _epoch) {
        await _persist();
        busy = false;
        _changed();
      }
    }
    return null;
  }

  /// 次の問いを作る。使えない出力は理由を添えて1回だけ作り直す。
  Future<void> ask() async {
    final s = active;
    if (s == null || busy || locked) return;
    // 上限まで答えたら、新しい問いは作らずまとめへ進む。
    if (s.steps.length >= guidedMaxQuestions) return summarize();
    final epoch = ++_epoch;
    busy = true;
    error = null;
    phase = GuidedPhase.question;
    _changed();
    try {
      String? note;
      for (var attempt = 0; attempt < 2; attempt++) {
        final reply = await _call(
          (secrets) => guidedQuestionPrompt(
            s,
            projectTitle: _title(s),
            retryNote: note,
            secrets: secrets,
            model: state!.model,
            effort: state!.questionEffort,
          ),
          epoch,
        );
        if (epoch != _epoch) return;
        s.models.add(reply.model);
        try {
          s.current = GuidedQuestion.parse(reply.text);
          s.updatedAt = services.clock();
          return;
        } on FormatException catch (e) {
          note = e.message;
        }
      }
      error = 'Claudeの問いが決まりに合いませんでした。「もう一度」で作り直すか、ここでまとめてください。';
    } on ModelException catch (e) {
      if (epoch == _epoch) error = e.message;
    } catch (_) {
      if (epoch == _epoch) error = 'Claudeを呼び出せませんでした。もう一度試してください。';
    } finally {
      if (epoch == _epoch) {
        busy = false;
        await _persist();
        _changed();
      }
    }
  }

  /// 表示中の問いに答える。10問に達したらまとめへ進む。
  Future<void> answer(GuidedAnswer answer) async {
    final s = active, q = s?.current;
    if (s == null || q == null || busy || locked) return;
    final free = answer.freeText;
    if (free != null) {
      final text = free.trim();
      if (text.isEmpty || text.length > guidedFreeTextChars) {
        error = '一言は1〜$guidedFreeTextChars字で書いてください。';
        _changed();
        return;
      }
      answer = GuidedAnswer.free(text);
    } else if (!answer.unknown) {
      final labels = {for (final o in q.options) o.label};
      final picked = answer.selected;
      if (!picked.every(labels.contains) ||
          picked.toSet().length != picked.length ||
          (!q.multiSelect && picked.length != 1)) {
        error = '選択肢を確かめてください。';
        _changed();
        return;
      }
    }
    s.steps.add(GuidedStep(q, answer));
    s.current = s.draft = null;
    s.updatedAt = services.clock();
    if (s.steps.length >= guidedMaxQuestions) {
      await summarize();
    } else {
      await ask();
    }
  }

  /// 表示中の問いに答えかけていることを、端末に残す（閉じても、次に続けるときに戻す）。
  void draftAnswer(GuidedAnswer? draft) {
    final s = active;
    if (s == null || s.current == null || busy || locked) return;
    if (jsonEncode(draft?.toJson()) == jsonEncode(s.draft?.toJson())) return;
    s.draft = draft;
    s.updatedAt = services.clock();
    _flushSoon();
  }

  /// [index]番目（0から）の問いへ戻り、それ以降の回答を消す。その問いに前に書いた答えは、直して答え直せるように残す。
  void backTo(int index) {
    final s = active;
    if (s == null || busy || locked || index < 0 || index >= s.steps.length) {
      return;
    }
    final GuidedStep(:question, :answer) = s.steps[index];
    s.current = question;
    s.draft = answer.freeText != null || question.multiSelect && !answer.unknown
        ? answer
        : null;
    s.steps.removeRange(index, s.steps.length);
    s.summary = null;
    s.updatedAt = services.clock();
    error = null;
    phase = GuidedPhase.question;
    _persist();
    _changed();
  }

  /// これまでの問答からまとめを書く。
  Future<void> summarize() async {
    final s = active;
    if (s == null || busy || locked || s.steps.isEmpty) return;
    final epoch = ++_epoch;
    busy = true;
    error = null;
    phase = GuidedPhase.summary;
    _changed();
    try {
      String? note;
      for (var attempt = 0; attempt < 2; attempt++) {
        final reply = await _call(
          (secrets) => guidedSummaryPrompt(
            s,
            projectTitle: _title(s),
            retryNote: note,
            secrets: secrets,
            model: state!.model,
            effort: state!.summaryEffort,
          ),
          epoch,
        );
        if (epoch != _epoch) return;
        s.models.add(reply.model);
        try {
          s.summary = guidedSummary(s.purpose, reply.text);
          s.updatedAt = services.clock();
          return;
        } on FormatException catch (e) {
          note = e.message;
        }
      }
      error = 'Claudeのまとめが決まりに合いませんでした。「もう一度」で書き直すか、問いに戻ってください。';
    } on ModelException catch (e) {
      if (epoch == _epoch) error = e.message;
    } catch (_) {
      if (epoch == _epoch) error = 'Claudeを呼び出せませんでした。もう一度試してください。';
    } finally {
      if (epoch == _epoch) {
        busy = false;
        await _persist();
        _changed();
      }
    }
  }

  /// まとめを捨てて問いへ戻る。10問に達していれば最後の問いから答え直す。
  void backToQuestions() {
    final s = active;
    if (s == null || busy || locked) return;
    if (s.current == null && s.steps.length >= guidedMaxQuestions) {
      backTo(s.steps.length - 1);
      return;
    }
    s.summary = null;
    s.updatedAt = services.clock();
    error = null;
    phase = GuidedPhase.question;
    _persist();
    _changed();
  }

  /// 実行中の依頼を打ち切る。まとめの作成中なら問いへ戻る。
  void cancel() {
    if (!busy) return;
    _epoch++;
    services.model.abort();
    busy = false;
    final s = active;
    if (phase == GuidedPhase.summary &&
        s?.summary == null &&
        (s?.steps.length ?? 0) < guidedMaxQuestions) {
      phase = GuidedPhase.question;
    }
    error = '中止しました。';
    _persist();
    _changed();
  }

  /// 本人が直したまとめ。長さは入力欄で抑え、上限を超える本文は保存の前に止める（[bodyProblem]）。
  /// ここで切ると入力欄の文字とカーソルが書き換わるため、切らない。
  void editSummary(String text) {
    final s = active;
    if (s == null || locked || s.summary == null || s.summary == text) return;
    s.summary = text;
    s.updatedAt = services.clock();
    _flushSoon();
    _changed();
  }

  void _flushSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), flush);
  }

  void setProject(String? project) {
    final s = active;
    if (s == null || locked || saving) return;
    s.project = project;
    s.updatedAt = services.clock();
    _persist();
    _changed();
  }

  /// 書きかけのまとめや答えを、すぐ端末に残す（アプリが隠れるとき）。
  void flush() {
    _debounce?.cancel();
    _debounce = null;
    if (!_disposed) _persist();
  }

  Future<bool> _persist() async {
    final st = state;
    if (st == null) return false;
    final ok = await store.write(st);
    // 閉じた後の保存（利用回数を残すため）では、画面へ知らせない。
    if (_disposed) return ok;
    if (persistFailed != !ok) {
      persistFailed = !ok;
      _changed();
    }
    return ok;
  }

  /// 保存する本文の問題。問題がなければnull。
  String? get bodyProblem {
    final s = active, summary = s?.summary;
    if (s == null || summary == null) return null;
    if (summary.trim().isEmpty) return 'まとめが空です。';
    final n = guidedBody(summary, s).length;
    return n > guidedBodyChars
        ? '本文が$guidedBodyChars字を超えています（$n字）。まとめを短くしてください。'
        : null;
  }

  /// 確認したまとめと問答の記録を、メモとしてInputへ保存する。
  /// [redact]なら、秘密情報らしい文字列を伏せ字にして保存する。
  Future<void> save({bool redact = false}) async {
    final s = active, summary = s?.summary;
    if (s == null ||
        summary == null ||
        busy ||
        saving ||
        locked ||
        result?.saved == true) {
      return;
    }
    final body = guidedBody(summary, s, redact: redact, secrets: secretPolicy);
    final problem =
        bodyProblem ??
        (body.length > guidedBodyChars
            ? '伏せ字にすると$guidedBodyChars字を超えます。まとめを短くしてください。'
            : null);
    if (problem != null) {
      error = problem;
      _changed();
      return;
    }
    if (s.project != null &&
        hub.repository?.projects.containsKey(s.project) != true) {
      error = 'プロジェクトが見つかりません。プロジェクトを選び直してください。';
      _changed();
      return;
    }
    saving = true;
    error = null;
    _debounce?.cancel();
    // 保存中に終了されても同じ操作の確認へ戻れるよう、先に操作IDを残す。
    final op = s.operationId = const Uuid().v4();
    _changed();
    if (!await _persist()) {
      // 操作IDを残せないまま送ると、結果が不明なときに別の操作IDで送り直せてしまう。
      s.operationId = null;
      saving = false;
      error = '途中の状態をこの端末に残せないため、保存を止めました。まとめを短くするか、少し待ってからもう一度保存してください。';
      _changed();
      return;
    }
    try {
      await hub.whenIdle();
      final r = await hub.save(
        CaptureDraft(
          operationId: op,
          text: body,
          kind: 'memo',
          project: s.project,
          meta: guidedMeta(s),
        ),
      );
      result = r;
      if (r.saved) await _finish();
    } catch (e) {
      error = HubController.message(e);
      // 何も書かれていなければ（journalなし）、直して保存し直せるようにする。
      if (await hub.operationState(op) == null) {
        s.operationId = null;
        await _persist();
      }
    } finally {
      saving = false;
      _changed();
    }
  }

  /// 保存結果が不明な操作を、同じ操作IDで確かめる（再送しない）。
  Future<void> confirmSame() async {
    final op = active?.operationId;
    if (op == null || saving || busy) return;
    saving = true;
    error = null;
    _changed();
    try {
      final r = await hub.confirm(op);
      result = r;
      confirmedOnce = true;
      if (r.saved) await _finish();
    } catch (e) {
      // 「反映待ち」で破棄した操作は、確かめる相手がない。まとめを残したまま、保存し直せるようにする。
      if (await hub.operationState(op) == null) await _unlock();
      error = HubController.message(e);
    } finally {
      saving = false;
      _changed();
    }
  }

  /// 保存できていない操作（Inputに依頼のファイルがないと確かめられたもの）を破棄し、まとめを残したまま、
  /// 新しい操作として保存し直せるようにする。
  Future<void> discardUnsaved() async {
    final op = active?.operationId;
    if (op == null || saving || busy) return;
    saving = true;
    error = null;
    _changed();
    try {
      await hub.discardPending(op);
      await _unlock();
    } catch (e) {
      error = HubController.message(e);
    } finally {
      saving = false;
      _changed();
    }
  }

  /// 破棄した操作から離れる（操作IDを外し、保存できる状態へ戻す）。
  Future<void> _unlock() async {
    active?.operationId = null;
    result = null;
    confirmedOnce = false;
    await _persist();
  }

  Future<void> _finish() async {
    final st = state;
    if (st == null) return;
    st.session = null;
    await _persist();
  }

  /// 進行中の深掘りを捨てて最初に戻る。保存結果が不明なものは、確認するまで捨てられない。
  Future<void> discard() async {
    final st = state;
    if (st == null || busy || saving) return;
    if (locked && !confirmedOnce && result?.saved != true) return;
    _debounce?.cancel();
    updatedMaterial = null;
    active = null;
    if (result?.saved != true) st.session = null;
    result = null;
    error = null;
    confirmedOnce = false;
    phase = GuidedPhase.setup;
    await _persist();
    _changed();
  }

  /// APIキーを保管する。問題があれば理由を返す。
  Future<String?> setKey(String value) async {
    final key = value.trim();
    final problem = SecretStore.problem(key);
    if (problem != null) return problem;
    try {
      await services.secrets.write(key);
    } catch (_) {
      return 'APIキーを保管できませんでした。';
    }
    _key = key;
    keyProblem = null;
    _changed();
    return null;
  }

  Future<String?> deleteKey() async {
    try {
      await services.secrets.delete();
    } catch (_) {
      return 'APIキーを削除できませんでした。';
    }
    _key = null;
    keyProblem = null;
    _changed();
    return null;
  }

  /// 月の呼び出しの上限を変える。端末に残せたかどうかを返す（残せなくても、閉じるまではこの上限を使う）。
  Future<bool> setLimit(int limit) async {
    final st = state;
    if (st == null) return false;
    st.monthlyLimit = limit.clamp(0, GuidedState.maxLimit);
    final kept = await _persist();
    _changed();
    return kept;
  }

  /// 問いとまとめを作るモデルを選ぶ。途中の深掘りでは、次の呼び出しから使う。
  /// 端末に残せたかどうかを返す（残せなくても、このコントローラーを使う画面を閉じるまでは選んだモデルを使う）。
  Future<bool> setModel(String model) async {
    final st = state;
    if (st == null) return false;
    st.model = guidedModelChoice(model).id;
    final kept = await _persist();
    _changed();
    return kept;
  }

  /// 問いを作るとき（[summary]がfalse）・まとめを書くときのEffortを選ぶ。
  /// 端末に残せたかどうかを返す（残せなくても、このコントローラーを使う画面を閉じるまでは選んだEffortを使う）。
  Future<bool> setEffort(String effort, {required bool summary}) async {
    final st = state;
    if (st == null) return false;
    if (summary) {
      st.summaryEffort = guidedEffortOr(effort, guidedSummaryEffort);
    } else {
      st.questionEffort = guidedEffortOr(effort, guidedQuestionEffort);
    }
    final kept = await _persist();
    _changed();
    return kept;
  }

  /// 今月の利用（表示用）。
  GuidedUsage? get usage => state?.usage.current(services.clock());
}
