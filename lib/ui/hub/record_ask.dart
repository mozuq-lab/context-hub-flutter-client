import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/record_list.dart';
import '../../core/repository.dart';
import '../answer_view.dart';
import '../ask_before.dart';
import '../look/buttons.dart';
import '../look/ends_row.dart';
import '../look/field_name.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/pick.dart';
import '../look/row.dart' show HubRow;
import '../look/tap.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../undo.dart';
import '../write_end.dart' show joinWriting;
import 'columns.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'session.dart';

/// 「記録」の、AIに頼むところ。メモの中から答えてもらう「AIに聞く」と、Webを調べてもらう「調べてまとめる」。
///
/// どちらも、依頼のファイルで送り、Mac miniの本体が次に動いたときに答える。書きかけは、送るか「やめる」を押すまで残す（[AskDraft]）。
extension HubRecordAsk on HubViewState {
  static const _field = 'ask-field', _sending = 'ask-sending';

  AskDraft _askDraft(Asking what) =>
      widget.session.asking(c.location?.identity, what);

  /// AIに頼む欄を開く。[from]（いま探している条件や、聞き直す問い）の語とプロジェクトを入れておく。別の問いの書きかけがあれば、どちらを
  /// 残すかを先に聞く。
  Future<void> openAsking(Asking what, [RecordQuery? from]) async {
    final draft = _askDraft(what),
        held = draft.question.text.trim(),
        words = from?.words.trim() ?? '';
    if (from != null &&
        (held.isEmpty ||
            words.isNotEmpty &&
                words != held &&
                await askBefore(
                  context,
                  '書きかけの問いがあります',
                  '「${clip(held, 120)}」と書いてあります。これを消して、「${clip(words, 120)}」に替えますか？',
                  '替える',
                  keep: '続きを書く',
                ))) {
      draft.question.text = words;
      draft.project = from.project;
    }
    if (!mounted) return;
    // ほかの画面（「この7日間」など）の右の欄から押したときは、「記録」を開いて書く。「戻る」で、元の画面へ戻る。
    if (widget.page != 'recent') {
      widget.shell.open('recent', HubPlace(asking: what, direct: true));
      return;
    }
    refresh(() => asking = what);
    startAsking(what);
  }

