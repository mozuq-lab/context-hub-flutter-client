import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart';
import '../core/parser.dart' show clip;
import '../core/repository.dart';
import '../core/work_change.dart';
import '../core/work_sync.dart';
import 'ask_before.dart';
import 'labels.dart' show timeLabel;
import 'notice.dart';
import 'parts.dart';
import 'pick_day.dart';
import 'work_support.dart';

part 'work_item_sources.dart';

/// 本人の項目を直接追加する。未所属も明示的に選べる。
Future<void> addWorkItem(
  BuildContext context,
  HubController c,
  String? projectId,
  String kind,
) async {
  final screen = c.work.view.screen;
  if (screen == null || !c.work.view.can('create')) {
    notice(context, '追加できません。表示を更新し、本体の対応を確認してください。');
    return;
  }
  await showForm<void>(
    context,
    (_) => _Item(c, screen, {
      'kind': kind,
      'project_id': projectId,
    }, creating: true),
  );
}

/// AIの提案の採否と、本人の項目の操作は別々に扱う。履歴からも開ける。
Future<void> showWorkItem(
  BuildContext context,
  HubController c,
  WorkRow row, {
  required bool candidate,
  Future<void> Function()? decide,
}) async {
  final screen = c.work.view.screen;
  if (screen == null) return;
  final to = NoticeTarget(context);
  final proceed = await showForm<bool>(
    context,
    (_) => _Item(c, screen, row, candidate: candidate, decide: decide != null),
  );
  if (proceed == true && context.mounted && decide != null) {
    if (screen['generation'] != c.work.view.generation ||
        c.work.view.updating) {
      to.say('表示が変わりました。問いを確認し直してください。');
      return;
    }
    await decide();
  }
}

class _Item extends StatefulWidget {
  const _Item(
    this.hub,
    this.screen,
    this.row, {
    this.creating = false,
    this.candidate = false,
    this.decide = false,
  });
  final HubController hub;
  final WorkRow row, screen;
  final bool creating, candidate, decide;
  @override
  State<_Item> createState() => _ItemState();
}

class _ItemState extends State<_Item> {
  late final c = widget.hub, vault = c.location?.identity;
  late final WorkRow view = widget.screen['view'];
  late final String generation = widget.screen['generation'];
  late final WorkRow row = widget.row['candidate'] ?? widget.row;
  late final WorkRow? reply = widget.candidate
      ? rows('replies')
            .where((r) => r['candidate']['candidate_id'] == row['candidate_id'])
            .firstOrNull
      : null;
  late final bool available =
      widget.candidate &&
      rows('candidates').any((r) => r['candidate_id'] == row['candidate_id']);
  late final bool shared = c.shareWorkToday;
  late final String original = row['text'] ?? row['quote'] ?? '';
  late final text = TextEditingController(text: original);
  late final note = TextEditingController(text: row['note']);
  late String kind = row['kind'];
  late String? project = row['project_id'], due = row['due'];
  bool editing = false, holding = false, busy = false;
  String? review, error;
  bool get question => kind == 'question';
  bool get writing => widget.creating || editing;

  Iterable<WorkRow> rows(String key) => (view[key] as List).cast<WorkRow>();
  String owner(String? id) =>
      id == null ? '所属未定' : c.repository?.projects[id]?.title ?? id;
  String get title => widget.creating
      ? (question ? '問いを追加' : 'やることを追加')
      : widget.candidate
      ? (row['title'] ?? clip(original, 46))
      : clip(original, 46);
  WorkRow get answer => {
    'candidate_id': row['candidate_id'],
    'revision_id': row['source_ref']['revision'],
    'expected_revision': reply?['revision'] ?? 0,
  };
  WorkRow get target => {
    'item_id': row['item_id'],
    'expected_revision': row['revision'],
  };
  WorkRow get lifecycle => {
    ...target,
    if (row['series_id'] != null)
      'expected_series_revision': rows('series')
          .where((s) => s['series_id'] == row['series_id'])
          .firstOrNull?['revision'],
  };

  @override
  void dispose() {
    text.dispose();
    note.dispose();
    super.dispose();
  }

  bool get current =>
      c.location?.identity == vault &&
      c.work.view.generation == generation &&
      !c.work.view.updating;
  bool get needsReview {
    if (!widget.candidate) return false;
    final result = correctionFor(row['source_ref']);
    return result.old || result.pending;
  }

  bool can(String action) =>
      current &&
      !needsReview &&
      !busy &&
      c.work.view.can(action) &&
      !c.work.blocked(row);
  String? check(WorkRow command) =>
      workChangeError(command, widget.screen, c.work.view.actions);

