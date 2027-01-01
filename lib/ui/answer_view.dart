import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart';
import '../core/parser.dart' show clip;
import '../core/record_list.dart';
import '../core/repository.dart';
import 'dialogs/capture_dialog.dart';
import 'dialogs/guide_dialog.dart';
import 'hub/next_row.dart' show nextOn, nextWritten;
import 'look/buttons.dart';
import 'look/focus_block.dart';
import 'look/look.dart';
import 'look/marks.dart';
import 'look/phrase_text.dart';
import 'look/tap.dart';
import 'markdown_view.dart';
import 'memo_line.dart';
import 'open_outside.dart';
import 'parts.dart';
import 'waiting_line.dart';

/// AIに頼んだこと1件の、いまの様子。[fresh]は、答えが届いたばかりか。[why]は、答えられなかった・止まっている理由。
typedef AskState = ({String label, bool fresh, bool failed, String? why});

/// 「調べてまとめる」[a]の取り消しを送って、まだ片付いていない（断られてもいない）か。
bool _cancelling(HubRepository repo, RecordAsk a) {
  final result = a.research?.result,
      sent = result == null ? null : repo.researchCancels[result.id];
  return result != null &&
      result.pending &&
      sent != null &&
      !const ['rejected', 'conflict'].contains(sent.state);
}

/// 答えが届いてから、「届きました」と目立たせておく日数。
const _freshDays = 3;

/// 頼んだこと1件の様子。
AskState askStateOf(HubRepository repo, RecordAsk a) {
  final ask = a.ask != null,
      request = a.ask?.request ?? a.research?.request,
      answer = a.ask?.answer,
      result = a.research?.result,
      features = repo.intakeFeatures;
  AskState state(
    String label, {
    bool fresh = false,
    bool failed = false,
    String? why,
  }) => (label: label, fresh: fresh, failed: failed, why: why);
  if (request != null &&
      const ['rejected', 'conflict'].contains(request.state)) {
    return state('送れませんでした', failed: true, why: request.detail);
  }
  // 本人が取り消したものは、失敗とは言わない。
  if (a.cancelled) {
    return state('取り消しました', why: '${researchFailureLabels['cancelled']}。');
  }
  if (answer?.status == 'failed' || result?.status == 'failed') {
    return state(
      ask ? '答えられませんでした' : '調べられませんでした',
      failed: true,
      why: ask
          ? askFailureLabels[answer!.error]
          : researchFailureLabels[result!.error],
    );
  }
  if (a.cameAt case final came?) {
    return daysAgo(came, hubNow()) < _freshDays
        ? state('届きました', fresh: true)
        : state(nextWritten(hubToday(came), hubToday()));
  }
  if (request != null &&
      request.state == 'accepted' &&
      request.detail.startsWith(RegExp('(答え|結果)は保存期間'))) {
    return state('保存期間を過ぎました', why: request.detail);
  }
  if (_cancelling(repo, a)) return state('取り消しの反映待ち');
  if (ask ? features.askOff : features.researchOff) {
    return state(
      '止まっています',
      why:
          '「${ask ? 'AIに聞く' : '調べてまとめる'}」が、Mac miniの本体でオフになっています。オンに戻すと、${ask ? '答えます' : '調べます'}。',
    );
  }
  return state(ask ? '答え待ち' : '調べ待ち');
}

/// AIに頼んだこと1件を、1画面に広げて読む。
class AnswerView extends StatelessWidget {
  const AnswerView({
    super.key,
    required this.controller,
    required this.id,
    required this.onOpen,
    this.onAgain,
  });
  final HubController controller;

