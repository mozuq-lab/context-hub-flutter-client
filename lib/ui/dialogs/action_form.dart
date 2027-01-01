import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../../storage/draft_store.dart' show SentLine, WritingExtras;
import '../hub/next_row.dart' show nextDate;
import '../labels.dart' show dayChoiceLabel;
import '../look/choices.dart';
import '../look/icons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/select.dart';
import '../notice.dart';
import '../pick_day.dart';
import '../save_checks.dart';
import '../shortcuts.dart';
import '../undo.dart';
import '../write_end.dart';
import '../write_frame.dart';
import '../write_parts.dart';
import 'contexts_dialog.dart';
import 'schedule_fields.dart';

/// 足す先と、文と一緒に選べるもの。読み込んだ本体の対応と、どこから足すかで決まる。
class ActionChoices {
  const ActionChoices({
    required this.projects,
    this.from,
    this.unassigned = false,
    this.due = false,
    this.repeat = false,
    this.weekdays = false,
    this.firmness = false,
    this.effort = false,
    this.contexts = const [],
    this.question = false,
    this.limits = const [],
  });

  /// [project]を渡すと、足す先がそのプロジェクトに決まる（渡さなければ、進行中のプロジェクトから選ぶ）。
  ///
  /// [from]は、AIが読み取った行（候補・作業要約の次の一手など）をやることにするときの元の行。期日・手間・札は、元の行に付いていた
  /// ものを本体が写すので、選ばせない。1件だけを足し、プロジェクト未定も選べる。
  /// [question]がfalseなら、「まだ決めていないこと」へは足せない。
  factory ActionChoices.of(
    HubRepository repo, {
    HubProject? project,
    ActionSource? from,
    bool question = true,
  }) {
    final features = repo.intakeFeatures, fresh = from == null;
    final projects = project != null
        ? [project]
        : repo.actionableProjects.where((p) => !p.merged).toList();
    return ActionChoices(
      projects: projects,
      from: from,
      unassigned: features.unassignedActions && (project == null || !fresh),
      due: fresh && features.actionDue,
      repeat: fresh && features.actionRepeat,
      weekdays: fresh && features.actionRepeat && features.repeatWeekdays,
      firmness: fresh && features.actionFirmness,
      effort: fresh && features.actionEffort,
      contexts: fresh && features.actionContexts
          ? repo.contextVocabulary
          : const [],
      question:
          fresh && question && features.actionQuestions && projects.isNotEmpty,
      limits: [
        if (!features.unassignedRecords) '期日は付けられません',
        if (fresh && !features.actionMoves) '後からプロジェクトへは移せません',
      ],
    );
  }

  /// 足す先に選べるプロジェクト。
  final List<HubProject> projects;

  /// やることにする、AIが読み取った行。
  final ActionSource? from;

  /// 「プロジェクト未定」にも足せる。
  final bool unassigned;

  /// 期日・繰り返し（と、曜日の指定）・期日の重み・手間の目安を、一緒に付けられる。
  final bool due, repeat, weekdays, firmness, effort;

  /// 一緒に付けられる場所・道具の札（なければ空）。
  final List<String> contexts;

  /// 次の一手の代わりに、「まだ決めていないこと」にも足せる。
  final bool question;

  /// プロジェクト未定に足したものについて、この本体ではできないこと。
  final List<String> limits;

  /// 足す先が1つはある。
  bool get any => projects.isNotEmpty || unassigned;

  /// 1行に1件ずつ、まとめて足せる。
  bool get many => from == null;
}

/// 「やること」の書き方。書く欄の文を、1行に1件ずつ、次の一手（か、「まだ決めていないこと」）に足す。
///
/// 「書く」の面にも、足すだけの面（`ActionDialog`）にも入れる。書く欄（[text]）と足す先（[place]）は、入れた面が持つ。
class ActionForm extends ChangeNotifier {
  ActionForm(
    this.choices, {
    required this.text,
    required this.focus,
    required this.place,
    WritingExtras? extras,
  }) {
    if (extras != null) this.extras = extras;
  }