  void verify() {
    if (!current || needsReview || shared != c.shareWorkToday) {
      throw StateError('表示や共有設定が変わりました。入力内容を控えてから開き直してください。');
    }
  }

  // 編集と直接追加は、保存に失敗しても閉じない。再送で別の世代に書き込まない。
  Future<void> submit(
    WorkRow command, {
    bool local = false,
    bool toggle = false,
  }) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final told = NoticeTarget(context);
    try {
      verify();
      if (toggle) {
        await c.setLocalWorkToday(
          row['item_id'],
          command['action'] == 'select',
        );
      } else {
        await c.sendWork(command, generation, localToday: local);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = HubController.message(e);
        });
      } else {
        told.failure(e);
      }
    }
  }

  Future<void> advice({bool manual = false}) async {
    var saved = false;
    Future<void> send(WorkRow cmd) async {
      verify();
      await c.sendWork(cmd, generation);
      saved = true;
    }

    if (manual) {
      await showWorkOptions(context, c, row, send);
    } else {
      await showWorkAdvice(context, c, row, send);
    }
    if (saved && mounted) Navigator.pop(context);
  }

  Future<void> confirm(WorkRow cmd, String label, String body) async {
    if (await askBefore(context, label, body, label) && mounted) {
      await submit(cmd);
    }
  }

  Future<void> link() async {
    final matches = rows('items').where(
      (item) =>
          item['kind'] == row['kind'] &&
          item['legacy'] != true &&
          const ['open', 'held'].contains(item['state']),
    );
    final selected = await showForm<WorkRow>(
      context,
      (ctx) => HubAlertDialog(
        title: const Text('既存の項目に関連付け'),
        onClose: () => Navigator.pop(ctx),
        content: SizedBox(
          width: 520,
          child: DialogScroll(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (matches.isEmpty) const Text('同じ種類の、関連付けられる項目がありません。'),
                for (final item in matches)
                  ListTile(
                    title: Text(item['text']),
                    subtitle: Text(owner(item['project_id'])),
                    enabled: !c.work.blocked(item),
                    onTap: () => Navigator.pop(ctx, item),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('やめる'),
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    await confirm(
      {
        'action': 'link',
        ...answer,
        'item_id': selected['item_id'],
        'expected_item_revision': selected['revision'],
      },
      '関連付ける',
      '「$original」を「${selected['text']}」（${owner(selected['project_id'])}）の根拠に加えます。新しい項目は作りません。',
    );
  }

  void accept(bool today) {
    submit({
      'action': 'accept',
      ...answer,
      'project_id': project,
      'kind': kind,
      'text': text.text.trim(),
      if (today && shared) 'today': view['day'],
    }, local: today && !shared);
  }

  void save() {
    final value = text.text.trim();
    final memo = note.text.trim();
    if (widget.creating) {
      submit({
        'action': 'create',
        'kind': kind,
        'text': value,
        'project_id': project,
      });
    } else {
      submit({
        'action': 'edit',
        ...target,
        if (value != original) 'text': value,
        if (project != row['project_id']) 'project_id': project,
        if (memo != (row['note'] ?? '')) 'note': memo.isEmpty ? null : memo,
        if (due != row['due']) 'due': due,
      });
    }
  }

  Widget date(
    String label,
    String? value,
    ValueChanged<String?> update,
  ) => Wrap(
    children: [
      TextButton(
        onPressed: busy
            ? null
            : () async {
                final picked = await pickDay(context, help: label, day: value);
                if (mounted && picked != null) setState(() => update(picked));
              },
        child: Text('$label　${value ?? '指定なし'}'),
      ),
      if (value != null)
        TextButton(
          onPressed: busy ? null : () => setState(() => update(null)),
          child: Text('$labelを外す'),
        ),
    ],
  );

  Iterable<Widget> fields() sync* {
    if (widget.candidate) {
      yield Wrap(
        spacing: 8,
        children: [
          for (final value in ['task', 'question'])
            ChoiceChip(
              key: Key('work-kind-$value'),
              label: Text(value == 'task' ? 'やること' : '問い'),
              selected: kind == value,
              onSelected: busy ? null : (_) => setState(() => kind = value),
            ),
        ],
      );
    }
    yield TextField(
      key: const Key('work-item-text'),
      controller: text,
      enabled: !busy,
      maxLines: null,
      keyboardType: TextInputType.text,
      decoration: InputDecoration(
        labelText: question ? '問いの文' : 'やることの文',
        helperText: '1行で入力',
      ),
    );
    final projects = <String>{
      ...List<String>.from(view['project_ids']),
      ?project,
    };
    yield DropdownButtonFormField<String>(
      key: const Key('work-project'),
      isExpanded: true,
      initialValue: project ?? '',
      decoration: const InputDecoration(labelText: '所属先'),
      items: [
        for (final id in <String?>[null, ...projects])
          DropdownMenuItem(
            value: id ?? '',
            child: Text(owner(id), overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: busy
          ? null
          : (value) => setState(() => project = value == '' ? null : value),
    );
    if (widget.candidate || widget.creating) return;
    yield TextField(
      controller: note,
      enabled: !busy,
      decoration: const InputDecoration(labelText: '本人の補足（任意）'),
    );
    yield date('期日', due, (d) => due = d);
    if (row['repeat'] != null && due == null) {
      yield entryNote(context, '期日を外すと繰り返しも終わります。');
    }
  }

  Iterable<Widget> proposal() sync* {
    yield entryNote(context, 'AIからの提案 ・ ${owner(row['project_id'])}');
    yield SelectableText(original);
    if (needsReview) {
      yield entryNote(context, '原文の編集が反映されてから、提案を確認してください。');
    }
    if (!available) {
      final undo = const ['accepted', 'linked'].contains(reply?['state']);
      final linked = reply?['state'] == 'linked';
      final item = rows('items')
          .where((i) => i['item_id'] == reply?['item_id'])
          .firstOrNull;
      final action = undo ? 'undo_accept' : 'restore';
      final command = {
        'action': action,
        ...answer,
        if (undo) 'expected_item_revision': item?['revision'],
      };
      final message = check(command);
      final label = undo
          ? (linked ? '関連付けを外す' : '採用を取り消す')
          : (reply == null ? '変更を確認して候補に戻す' : '見送った候補を戻す');
      if (item != null) {
        yield Text('${linked ? '関連付け先' : '採用した項目'}　${item['text']}');
      }
      if (message != null) yield entryNote(context, message);
      yield OutlinedButton(
        onPressed: can(action) && message == null
            ? () {
                if (undo) {
                  confirm(
                    command,
                    label,
                    linked
                        ? 'この提案の関連付けだけを外し、提案に戻します。'
                        : '「${item?['text']}」を本人の項目から外して、提案に戻します。',
                  );
                } else {
                  submit(command);
                }
              }
            : null,
        child: Text(label),
      );
      return;
    }
    if (editing) {
      yield* fields();
    } else {
      yield TextButton(
        key: const Key('work-adjust'),
        onPressed: can('accept') ? () => setState(() => editing = true) : null,
        child: const Text('種類・所属先を変更、文を編集'),
      );
    }
    yield FilledButton(
      key: const Key('work-accept'),
      onPressed: can('accept') ? () => accept(false) : null,
      child: Text(question ? '検討する' : 'やることにする'),
    );
    yield OutlinedButton(
      key: const Key('work-accept-today'),
      onPressed: can('accept') ? () => accept(true) : null,
      child: Text(question ? '検討に加えて今日選ぶ' : 'やることにして今日やる'),
    );
    yield entryNote(
      context,
      shared ? '今日の選択も共有します。' : '今日の選択はこの端末だけです。確定した項目は共有します。',
    );
    if (!editing) {
      if (question) {
        yield TextButton(
          onPressed: current && !needsReview && !busy && !c.work.blocked(row)
              ? advice
              : null,
          child: const Text('AIに相談'),
        );
      }
      yield TextButton(
        key: const Key('work-link'),
        onPressed: can('link') ? link : null,
        child: const Text('既存の項目に関連付け'),
      );
      yield TextButton(
        onPressed: can('dismiss')
            ? () => submit({'action': 'dismiss', ...answer})
            : null,
        child: const Text('見送る'),
      );
    }
  }

  Iterable<Widget> personal() sync* {
    final state = row['state'],
        open = state == 'open',
        held = state == 'held',
        closed = state == 'closed';
    final label = switch (state) {
      'held' => '保留中',
      'closed' => '結論なしで終了',
      'completed' => '完了',
      'cancelled' => '採用取り消し',
      'decided' => '決定済み',
      _ => question ? '検討中' : 'やること',
    };
    yield entryNote(context, '$label ・ ${owner(project)}');
    yield SelectableText(original);
    for (final (key, name) in [
      ('due', '期日'),
      ('review_on', '見直す日'),
      ('note', '本人の補足'),
      ('waiting_for', '返事待ち'),
      ('delegated_to', '依頼先'),
      ('milestone', '節目'),
    ]) {
      if (row[key] != null) yield Text('$name　${row[key]}');
    }
    final options = List<String>.from(row['options'] ?? []);
    if (options.isNotEmpty) {
      yield Text('比較中の案 ${options.length}件');
      for (final option in options) {
        yield Text('・$option');
      }
    }
    if (row['legacy'] == true) {
      yield entryNote(context, '従来の項目です。操作は従来の画面から行ってください。');
      return;
    }
    if (holding) {
      yield date('見直す日', review, (d) => review = d);
      yield FilledButton(
        key: const Key('work-hold-submit'),
        onPressed: can('hold')
            ? () =>
                  submit({'action': 'hold', ...lifecycle, 'review_on': ?review})
            : null,
        child: const Text('保留にする'),
      );
      return;
    }
    if (open) {
      final chosen = shared
          ? rows(
              'picks',
            ).any((p) => p['item_id'] == row['item_id'] && p['carry'] != true)
          : c.work.local.contains(row['item_id']);
      final action = chosen ? 'unselect' : 'select';
      if (!(row['marks'] as List).contains('someday')) {
        yield OutlinedButton(
          key: const Key('work-toggle-today'),
          onPressed: (shared ? can(action) : current && !busy)
              ? () => submit({
                  'action': action,
                  ...target,
                  'day': view['day'],
                }, toggle: !shared)
              : null,
          child: Text(
            chosen
                ? '今日の選択から外す'
                : question
                ? '今日検討する'
                : '今日やる',
          ),
        );
        yield entryNote(context, shared ? '今日の選択も共有します。' : '今日の選択はこの端末だけです。');
      }
    }
    if (open || held) {
      yield TextButton(
        onPressed: can('edit') ? () => setState(() => editing = true) : null,
        child: const Text('文・所属先・期日を編集'),
      );
    }
    if (!question && open) {
      yield FilledButton(
        key: const Key('work-complete'),
        onPressed: can('complete')
            ? () => submit({'action': 'complete', ...target, 'due': ?due})
            : null,
        child: Text(row['repeat'] == null ? '完了にする' : '今回を完了にする'),
      );
    }
    if (question && (open || held)) {
      yield TextButton(
        onPressed: current && !needsReview && !busy && !c.work.blocked(row)
            ? advice
            : null,
        child: const Text('AIに相談'),
      );
      yield TextButton(
        onPressed: can('edit') ? () => advice(manual: true) : null,
        child: const Text('選択肢を編集'),
      );
      if (open) {
        yield TextButton(
          key: const Key('work-hold'),
          onPressed: can('hold') ? () => setState(() => holding = true) : null,
          child: const Text('保留'),
        );
      }
      if (held) {
        yield TextButton(
          onPressed: can('resume')
              ? () => submit({'action': 'resume', ...lifecycle})
              : null,
          child: const Text('検討を再開'),
        );
      }
      yield OutlinedButton(
        onPressed: can('close')
            ? () => confirm(
                {'action': 'close', ...lifecycle},
                '結論なしで閉じる',
                '結論は登録せず、検討を終了して履歴に残します。',
              )
            : null,
        child: const Text('結論なしで閉じる'),
      );
    }
    final reopen = {'action': 'reopen', ...lifecycle};
    final stale =
        closed &&
        workChangeError(reopen, widget.screen, const {'reopen'}) != null;
    if (stale) yield entryNote(context, 'その後の再検討や決定があるため、履歴だけを表示します。');
    if (closed || state == 'completed') {
      yield OutlinedButton(
        onPressed: can('reopen') && !stale ? () => submit(reopen) : null,
        child: Text(question ? '検討を再開' : 'やることに戻す'),
      );
    }
    if (question && widget.decide && (open || held || closed)) {
      yield FilledButton(
        onPressed: can('decide') && !stale
            ? () => Navigator.pop(context, true)
            : null,
        child: Text(closed ? '結論を追記' : '結論を記録'),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) => HubAlertDialog(
      title: Text(
        writing && !widget.candidate && !widget.creating ? '項目を編集' : title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onClose: busy ? null : () => Navigator.pop(context),
      step: (editing, holding, error),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (error != null || !current || c.work.blocked(row))
                Semantics(
                  liveRegion: true,
                  child: entryNote(
                    context,
                    error ??
                        (!current
                            ? '更新中か表示が変わりました。再度開いてください。'
                            : 'この項目は反映待ちです。'),
                    problem: true,
                  ),
                ),
              if (widget.candidate)
                ...proposal()
              else if (writing)
                ...fields()
              else
                ...personal(),
              if (!widget.creating && !editing && !holding) ...sources(),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: Text(writing || holding ? 'やめる' : '閉じる'),
        ),
        if (writing && !widget.candidate)
          FilledButton(
            key: const Key('work-save-item'),
            onPressed: can(widget.creating ? 'create' : 'edit') ? save : null,
            child: Text(
              widget.creating ? (question ? '検討に加える' : 'やることにする') : '変更を保存',
            ),
          ),
      ],
    ),
  );
}