  /// 頼んだことの名前（[RecordAsk.id]）。
  final String id;
  final ValueChanged<String> onOpen;
  final void Function(RecordAsk)? onAgain;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final repo = controller.repository,
          ask = repo == null ? null : RecordBook.of(repo).asked(id),
          look = HubLook.of(context);
      return Scaffold(
        appBar: AppBar(
          title: Text(id.startsWith('ask:') ? 'AIの答え' : '調べた結果'),
          actions: [
            GuideButton(
              controller: controller,
              page: id.startsWith('ask:') ? 'ask' : 'research',
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: pagePadding(context),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 700),
                child: ask == null
                    ? Text(
                        repo == null ? '' : 'この答えは、もう残っていません。',
                        key: const Key('answer-gone'),
                        style: look.bodyStyle.copyWith(color: look.sub),
                      )
                    : AnswerDetail(
                        controller: controller,
                        ask: ask,
                        onOpen: onOpen,
                        onAgain: onAgain == null ? null : () => onAgain!(ask),
                      ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// AIに頼んだこと1件の中身。「AIに聞く」の答えと根拠、「調べてまとめる」の下書きと出典。
///
/// 「記録」の右の欄・下から出る面と、1画面に広げた[AnswerView]で、同じものを使う。
class AnswerDetail extends StatelessWidget {
  const AnswerDetail({
    super.key,
    required this.controller,
    required this.ask,
    required this.onOpen,
    this.onAgain,
    this.onCancel,
    this.onWiden,
    this.close,
    this.live = false,
  });
  final HubController controller;
  final RecordAsk ask;

  /// 根拠・出典の記録を開く。
  final ValueChanged<String> onOpen;

  /// 言い方を変えて、もう一度聞く。
  final VoidCallback? onAgain;

  /// まだ調べ始めていない「調べてまとめる」を取り消す。
  final ValueChanged<ResearchResult>? onCancel;

  /// 1画面に広げて読む（右の欄などに出しているときだけ渡す）。
  final VoidCallback? onWiden;

  /// 右上に置く「閉じる」。
  final Widget? close;

  /// 離れたところを押して替わる欄か（何を開いたかを読み上げる）。
  final bool live;

  HubController get c => controller;
  HubRepository get repo => c.repository!;
  bool get _asked => ask.ask != null;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        state = askStateOf(repo, ask),
        answer = ask.ask?.answer,
        result = ask.research?.result;
    final parts = [
      _question(look),
      ?_state(look, state),
      if (answer != null && !answer.pending) ..._answer(look, answer),
      if (result != null && result.done) ..._report(context, look, result),
      ?_again(look),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, part) in parts.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 20),
            child: FocusBlock(child: part),
          ),
      ],
    );
  }

  // ---- 問い ----