  final ActionChoices choices;
  final TextEditingController text;
  final FocusNode focus;

  /// 選んだ足す先（プロジェクトのID。nullか、選べないものなら、プロジェクト未定）。
  final ValueNotifier<String?> place;

  String? _due, _firmness, _effort;
  RepeatRule? _repeat;
  List<String> _contexts = const [];
  bool _question = false, _more = false, _busy = false, _gone = false;
  String? _failure;

  /// 足せなかった訳を出しているか。
  bool get failed => _failure != null;

  /// 足せなかった知らせを出した回数。
  int _told = 0;

  /// この面で、もう足したもの（途中で止まって、残りを足し直したときも、まとめて取り消せるように）。
  final _sent = <({CaptureResult result, String text})>[];

  /// 欄に書いてある行の、端末の控えの名前（[HubController.keepLines]）。足し終えたか、足すのをやめたら、消す。
  String? kept;

  /// 行を控えへ移して、送っている途中か（書いてあった書きかけには、もう残さない）。
  bool get away => _busy && kept != null;

  /// 送っている途中か。
  bool get busy => _busy;

  /// 「まだ決めていないこと」に足すか。
  bool get question => _question;

  /// 「ほか」を開いているか。
  bool get more => _more;

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  void _set(VoidCallback fn) {
    fn();
    if (!_gone) notifyListeners();
  }

  /// 文と一緒に選んだもの。入れるときは、いま選べないものを外す。
  WritingExtras get extras => (
    due: _due,
    repeat: _repeat,
    firmness: _firmness,
    effort: _effort,
    contexts: _contexts,
    question: _question,
  );
  set extras(WritingExtras value) {
    _due = choices.due && validScheduleDate(value.due) ? value.due : null;
    _repeat =
        choices.repeat &&
            _due != null &&
            (value.repeat?.weekdays == null || choices.weekdays)
        ? value.repeat
        : null;
    _firmness = choices.firmness && _due != null ? value.firmness : null;
    _effort = choices.effort ? value.effort : null;
    _contexts = [
      for (final tag in value.contexts)
        if (choices.contexts.contains(tag)) tag,
    ];
    _question = choices.question && value.question;
  }

  /// 選んだものが、まだ1つもないか。
  bool get plain =>
      _due == null && _effort == null && _contexts.isEmpty && !_question;

  /// 足す先。「まだ決めていないこと」はプロジェクトにしかないので、選んでいる間はプロジェクトに読み替える（次の一手に戻すと、元の選択に戻る）。
  String get project {
    final id = place.value;
    if (choices.projects.any((p) => p.id == id)) return id!;
    return choices.unassigned && !_question || choices.projects.isEmpty
        ? unassignedScope
        : choices.projects.first.id;
  }

  /// 行の区切り（貼り付けた文の、改行の種類によらない）。
  static final _breaks = RegExp('\r\n?|\n|\u2028|\u2029');

  /// 足す文。空の行を除いた1行に1件で、同じ文の行は1件にする。表から貼り付けた行に入るタブは、空白に替える。
  List<String> get lines => choices.many
      ? {
          for (final line in text.text.split(_breaks))
            if (line.replaceAll('\t', ' ').trim().isNotEmpty)
              line.replaceAll('\t', ' ').trim(),
        }.toList()
      : [if (text.text.trim().isNotEmpty) text.text.trim()];

  /// 書いた文か、選んだものの、直してほしいところ。なければnull。
  String? get problem {
    final lines = this.lines;
    if (lines.length > actionBatchMax) return 'まとめて足せるのは$actionBatchMax件までです。';
    if (lines.any((line) => line.length > actionTextChars)) {
      return lines.length > 1
          ? '1件は$actionTextChars文字以内で書いてください。'
          : '$actionTextChars文字以内で書いてください（いま${lines.single.length}文字）。';
    }
    if (!lines.every(validActionText)) return '使えない文字が入っています。書き直してください。';
    if (!_question && _contexts.length > contextTagsMax) {
      return '札は、1件に$contextTagsMax個までです。';
    }
    return null;
  }

