import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/people.dart';
import '../../core/rebase.dart';
import '../labels.dart' show dayOffsetLabel;
import '../parts.dart';

/// 日付の欄の下に並べる、よく使う日の札（今日・昨日・3日前・1週間前）。
Widget _sinceChips(String prefix, void Function(String day) pick) => Wrap(
  spacing: 6,
  runSpacing: 6,
  children: [
    for (final (label, days) in const [
      ('今日', 0),
      ('昨日', -1),
      ('3日前', -3),
      ('1週間前', -7),
    ])
      if (addScheduleDays(hubToday(), days) case final day)
        ActionChip(
          key: Key('$prefix-since-$days'),
          label: Text(dayOffsetLabel(label, days)),
          onPressed: () => pick(day),
        ),
  ],
);

/// 今日までの実在する日か。問題があれば理由を返す。
String? _sinceProblem(String value, String what) {
  if (!validScheduleDate(value)) {
    return 'YYYY-MM-DDの実在する日で入力してください（2000〜2099年）。';
  }
  return value.compareTo(hubToday()) > 0 ? '$whatに先の日付は付けられません。' : null;
}

/// 書き直した「頼まれたこと」と、書いたときに見ていた項目。
typedef PromiseEdit = Edit<NowItemRef, PromiseMark>;

/// 書き直した欄だけを、その後に別の端末などで変わった、今の項目[now]の印に重ねる（頼んだ人は、登録した人か名前のどちらか1つ）。
PromiseMark rebasePromise(PromiseEdit edit, NowItemRef now) => rebaseFields(
  edit.seen.promiseMark,
  edit.next,
  now.promiseMark,
  (seen, next, now) {
    final (person, who) = rebaseValue(
      (seen.person, seen.who),
      (next.person, next.who),
      (now.person, now.who),
    );
    return (
      since: rebaseValue(seen.since, next.since, now.since),
      person: person,
      who: who,
    );
  },
);

/// 「頼まれたこと」の相手と頼まれた日を入力する。相手は登録した人を選ぶか、登録していない人の名前を書く。
/// 結果は[PromiseEdit]で、personとwhoのどちらか1つだけが入る。
class PromiseDialog extends StatefulWidget {
  const PromiseDialog({
    super.key,
    required this.item,
    required this.people,
    this.initial,
    this.whoMaxChars = 40,
  });
  final NowItemRef item;

  /// 最初に入れておく、前に書いた内容（`sendWritten`）。nullなら項目の今の内容。
  final PromiseMark? initial;

  /// 選べる登録した人（登録の並び順）。
  final List<HubPerson> people;

  /// 登録していない相手の名前の文字数の上限（本体の`item_promises.who_max_chars`）。
  final int whoMaxChars;
  @override
  State<PromiseDialog> createState() => _PromiseDialogState();
}

class _PromiseDialogState extends State<PromiseDialog> {
  late final PromiseMark _start =
      widget.initial ??
      widget.item.promiseMark ??
      (since: hubToday(), person: null, who: null);
  late String? person = _start.person;
  late final who = TextEditingController(text: _start.who ?? ''),
      since = TextEditingController(text: _start.since);

  @override
  void dispose() {
    who.dispose();
    since.dispose();
    super.dispose();
  }