  Widget _question(HubLook look) {
    final today = hubToday(),
        project = ask.project == null
            ? null
            : repo.projects[ask.project]?.title ?? ask.project!,
        records = ask.research?.useRecords ?? true,
        memo = ask.memo,
        from = memo == null ? null : repo.inputRecord(memo),
        note = [
          '${nextOn(hubToday(ask.at), today)}${_asked ? '聞いた' : '頼んだ'}',
          if (memo != null) 'メモから',
          if (!records) 'メモと突き合わせない' else ?project,
        ].join('・'),
        links = [
          if (onWiden != null && ask.cameAt != null)
            HubLink(
              '広げて読む',
              key: const Key('answer-widen'),
              onPressed: onWiden,
            ),
          if (from != null)
            HubLink(
              'もとのメモを開く',
              key: const Key('research-memo'),
              onPressed: () => onOpen(from.id),
            ),
        ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Padding(
                // 1行目を、右の「閉じる」と同じ高さにそろえる。
                padding: EdgeInsets.only(top: close == null ? 0 : 2),
                child: Semantics(
                  header: true,
                  liveRegion: live,
                  child: SelectableText(
                    ask.question.trim(),
                    key: const Key('answer-question'),
                    style: look.ownStyle(
                      ask.question.length > 120 ? look.large : look.title,
                    ),
                  ),
                ),
              ),
            ),
            if (close case final close?) ...[const SizedBox(width: 8), close],
          ],
        ),
        const SizedBox(height: 2),
        Text(note, style: look.noteStyle),
        if (links.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: look.touch ? 0 : 6),
            child: Wrap(spacing: 18, children: links),
          ),
      ],
    );
  }

  /// 送れなかった・まだ届いていないときの様子。届いていれば出さない。
  Widget? _state(HubLook look, AskState state) {
    final request = ask.ask?.request ?? ask.research?.request,
        status = ask.ask?.answer?.status;
    if (state.failed) {
      return HubNote(
        key: const Key('answer-failed'),
        late: true,
        children: [
          PhraseText(
            state.label,
            style: look.bodyStyle.copyWith(fontWeight: FontWeight.w600),
          ),
          if (state.why case final why? when why.isNotEmpty) ...[
            const SizedBox(height: 2),
            PhraseText(why, style: look.bodyStyle),
          ],
        ],
      );
    }
    if (ask.cameAt != null) {
      // 答えの文がないときの理由（根拠になるメモがなかった、など）。
      return !_asked || ask.ask!.answer!.sentences.isNotEmpty
          ? null
          : PhraseText(
              switch (status) {
                'not-found' => 'メモには見当たりませんでした。',
                'no-sources' => '問いに近いメモがありませんでした。',
                'unsupported' => '根拠を確かめられる答えがありませんでした。',
                _ => '${askStatusLabels[status] ?? status}。',
              },
              key: const Key('answer-none'),
              style: look.rowStyle.copyWith(height: 1.75),
            );
    }
    if (_cancelling(repo, ask)) {
      return WaitingLine(
        '取り消しを送りました。Mac miniに届くと、調べずに閉じます。',
        key: const Key('research-cancelling'),
        controller: c,
      );
    }
    final does = _asked ? 'AIが答えます' : 'AIが調べます',
        // 聞いたことには、次の反映を待たずに答える本体がある。
        when = _asked && c.answersSoon
            ? 'まもなく、'
            : '次の反映で',
        started = (ask.research?.result?.attempts ?? 0) > 0,
        waits = state.why == null
            ? WaitingLine(
                started
                    ? 'Mac miniが調べ始めました。終わると、ここに届きます。'
                    : ask.memo != null
                    ? 'Mac miniが受け取りました。受け取ってから15分ほどたつと、次の反映で$does。'
                    : request == null || request.state == 'waiting'
                    ? 'まだ反映されていません。Mac miniに届くと、$when$does。'
                    : 'Mac miniが受け取りました。$when$does。',
                key: const Key('answer-waiting'),
                controller: c,
                requestId: request?.id,
              )
            : PhraseText(
                state.why!,
                key: const Key('answer-stopped'),
                style: look.bodyStyle.copyWith(color: look.sub),
              );
    return switch (_cancel(look)) {
      null => waits,
      final cancel => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [waits, const SizedBox(height: 6), cancel],
      ),
    };
  }

  /// まだ調べ始めていない依頼を取り消すところ。前の取り消しが断られていたら、調べ始めた後でも、その訳を出す。
  Widget? _cancel(HubLook look) {
    final result = ask.research?.result;
    if (onCancel == null ||
        result == null ||
        !result.pending ||
        !repo.intakeFeatures.researchCancel) {
      return null;
    }
    final why = repo.researchCancels[result.id]?.detail ?? '';
    if (why.isEmpty && !result.cancellable) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (why.isNotEmpty)
          HubNote(
            key: const Key('research-cancel-refused'),
            late: true,
            children: [PhraseText(why, style: look.bodyStyle)],
          ),
        if (result.cancellable)
          HubLink(
            '調べるのを取り消す',
            key: const Key('research-cancel'),
            onPressed: c.saving || c.loading ? null : () => onCancel!(result),
          ),
      ],
    );
  }

  // ---- 答え ----

  List<Widget> _answer(HubLook look, AskAnswer answer) => [
    for (final (i, sentence) in answer.sentences.indexed)
      SourceThread(
        key: Key('ask-sentence-$i'),
        markHeight: look.row * 1.75,
        mark: const AiMark(),
        head: SelectableText(
          sentence.text,
          style: look.rowStyle.copyWith(height: 1.75),
        ),
        sources: [
          for (final e in sentence.evidence)
            _record(
              e.inputId,
              key: Key('ask-evidence-${e.inputId}'),
              name: '根拠のメモ',
              text: '「${e.quote}」',
            ),
        ],
      ),
    if (answer.sentences.isNotEmpty)
      PhraseText(
        [
          'AIが、メモをつないで書いた答えです。もとのメモを開いて確かめてください。',
          if (answer.dropped > 0) '根拠を確かめられなかった文を${answer.dropped}件、除きました。',
        ].join(),
        key: const Key('answer-note'),
        style: look.noteStyle,
      )
    // 答えがないときは、問いに近かったメモを示す（自分で読み比べられるように）。
    else if (answer.candidates.isNotEmpty)
      Column(
        key: const Key('answer-near'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HubSection('問いに近かったメモ', size: look.row),
          for (final id in answer.candidates.take(5))
            _record(id, name: '問いに近かったメモ'),
        ],
      ),
  ];

  /// 根拠・出典の記録1件。押すと開く。まだこの端末に届いていないものは、押せない。[text]は、記録の文の代わりに出す文（引用）。
  Widget _record(
    String inputId, {
    Key? key,
    required String name,
    String? text,
    String? mark,
  }) {
    final record = repo.inputRecord(inputId),
        source = record == null ? null : memoSource(repo, record),
        words = text ?? source?.text ?? record?.title ?? inputId;
    return Builder(
      builder: (context) {
        final look = HubLook.of(context);
        if (record == null) {
          return Text.rich(
            key: key,
            TextSpan(
              children: [
                TextSpan(text: words, style: look.bodyStyle),
                TextSpan(text: '\u3000この端末に、まだ届いていません', style: look.noteStyle),
              ],
            ),
            style: TextStyle(color: look.sub, height: 1.9),
          );
        }
        return MemoLine(
          key: key,
          (
            text: mark == null ? words : '$mark $words',
            own: record.origin == 'user-note',
            when: source?.when ?? '',
            recordId: record.id,
          ),
          name: name,
          onTap: () => onOpen(record.id),
        );
      },
    );
  }

  // ---- 調べた結果 ----

  List<Widget> _report(BuildContext context, HubLook look, ResearchResult r) {
    final cited = [
          for (final s in r.recordSources)
            if (s.cited) s,
        ],
        title = r.title.trim();
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhraseText(
            'AIが書いた下書きです。出典と、もとのメモで確かめ、直してから保存してください。',
            key: const Key('answer-note'),
            style: look.noteStyle,
          ),
          if (r.webUsed == false) ...[
            const SizedBox(height: 10),
            HubNote(
              key: const Key('research-no-web'),
              late: true,
              children: [
                PhraseText(
                  'AIはWebを調べていません（検索・取得の道具を使った記録がありません）。Webの部分は、AIがもともと知っていることだけで書いた下書きです。',
                  style: look.bodyStyle,
                ),
              ],
            ),
          ],
          if (r.recordsError != null) ...[
            const SizedBox(height: 10),
            HubNote(
              key: const Key('research-records-error'),
              children: [
                PhraseText(
                  'メモとの突き合わせはできませんでした。Webを調べた結果だけの下書きです。',
                  style: look.bodyStyle,
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Semantics(
                header: true,
                child: SelectableText(
                  title,
                  key: const Key('research-title'),
                  style: look.sectionStyle(look.title),
                ),
              ),
            ),
          SafeMarkdown(
            key: const Key('research-report'),
            text: r.report,
            sourcePath: '90_system/research/${r.id}.json',
            controller: c,
            onRecord: onOpen,
            // 出典は下の一覧（行き先のホストを示す）からだけ開く。本文のリンクで行き先を偽れないようにする。
            links: false,
            style: look.bodyStyle.copyWith(height: 1.8),
          ),
        ],
      ),
      if (r.webSources.isNotEmpty)
        Column(
          key: const Key('research-sources'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HubSection('出典', size: look.row, note: 'AIが挙げたページ'),
            for (final s in r.webSources) _page(context, look, s),
          ],
        ),
      if (cited.isNotEmpty)
        Column(
          key: const Key('research-records'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HubSection('下書きに使ったメモ', size: look.row),
            for (final s in cited)
              _record(
                s.inputId,
                key: Key('research-record-${s.ref}'),
                name: '下書きに使ったメモ',
                mark: '[${s.ref}]',
              ),
          ],
        ),
      _saving(context, look, r),
    ];
  }

  /// 出典のページ1件。題と、行き先のホストを並べる。
  Widget _page(BuildContext context, HubLook look, ResearchWebSource s) {
    final host = Uri.tryParse(s.url)?.host ?? '',
        title = s.title.trim().isEmpty ? s.url : s.title.trim(),
        shown = '[${s.ref}] ${clip(title, 160)}';
    return HubTap(
      key: Key('research-source-${s.ref}'),
      radius: 6,
      label: '$shown、${host.isEmpty ? s.url : host}を、ブラウザーで開く',
      onTap: () => openWebPage(context, c, s.url),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: look.touch ? 48 : 32),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(shown, style: look.bodyStyle.copyWith(color: look.acc)),
              Text(host.isEmpty ? s.url : host, style: look.noteStyle),
            ],
          ),
        ),
      ),
    );
  }

  /// 下書きを直して、資料（かメモ）として保存する。保存してあれば、そのメモを開ける。
  Widget _saving(BuildContext context, HubLook look, ResearchResult r) {
    final saved = repo.researchSavedAs(r.id),
        pending = saved == null && repo.researchSavePending(r.id),
        record = saved == null ? null : repo.inputRecord(saved);
    return Wrap(
      spacing: 16,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        saved == null && !pending
            ? FilledButton(
                key: const Key('research-save'),
                onPressed: c.saving || c.loading || c.composing
                    ? null
                    : () => showCapture(context, c, research: r),
                child: Text(
                  repo.intakeFeatures.references ? '直して資料として保存' : '直して保存',
                ),
              )
            : HubLink(
                'もう一度保存する',
                key: const Key('research-save'),
                onPressed: c.saving || c.loading || c.composing
                    ? null
                    : () => showCapture(context, c, research: r),
              ),
        if (pending)
          Text(
            '保存しました（反映待ち）',
            key: const Key('research-save-pending'),
            style: look.noteStyle,
          ),
        if (record != null)
          HubLink(
            '保存したメモを開く',
            key: const Key('research-saved'),
            onPressed: () => onOpen(record.id),
          ),
      ],
    );
  }

  // ---- もう一度 ----

  Widget? _again(HubLook look) {
    final features = repo.intakeFeatures,
        able = _asked ? features.ask : features.research;
    // まだ答えを待っている間は、取り消して聞き直せるので出さない。
    if (onAgain == null ||
        !able ||
        ask.cameAt == null && !ask.cancelled && !askStateOf(repo, ask).failed) {
      return null;
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: HubLink(
        _asked ? '言い方を変えて、もう一度聞く' : '言い方を変えて、もう一度頼む',
        key: const Key('answer-again'),
        onPressed: c.composing ? null : onAgain,
      ),
    );
  }
}