  /// 足す内容。書いていないときと、直すところがあるときはnull。
  ActionDraft? get value {
    final lines = this.lines;
    return lines.isEmpty || problem != null ? null : draftOf(lines);
  }

  /// [lines]を、いま選んでいる足す先・期日などで足す内容。
  ActionDraft draftOf(List<String> lines) => (
    projectId: project,
    texts: lines,
    effort: _question ? null : _effort,
    contexts: _question || _contexts.isEmpty ? null : _contexts,
    due: _due,
    repeat: _question ? null : _repeat,
    firmness: _firmness,
    question: _question,
  );

  /// 面の題。
  String get title => choices.from != null
      ? 'やることにする'
      : _question
      ? '決めたいことを足す'
      : '次の一手を足す';

  /// 書く欄の案内。
  String get hint => choices.from != null
      ? 'やることを、1行で'
      : _question
      ? '決めたいことを、1行に1件ずつ'
      : 'やることを、1行に1件ずつ';

  /// 主なボタン。[blocked]の間は、書いてあっても押せない。
  Widget primary(VoidCallback submit, {bool blocked = false}) =>
      ListenableBuilder(
        listenable: text,
        builder: (context, _) {
          final many = lines.length;
          return FilledButton(
            key: const Key('action-submit'),
            onPressed: _busy || blocked || value == null ? null : submit,
            child: Text(
              choices.from != null
                  ? 'やることにする'
                  : many > 1
                  ? '$many件を足す'
                  : '足す',
            ),
          );
        },
      );

  // ---- 下の帯 ----

  List<WriteTool> tools(BuildContext context) => [
    (width: null, build: (expand) => _projectSelect(context, expand)),
    if (choices.due) _dueTool(context),
    if (_groups)
      moreTool(context, open: _more, onPressed: _busy ? null : _toggleMore),
  ];

  Widget _projectSelect(BuildContext context, bool expand) {
    final options = <HubOption<String>>[
      if (choices.unassigned && !_question)
        (
          value: unassignedScope,
          label: 'プロジェクト未定',
          key: const Key('action-project-unassigned'),
        ),
      for (final p in choices.projects)
        (value: p.id, label: p.title, key: null),
    ];
    return HubSelect<String>(
      key: const Key('action-project'),
      label: 'プロジェクト',
      // 電話では、名前が切れないよう、言葉だけで分かるときは印を省く。
      icon: expand && project == unassignedScope ? null : HubIcons.project,
      expand: expand,
      value: project,
      options: options,
      onChanged: _busy || options.length < 2
          ? null
          : (id) {
              _set(() => place.value = id == unassignedScope ? null : id);
              _backToText();
            },
    );
  }

  /// 期日の欄。よく使う日と、日付を選ぶ画面への入口を並べる。
  WriteTool _dueTool(BuildContext context) {
    final today = hubToday(),
        weekday = scheduleWeekday(today),
        due = _due,
        shown = due == null ? '期日なし' : _dayName(due, today),
        icon = due == null && HubLook.of(context).touch
            ? null
            : HubIcons.calendar,
        near = [
          ('0', '今日', 0),
          ('1', '明日', 1),
          // 明日・1週間後と同じ日は、並べない。
          for (final (name, label, day) in const [
            ('sat', '次の土曜', DateTime.saturday),
            ('mon', '次の月曜', DateTime.monday),
          ])
            if ((day - weekday) % 7 case final days when days > 1)
              (name, label, days),
          ('7', '1週間後', 7),
        ];
    final options = <HubOption<String>>[
      (value: '', label: '期日なし', key: const Key('action-due-clear')),
      for (final (name, label, days) in near)
        (
          value: addScheduleDays(today, days),
          label: days < 2
              ? dayChoiceLabel(label, addScheduleDays(today, days))
              : '$label（${nextDate(addScheduleDays(today, days), today, weekday: false)}）',
          key: Key('action-due-$name'),
        ),
    ];
    if (due != null && !options.any((o) => o.value == due)) {
      options.add((value: due, label: _dayName(due, today), key: null));
    }
    options.add((
      value: _pick,
      label: '日付を選ぶ…',
      key: const Key('action-due-pick'),
    ));
    return (
      width: HubSelect.widthOf(context, shown, icon: icon),
      build: (expand) => HubSelect<String>(
        key: const Key('action-due'),
        label: '期日',
        icon: icon,
        expand: expand,
        value: due ?? '',
        shown: shown,
        options: options,
        onChanged: _busy
            ? null
            : (day) async {
                if (day != _pick) return _setDue(day.isEmpty ? null : day);
                final picked = await pickDay(context, help: '期日', day: _due);
                if (picked != null) _setDue(picked);
              },
      ),
    );
  }