  /// 開いた欄に止まって、すぐ書けるようにする。
  void startAsking(Asking what) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || asking != what || !onTop) return;
        final field = nextLine(_field);
        if (focusable(field)) stopAt(field);
      });

  /// AIに頼む欄を閉じる。書いた文は残り、もう一度開くと続きから書ける。
  void closeAsking() {
    if (asking == null) return;
    final held = nextLine(_field).hasFocus;
    refresh(() => asking = null);
    if (held) nextMiddle.currentState?.enter();
  }

  Widget askPart(Asking what) {
    final look = HubLook.of(context),
        features = repo.intakeFeatures,
        ask = what == Asking.ask,
        name = ask ? 'ask' : 'research',
        enabled = ask ? features.ask : features.research;
    return screenPart('asking', [
      nextInset(
        KeepInView(
          key: ValueKey('asking-$name'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HubSection(
                ask ? 'AIに聞く' : '調べてまとめる',
                trailing: IconButton(
                  key: const Key('ask-close'),
                  tooltip: '閉じる（書いた文は残ります）',
                  onPressed: closeAsking,
                  icon: const HubIcon(HubIcons.close, size: 18),
                ),
              ),
              const SizedBox(height: 8),
              if (!enabled)
                Text(
                  ask
                      ? '今は「AIに聞く」を使えません。Mac miniの本体が古いか、この機能がオフになっています。Mac miniで本体を更新するか、オンにしてください。これまでに聞いたことは、下にあります。'
                      : features.researchOff
                      ? '「調べてまとめる」は、Mac miniの本体でオフになっています。使うには、本体の設定でresearch.enabledをtrueにし、OpenClawにWeb検索の提供元を設定してください。これまでに調べたことは、下にあります。'
                      : '今は「調べてまとめる」を使えません。Mac miniの本体が古いようです。本体を更新してください。これまでに調べたことは、下にあります。',
                  key: Key('$name-unavailable'),
                  style: look.bodyStyle.copyWith(color: look.sub),
                )
              else
                ..._askForm(what),
            ],
          ),
        ),
      ),
    ]);
  }

  List<Widget> _askForm(Asking what) {
    final look = HubLook.of(context),
        features = repo.intakeFeatures,
        ask = what == Asking.ask,
        name = ask ? 'ask' : 'research',
        max = ask ? features.askMaxChars : features.researchMaxChars,
        draft = _askDraft(what),
        projects = [
          for (final p in repo.orderedProjects)
            if (!p.merged) p,
        ],
        sending = nextSending.contains(_sending),
        style = look.ownStyle(look.large);
    // 同期で消えたプロジェクトを、選んだままにしない。
    if (!projects.any((p) => p.id == draft.project)) draft.project = null;
    return [
      ArrowsLeaveField(
        controller: draft.question,
        child: FieldName(
          ask ? 'AIに聞くこと' : '調べてほしいこと',
          controller: draft.question,
          child: TextField(
            key: Key('$name-question'),
            controller: draft.question,
            focusNode: nextLine(_field),
            minLines: 2,
            maxLines: 6,
            style: style,
            // 上限は本体と同じくUTF-16の長さで数える。
            inputFormatters: [Utf16LengthLimit(max)],
            buildCounter: utf16Counter(draft.question, max),
            decoration: InputDecoration(
              hintText: ask
                  ? '例: バックアップは結局どういう方式にしたんだっけ'
                  : '例: 家庭用NASのバックアップ方式の選択肢を、費用と手間で比べて',
              hintMaxLines: 3,
              hintStyle: look.bodyStyle.copyWith(color: look.mute),
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 16,
        runSpacing: look.touch ? 4 : 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            key: Key('$name-project'),
            width: 280,
            child: DropdownButtonFormField<String>(
              // 突き合わせをやめたときなど、欄の外で替わったら作り直して合わせる。
              key: ValueKey(('ask-project', what, draft.project)),
              style: fieldTextStyle(context),
              initialValue: draft.project ?? '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'どの記録から'),
              items: [
                const DropdownMenuItem(value: '', child: Text('すべての記録から')),
                for (final p in projects)
                  DropdownMenuItem(
                    value: p.id,
                    child: Text(p.title, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: sending || !ask && !draft.records
                  ? null
                  : (v) => refresh(() => draft.project = v == '' ? null : v),
            ),
          ),
          if (!ask)
            HubTap(
              key: const Key('research-use-records'),
              radius: 6,
              label: '関係する記録と突き合わせる',
              checked: draft.records,
              onTap: sending
                  ? null
                  : () => refresh(() {
                      draft.records = !draft.records;
                      if (!draft.records) draft.project = null;
                    }),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: look.touch ? 48 : 32),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SquareMark(draft.records),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text('関係する記録と突き合わせる', style: look.bodyStyle),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      Text(
        _askNote(what, draft),
        key: Key('$name-note'),
        style: look.noteStyle,
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ListenableBuilder(
            listenable: draft.question,
            builder: (context, _) => FilledButton(
              key: Key('$name-send'),
              onPressed: sending || draft.question.text.trim().isEmpty
                  ? null
                  : () => _sendAsk(what),
              child: Text(ask ? '聞く' : '調べてもらう'),
            ),
          ),
          TextButton(
            key: const Key('ask-cancel'),
            onPressed: sending
                ? null
                : () {
                    draft.clear();
                    closeAsking();
                  },
            child: const Text('やめる'),
          ),
        ],
      ),
    ];
  }

  /// 送るとどうなるか（いつ届くか・何を読むか・費用・残るもの）。
  String _askNote(Asking what, AskDraft draft) {
    final features = repo.intakeFeatures;
    if (what == Asking.ask) {
      return '${c.answersSoon ? 'Mac miniに届くと、まもなく、' : '次の反映のときに、'}AIがメモとAIの作業の記録だけを読んで答えます。答えはメモにはならず、$askRetentionDays日間、「AIに聞いたこと」に残ります。';
    }
    final tools = features.researchTools,
        how = [
          if (tools.contains('web_search')) '検索',
          if (tools.contains('web_fetch')) 'ページの取得',
          if (tools.contains('browser')) 'ブラウザーでページを開くこと',
        ];
    return [
      '次の反映のときに、AIがWebを調べて、資料の下書きを書きます（${how.isEmpty ? '' : '${how.join('・')}を使います。'}数分かかり、AIとWeb検索の利用料がかかります）。',
      '書いた文は、Web検索にも使われます。人の名前や、社外秘の内容は書かないでください（秘密情報らしい文字列は、伏せ字にします）。',
      if (draft.records) 'Webを調べた後で、近いメモとAIの作業の記録を伏せ字にし、道具を持たないAIが下書きと突き合わせます。Webを調べるAIには、記録を渡しません。',
      features.references
          ? '下書きは、直して「資料として保存」するまで、メモにはなりません。'
          : '下書きは、直して保存するまで、メモにはなりません。',
    ].join();
  }

  Future<void> _sendAsk(Asking what) async {
    final ask = what == Asking.ask,
        features = repo.intakeFeatures,
        max = ask ? features.askMaxChars : features.researchMaxChars,
        draft = _askDraft(what),
        written = draft.question.text,
        project = draft.project,
        records = draft.records,
        text = written.trim();
    if (text.isEmpty || text.length > max) {
      notice(context, '${ask ? '問い' : '調べること'}は1〜$max文字で入力してください。');
      return;
    }
    if (!nextSending.add(_sending)) return;
    refresh(() {});
    try {
      // 書いた文は、依頼のファイルとして同期され、AI（調べてもらうときは、Web検索も）へ渡る。秘密情報らしい文字列は、先に知らせる。
      final checked = await checkSecretsBeforeSave(
        context,
        text,
        secrets: repo.secretPolicy,
      );
      if (checked == null || !mounted) return;
      if (checked.length > max) {
        notice(context, '伏せ字にすると$max文字を超えます。${ask ? '問い' : '依頼'}を短くしてください。');
        return;
      }
      final result = await nextInTurn(
        () => ask
            ? c.requestAsk(checked, project)
            : c.requestResearch(checked, project, useRecords: records),
        about: text,
        tells: true,
      );
      if (result == null) return;
      if (result.saved) {
        // 送っている間に書き足していたら、その文は残す。
        if (draft.question.text == written) draft.clear();
        if (mounted && asking == what) closeAsking();
      }
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          ask
              ? c.answersSoon
                    ? '問いを送りました。答えは、まもなく届きます。'
                    : '問いを送りました。答えは、次の反映で届きます。'
              : '調べるよう頼みました。下書きは、次の反映で届きます。',
          undone: () {
            // 次の問いを書き始めていれば、消さずに、その前に足す。
            final next = draft.question.text, both = joinWriting(written, next);
            draft.question.value = TextEditingValue(
              text: both,
              selection: TextSelection.collapsed(offset: both.length),
            );
            if (next.trim().isNotEmpty) {
              return '書いたことは、「${ask ? 'AIに聞く' : '調べてまとめる'}」の書きかけの前に足しました。';
            }
            draft
              ..project = project
              ..records = records;
            return wordsKept;
          },
        ),
      );
    } finally {
      nextSending.remove(_sending);
      if (mounted) refresh(() {});
    }
  }

  /// まだ調べ始めていない依頼を取り消す。もう調べ始めていれば、本体が訳を添えて断る。
  Future<void> cancelResearch(ResearchResult result) async {
    final question = result.question.replaceAll(RegExp(r'\s+'), ' '),
        memo = result.fromMemo ? 'メモは残ります。' : '';
    if (c.confirmComplete &&
        (!await askBefore(
              context,
              '調べるのを取り消す',
              '「${clip(question, 80)}」を、調べずに閉じます。${memo}Mac miniがもう調べ始めていれば、取り消せません。',
              '取り消す',
              keep: '戻る',
            ) ||
            !mounted)) {
      return;
    }
    await sendRequest(
      context,
      c,
      () => c.requestResearchCancel(result.id),
      '「${clip(question, 40)}」は、調べずに閉じます。$memo',
    );
  }

  // ---- 聞いたことの一覧 ----

  /// 「AIに聞いたこと」の1行。押すと、答えを右の欄（狭い画面では下から出る面）に出す。
  Widget askLine(RecordAsk a, {required bool wide}) {
    final look = HubLook.of(context),
        s = askStateOf(repo, a),
        note = [
          if (a.ask == null) '調べもの',
          if (a.memo != null) 'メモから',
          s.label,
        ].join('・');
    return HubPick(
      key: ValueKey('record-ask-${a.id}'),
      focusNode: nextLine(a.id),
      selected: nextPicked == a.id,
      label: '${a.question}、$note',
      padding: EdgeInsets.symmetric(
        horizontal: HubRow.overhang(look),
        vertical: look.touch ? 9 : 4,
      ),
      onTap: () => openPane(a.id, wide: wide),
      child: EndsRow(
        labels: [note],
        ends: [
          Text(
            note,
            style: look.numberStyle.copyWith(
              color: s.failed
                  ? look.shu
                  : s.fresh
                  ? look.acc
                  : null,
            ),
          ),
        ],
        child: Text(
          a.question.replaceAll(RegExp(r'\s+'), ' '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: look.ownStyle(look.touch ? 16 : 15),
        ),
      ),
    );
  }
}
