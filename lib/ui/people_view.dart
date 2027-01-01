import 'package:flutter/material.dart';
import '../core/people.dart';
import '../core/rebase.dart';
import 'notice_box.dart';
import 'parts.dart';

/// 書いた名前と呼び名[next]と、書いたときに見ていた人[seen]（登録のときはnull）。
typedef PersonEdit = ({HubPerson? seen, PersonDraft next});

/// 書いた名前と呼び名を、その後に別の端末などで変わった今の人[now]に合わせる（書き直していない名前は、今の名前にする）。
PersonDraft rebasePerson(PersonEdit edit, HubPerson? now) {
  final (:seen, :next) = edit;
  return seen == null || now == null
      ? next
      : PersonDraft(
          name: rebaseValue(seen.name, next.name, now.name),
          aliases: rebaseLines(seen.aliases, next.aliases, now.aliases),
        );
}

/// 人の登録と、名前・呼び名の変更。整えた内容（[PersonEdit]）を返し、依頼は呼び出し側が送る。
class PersonDialog extends StatefulWidget {
  const PersonDialog({
    super.key,
    this.person,
    this.initial,
    required this.people,
  });

  /// 変更する人。登録のときはnull。
  final HubPerson? person;

  /// 最初に入れておく、前に書いた内容（`sendWritten`）。nullなら今の名前と呼び名。
  final PersonDraft? initial;

  /// 登録済みの人（名前・呼び名の重なりを送る前に知らせるため）。
  final Iterable<HubPerson> people;
  @override
  State<PersonDialog> createState() => _PersonDialogState();
}

class _PersonDialogState extends State<PersonDialog> {
  late final name = TextEditingController(
        text: widget.initial?.name ?? widget.person?.name ?? '',
      ),
      aliases = TextEditingController(
        text: (widget.initial?.aliases ?? widget.person?.aliases ?? const [])
            .join('\n'),
      );

  PersonDraft get draft => PersonDraft(
    name: name.text,
    aliases: PersonDraft.splitNames(aliases.text),
  );

  @override
  void initState() {
    super.initState();
    for (final t in [name, aliases]) {
      t.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    name.dispose();
    aliases.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final next = draft, person = widget.person;
    final overlap = next.overlap(widget.people, except: person?.id);
    final problem =
        (name.text.trim().isEmpty ? null : next.problem) ??
        (overlap == null
            ? null
            : '名前か呼び名が「${overlap.name}」と重なります。同じ名前・呼び名を2人に付けることはできません。');
    final unchanged = person != null && next.sameAs(person);
    return HubAlertDialog(
      key: const Key('person-dialog'),
      title: Text(person == null ? '人を登録' : '${person.name}の名前と呼び名'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'メモに書く呼び方で登録すると、その名前が出てくる記録と、名前が出てくる未完了の次の一手・まだ決めていないことを、Mac miniが人ごとに集めます（AIは使いません）。同じ名前の別人や、名前を含む別の語も拾うことがあるため、呼び名は2文字以上にしてください。',
                style: noteStyle(context),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('person-name'),
                controller: name,
                autofocus: person == null,
                maxLength: PersonDraft.maxChars,
                decoration: const InputDecoration(
                  labelText: '名前',
                  hintText: '例: 田中さん',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('person-aliases'),
                controller: aliases,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: '呼び名（1行に1つ）',
                  hintText: '例: 田中\nTanaka',
                  helperText:
                      '読点（、）でも区切れます・${next.aliases.length}/${PersonDraft.maxAliases}件',
                ),
              ),
              const SizedBox(height: 12),
              if (problem != null)
                NoticeBox(problem, error: true)
              else
                Text(
                  '依頼は保存され、Mac miniで処理されると、次のAI読み取りから一覧が作られます。人の名前はこの端末と同期先のVaultにだけ残り、別のAIに渡す文章には含めません。',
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
          key: const Key('person-submit'),
          onPressed: next.problem != null || problem != null || unchanged
              ? null
              : () => Navigator.pop<PersonEdit>(context, (
                  seen: person,
                  next: next,
                )),
          child: Text(person == null ? '登録を依頼' : '変更を依頼'),
        ),
      ],
    );
  }
}