  static const _pick = 'pick';

  static String _dayName(String day, String today) => day == today
      ? dayChoiceLabel('今日', day)
      : day == addScheduleDays(today, 1)
      ? dayChoiceLabel('明日', day)
      : nextDate(day, today, weekday: true);

  /// 期日を替える。外したら、繰り返しと重みも外す（日付を入れ直したときに、前の選択が黙って戻らないように）。曜日を決めた繰り返しなら、
  /// その曜日の最初の日に合わせる。
  void _setDue(String? day) {
    _set(() {
      _due = day == null || _repeat?.weekdays == null || _question
          ? day
          : alignToWeekdays(day, _repeat!.weekdays!);
      if (day == null) _repeat = _firmness = null;
    });
    _backToText();
  }

  /// 書く欄の終わりへ移る。
  void toText() => writeOn(text, focus);

  /// Macでは、選んだ欄に止まったままになるので、書く欄へ戻す。
  void _backToText() {
    if (onDesktop) focus.requestFocus();
  }

  void _toggleMore() {
    // 指で押す端末では、開いたところがキーボードに隠れないよう、先に下げる。
    if (!_more && !onDesktop) focus.unfocus();
    _set(() => _more = !_more);
  }

  // ---- 書く欄の下 ----

  /// 「ほか」に入れるものがあるか。
  bool get _groups =>
      choices.question ||
      choices.repeat ||
      choices.firmness ||
      choices.effort ||
      choices.contexts.isNotEmpty;