  String? get whoValue =>
      person != null || who.text.trim().isEmpty ? null : who.text.trim();
  String? get whoProblem {
    final v = whoValue;
    return v == null || (validWaitWho(v) && v.length <= widget.whoMaxChars)
        ? null
        : '1行・${widget.whoMaxChars}文字以内で入力してください。';
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item,
        sinceValue = since.text.trim(),
        sinceProblem = _sinceProblem(sinceValue, '頼まれた日'),
        hasFrom = person != null || whoValue != null,
        valid = hasFrom && whoProblem == null && sinceProblem == null,
        next = (since: sinceValue, person: person, who: whoValue);
    return HubAlertDialog(
      key: const Key('promise-dialog'),
      title: Text(item.promised ? '頼まれたことを変える' : '頼まれたことにする'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.shown,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              Text('頼んだ人', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 6),
              if (widget.people.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in widget.people)
                      ChoiceChip(
                        key: Key('promise-person-${p.id}'),
                        label: Text(p.name),
                        selected: person == p.id,
                        onSelected: (on) =>
                            setState(() => person = on ? p.id : null),
                      ),
                  ],
                ),
              TextField(
                key: const Key('promise-who'),
                controller: who,
                enabled: person == null,
                decoration: InputDecoration(
                  counterText:
                      '${who.text.trim().length}/${widget.whoMaxChars}',
                  labelText: widget.people.isEmpty
                      ? '名前'
                      : '登録していない人の名前（登録した人を選ばないとき）',
                  hintText: '例: 山田さん',
                  errorText: whoProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('promise-since'),
                controller: since,
                decoration: InputDecoration(
                  labelText: '頼まれた日',
                  hintText: 'YYYY-MM-DD',
                  errorText: sinceProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 6),
              _sinceChips('promise', (day) => setState(() => since.text = day)),
              const SizedBox(height: 12),
              Text(
                '人から頼まれて、自分が返すものです。「次の一手」の「頼まれたこと」にまとまり、登録した人ならその人の画面の先頭にも載ります。返すと言った日は「期日を付ける」で付けてください。相手の名前は、AIに渡す文章には載りません。',
                style: noteStyle(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('promise-submit'),
          onPressed: valid && next != item.promiseMark
              ? () => Navigator.pop<PromiseEdit>(context, (
                  seen: item,
                  next: next,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

/// 書き直した「AIに任せる」（任せた日・相手のAI・頼むときのひとこと）と、書いたときに見ていた項目。
typedef DelegationEdit = Edit<NowItemRef, DelegationMark>;

/// 書き直した欄だけを、その後に別の端末などで変わった、今の項目[now]の印に重ねる。
DelegationMark rebaseDelegation(DelegationEdit edit, NowItemRef now) =>
    rebaseFields(
      edit.seen.delegationMark,
      edit.next,
      now.delegationMark,
      (seen, next, now) => (
        since: rebaseValue(seen.since, next.since, now.since),
        to: rebaseValue(seen.to, next.to, now.to),
        note: rebaseValue(seen.note, next.note, now.note),
      ),
    );

/// 「AIに任せる」の相手のAI・頼むときのひとこと・任せた日を入力する。相手とひとことは任意。結果は[DelegationEdit]。
class DelegationDialog extends StatefulWidget {
  const DelegationDialog({
    super.key,
    required this.item,
    this.initial,
    this.toMaxChars = delegationToChars,
    this.noteMaxChars = delegationNoteChars,
  });
  final NowItemRef item;

  /// 最初に入れておく、前に書いた内容（`sendWritten`）。nullなら項目の今の内容。
  final DelegationMark? initial;

  /// 相手とひとことの文字数の上限（本体の`item_delegations`）。
  final int toMaxChars, noteMaxChars;
  @override
  State<DelegationDialog> createState() => _DelegationDialogState();
}

class _DelegationDialogState extends State<DelegationDialog> {
  late final DelegationMark _start =
      widget.initial ??
      widget.item.delegationMark ??
      (since: hubToday(), to: null, note: null);
  late final to = TextEditingController(text: _start.to ?? ''),
      note = TextEditingController(text: _start.note ?? ''),
      since = TextEditingController(text: _start.since);

  @override
  void dispose() {
    to.dispose();
    note.dispose();
    since.dispose();
    super.dispose();
  }

  String? valueOf(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();
  String? problemOf(TextEditingController c, int max) {
    final v = valueOf(c);
    return v == null || validDelegationText(v, max)
        ? null
        : '1行・$max文字以内で入力してください。';
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item,
        sinceValue = since.text.trim(),
        sinceProblem = _sinceProblem(sinceValue, '任せた日'),
        toProblem = problemOf(to, widget.toMaxChars),
        noteProblem = problemOf(note, widget.noteMaxChars),
        valid =
            toProblem == null && noteProblem == null && sinceProblem == null,
        next = (since: sinceValue, to: valueOf(to), note: valueOf(note));
    return HubAlertDialog(
      key: const Key('delegation-dialog'),
      title: Text(item.delegated ? 'AIへの任せ方を変える' : 'AIに任せる'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.shown,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('delegation-to'),
                controller: to,
                decoration: InputDecoration(
                  counterText: '${to.text.trim().length}/${widget.toMaxChars}',
                  labelText: '任せる相手（任意）',
                  hintText: '例: codex・Claude Code',
                  errorText: toProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('delegation-note'),
                controller: note,
                decoration: InputDecoration(
                  counterText:
                      '${note.text.trim().length}/${widget.noteMaxChars}',
                  labelText: '頼むときのひとこと（任意）',
                  hintText: '例: 候補を3つ挙げて比べる',
                  helperText: '任されたAIだけが読みます。AIに渡す文章にも、メモを読み取るAIに渡す資料にも載りません。パスワードなどは書かないでください。',
                  helperMaxLines: 3,
                  errorText: noteProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('delegation-since'),
                controller: since,
                decoration: InputDecoration(
                  labelText: '任せた日',
                  hintText: 'YYYY-MM-DD',
                  errorText: sinceProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 6),
              _sinceChips(
                'delegation',
                (day) => setState(() => since.text = day),
              ),
              const SizedBox(height: 12),
              Text(
                '印を付けても、AIが自動で作業を始めることはありません。AIエージェントに「任せた項目をやって」と頼むと、エージェントは任された項目だけを読みます。済んだら、自分で完了にしてください。',
                style: noteStyle(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('delegation-submit'),
          onPressed: valid && next != item.delegationMark
              ? () => Navigator.pop<DelegationEdit>(context, (
                  seen: item,
                  next: next,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}