  /// 書く欄の下に出すもの（直してほしいこと・選んだものの札・「ほか」・足せなかった訳）。
  Widget below(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListenableBuilder(
        listenable: text,
        builder: (context, _) => switch (problem) {
          final problem? => Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              problem,
              key: const Key('action-problem'),
              style: HubLook.of(context).noteStyle
                  .copyWith(color: HubLook.of(context).shu),
            ),
          ),
          _ => const SizedBox.shrink(),
        },
      ),
      if (!_groups)
        _about(10)
      else if (_more)
        KeepInView(
          key: const Key('write-more-parts'),
          child: _moreParts(context),
        )
      else
        WriteTags(_chosen),
      if (_failure case final failure?)
        KeepInView(
          turn: _told,
          child: WriteNote.boxed(
            failure,
            key: const Key('action-failure'),
            late: true,
          ),
        ),
    ],
  );

  /// 「ほか」で選んだものの札。押すと外せる。
  List<Widget> get _chosen {
    WriteTag tag(String name, String label, VoidCallback remove) => WriteTag(
      label,
      key: Key('write-tag-$name'),
      onRemove: _busy ? null : () => _set(remove),
    );
    return [
      if (_question) tag('question', '決めたいこと', () => _question = false),
      if (!_question)
        if (_repeat case final repeat?)
          tag('repeat', repeat.label, () => _repeat = null),
      if (_firmness case final firmness?)
        tag(
          'firmness',
          '期日は「${dueFirmnessLabels[firmness]}」',
          () => _firmness = null,
        ),
      if (!_question) ...[
        if (itemEffortLabels[_effort] case final effort?)
          tag('effort', effort, () => _effort = null),
        for (final context in _contexts)
          tag(
            'context-$context',
            '@$context',
            () => _contexts = [
              for (final other in _contexts)
                if (other != context) other,
            ],
          ),
      ],
    ];
  }

  Widget _moreParts(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HubGroups([
          if (choices.question) (label: '足すところ', child: _sectionChooser()),
          if (choices.repeat && !_question)
            (
              label: '繰り返し',
              child: _helped(
                RepeatChips(
                  keyPrefix: 'action-repeat',
                  selected: _repeat,
                  enabled: _due != null,
                  weekdays: choices.weekdays,
                  anchor: _due,
                  onChanged: _setRepeat,
                ),
                repeatHelp(hasDue: _due != null, repeat: _repeat),
                'action-repeat-help',
              ),
            ),
          if (choices.firmness)
            (
              label: '期日の重み',
              child: _helped(
                FirmnessChips(
                  keyPrefix: 'action-firmness',
                  selected: _firmness,
                  enabled: _due != null,
                  onChanged: (f) => _set(() => _firmness = f),
                ),
                firmnessHelp(hasDue: _due != null, firmness: _firmness),
                'action-firmness-help',
              ),
            ),
          if (choices.effort && !_question)
            (label: '手間', child: _effortChooser()),
          if (choices.contexts.isNotEmpty && !_question)
            (
              label: '札',
              child: ContextChips(
                keyPrefix: 'action-context',
                options: choices.contexts,
                vocabulary: choices.contexts,
                selected: _contexts,
                onChanged: (next) => _set(() => _contexts = next),
              ),
            ),
        ]),
        _about(6),
      ],
    ),
  );

  Widget _helped(Widget chips, String help, String name) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      chips,
      WriteNote(help, key: Key(name), top: 4),
    ],
  );

  Widget _sectionChooser() => HubChips([
    for (final (value, name, label) in const [
      (false, 'next', '次の一手'),
      (true, 'open', 'まだ決めていないこと'),
    ])
      ChoiceChip(
        key: Key('action-section-$name'),
        label: Text(label),
        selected: _question == value,
        onSelected: (_) => _set(() => _question = value),
      ),
  ]);

  Widget _effortChooser() => HubChips([
    for (final effort in itemEfforts)
      ChoiceChip(
        key: Key('action-effort-$effort'),
        label: Text(itemEffortLabels[effort]!),
        selected: _effort == effort,
        onSelected: (on) => _set(() => _effort = on ? effort : null),
      ),
  ]);

  /// 繰り返しを替える。曜日を決めたら、期日をその曜日の最初の日に合わせる（平日の繰り返しが、土曜から始まらないように）。
  void _setRepeat(RepeatRule? repeat) => _set(() {
    _repeat = repeat;
    if ((repeat?.weekdays, _due) case (final days?, final due?)) {
      _due = alignToWeekdays(due, days);
    }
  });

  /// 足すとどうなるかの説明。
  Widget _about(double top) => WriteNote(
    [
      if (_question)
        'そのまま「まだ決めていないこと」に載ります。AIは書き換えず、決まるか「決めなくてよい」にするまで残ります。載った後は、選択肢を並べて決めたり、見直す日・話す相手・資料を付けたりできます。'
      else ...[
        if (project != unassignedScope)
          '自分のやることとして、次の一手に載ります'
        else
          '自分のやることとして、プロジェクト未定の次の一手に載ります',
        if (choices.from != null) '。元の行は、AIの候補から外れます',
        '。AIは書き換えず、完了か「もうやらない」にするまで残ります',
        if (project == unassignedScope && choices.limits.isNotEmpty)
          '（${choices.limits.join('。')}）',
        '。',
      ],
      if (choices.many) '1行に1件ずつ、$actionBatchMax件まで一度に足せます。',
    ].join(),
    key: const Key('action-about'),
    top: top,
  );

  // ---- 足す ----

  /// 足せなかった訳を、書く欄の下に出す。
  void _fail(String message) => _set(() {
    _failure = message;
    _told++;
  });

  /// 書いた行を足す。閉じてよければ、その結果を返す。直して足し直せるときは、訳を面に出して、nullを返す（足せた行は、欄から除く）。
  ///
  /// 送る前に、行を操作IDと一緒に端末へ控える（[kept]）。途中でアプリが終わっても、次に「書く」を開いたときに、足せていない行だけを戻す。
  /// 足し終えたら消し、足せなかった行と、保存を確かめられなかった1件は、そこに残す。
  /// [draft]は、行を書いてあった書きかけの鍵（控えへ移したら、消す）。
  /// [back]は、足した後に取り消した行を、書き直せるところへ戻す（文をどうしたかを返す）。渡さなければ、戻さない。
  Future<WriteEnd?> send(
    BuildContext context,
    HubController c, {
    required TakeBack? back,
    String? draft,
  }) async {
    final value = this.value, repo = c.repository;
    if (value == null || repo == null || _busy) return null;
    if (c.unconfirmed.isNotEmpty) {
      _fail(uncertainBefore);
      return null;
    }
    final vault = c.location?.identity;
    // 秘密情報らしい文字列は、1件ずつ足したときと同じになるよう、行ごとに確かめる。戻って直すときは、書いたまま残す。
    final texts = await checkSecretLinesBeforeSave(
      context,
      value.texts,
      secrets: repo.secretPolicy,
    );
    if (texts == null || _gone || _busy) return null;
    if (texts.toSet().length != texts.length || !texts.every(validActionText)) {
      _fail('伏せ字にすると、$actionTextChars文字を超えるか、同じ文の行ができます。書き直してください。');
      return null;
    }
    // 送っている間に選び直せないよう、「ほか」は閉じておく。
    _set(() {
      _busy = true;
      _more = false;
      _failure = null;
    });
    final results = <CaptureResult>[], from = choices.from;
    ActionBatch? batch;
    Object? failure;

    /// まだ足していない[lines]と、送ったが、まだ保存を確かめていない[sent]を、端末に残す。AIの行は、元のところにあるので、直した文だけを、
    /// もう一度開いたときに戻せるようにする。
    Future<void> keep(
      List<String> lines, {
      List<SentLine> sent = const [],
    }) async {
      if (from == null) {
        kept ??= c.newLines(vault);
        await c.keepLines(
          kept,
          linesWith(value, lines),
          sent: sent,
          instead: draft,
        );
      } else if (texts.single != takenText(from)) {
        c.keepWritten(vault, takingName(from), (
          written: texts.single,
          undone: false,
          operation: sent.firstOrNull?.operation,
        ));
      }
    }

    try {
      // 自動の読み込みなどと重なったら、終わるのを待ってから足す。
      await c.whenIdle();
      final sent = await c.collectSaved(
        results,
        () => c.requestActions(
          value.projectId,
          texts,
          from: choices.from,
          effort: value.effort,
          contexts: value.contexts,
          due: value.due,
          repeat: value.repeat,
          firmness: value.firmness,
          question: value.question,
          sending: from != null
              ? null
              : (operations) => keep(
                  const [],
                  sent: [
                    for (final (i, operation) in operations.indexed)
                      (operation: operation, text: texts[i]),
                  ],
                ),
        ),
      );
      batch = sent;
      failure = sent.error;
    } catch (e) {
      // 1件も保存していない。
      failure = e;
    }
    _sent.addAll([
      for (final (i, result) in results.indexed)
        (result: result, text: texts[i]),
    ]);
    final saved = batch?.saved ?? 0, total = texts.length;
    if (batch == null || failure != null) {
      // 書いたまま残して、もう一度足せるようにする。
      final left = texts.sublist(saved),
          why =
              '${saved > 0 ? '$total件のうち$saved件を足しました。残りの${total - saved}件は、足せませんでした。' : '足せませんでした。'}'
              '${HubController.message(failure!)}';
      if (_gone || kept != null) await keep(left);
      if (_gone) {
        return WriteEnd(
          tell: (at) => notice(at, from == null ? '$why$_again' : why),
        );
      }
      _set(() => _busy = false);
      if (choices.many) text.text = left.join('\n');
      _fail(why);
      return null;
    }
    if (saved == total) {
      if (kept case final key?) await c.drafts.remove(key);
      kept = null;
      // 問いを1つ足したら、載ったときに「選択肢を並べる」を案内する（載るまでは、選択肢の依頼を送れない）。
      if (value.question && total == 1) {
        c.offerOptionsWhenReflected(value.projectId, batch.last.requestId);
      }
      return WriteEnd(
        saved: batch.last,
        tell: (at) => _tellSent(
          at,
          c,
          back,
          options: value.question && total == 1 && repo.intakeFeatures.options,
        ),
      );
    }
    // 保存を確かめられなかった1件は、「反映待ち」で確かめる（破棄したら、足せていない行に戻る）。それより後の行も残す。
    final left = texts.sublist(saved + 1), lost = batch.last;
    await keep(left, sent: [(operation: lost.operationId, text: texts[saved])]);
    return WriteEnd(
      tell: (at) => notice(
        at,
        [
          if (total == 1) ...[
            unsavedNotice,
            if (from == null && lost.missing)
              '保存できていなければ、そこで破棄すると、書いたことが「書く」に戻ります。',
          ] else ...[
            if (saved > 0) '$total件のうち$saved件を足しました。',
            '${saved > 0 ? '次の' : 'はじめの'}1件は、保存できたか確かめられません。「反映待ち」で確かめてください。',
            if (left.isNotEmpty) '残りの${left.length}件は、まだ足していません。$_again',
          ],
        ].join(),
      ),
    );
  }

  static const _again = 'もう一度「書く」を開くと、続きから足せます。';

  /// 足さずに閉じるときの結果。この面で先に足した分があれば、そのことを知らせる（取り消しも、そこからできる）。[kept]は、書いてある残りの
  /// 行を、次に開いたときに戻すよう残したか。
  WriteEnd? stopped(HubController c, TakeBack? back, {bool kept = false}) =>
      _sent.isEmpty
      ? null
      : WriteEnd(tell: (at) => _tellSent(at, c, back, kept: kept));

  /// この面で足したものを知らせる。取り消せば、その行を書き直せるところへ戻す。
  void _tellSent(
    BuildContext at,
    HubController c,
    TakeBack? back, {
    bool options = false,
    bool kept = false,
  }) {
    final sent = [..._sent], from = choices.from;
    requestNotice(
      at,
      c,
      sent.first.result,
      '${from != null ? '「${clip(sent.first.text, 40)}」を、自分のやることにしました。' : '${_question ? '「まだ決めていないこと」' : '次の一手'}に${sent.length > 1 ? '${sent.length}件を' : ''}足しました。'}'
      '${kept ? '残りは、もう一度開くと、続きから足せます。' : 'Mac miniが受け取るまで、「反映待ち」と出ます。'}'
      '${options ? '載ったら、選択肢を並べる案内を出します。' : ''}',
      reported: from?.text,
      also: [for (final s in sent.skip(1)) s.result],
      undoneMany: back == null
          ? null
          : (gone) => back(
              draftOf([
                for (final s in sent)
                  if (gone.contains(s.result.requestId)) s.text,
              ]),
            ),
    );
  }
}

/// 足した後に取り消した行を、書き直せるところへ戻す（文をどうしたかを返す）。
typedef TakeBack = FutureOr<String?> Function(ActionDraft gone);

/// AIの行[from]を、やることにするときに、はじめに入れておく文。
String takenText(ActionSource from) =>
    from.text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// AIの行[from]をやることにするときに書いた文の名前（[HubController.keepWritten]の`what`）。
String takingName(ActionSource from) =>
    'take/${digest('${from.inputId}\n${from.text}')}';

/// 保存を確かめていない操作が残っているので、まだ足せないとき。
const uncertainBefore = '保存できたか確かめていない操作があります。「反映待ち」で確かめてから足してください。';
