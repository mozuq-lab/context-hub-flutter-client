import 'dart:convert';

import 'guided.dart' show guidedContextChars;
import 'models.dart';
import 'parser.dart' show clip;
import 'repository.dart';

/// 画面で本人が確かめる送信内容。メモは根拠の1件だけ。自分で足した問いなら、問いだけ。
typedef IdeaInput = ({String question, String memo});

IdeaInput ideaInput(HubRepository repo, String scope, String key) {
  final item = repo.itemsOf(scope)?.where((i) => i.key == key).firstOrNull;
  if (item == null ||
      item.section != 'open' ||
      item.resolved ||
      repo.itemRequestIdFor(key) != null ||
      repo.openReading(item)) {
    throw const FormatException('問いの状態が変わりました。表示を更新してから開き直してください。');
  }
  final policy = repo.secretPolicy;
  if (!policy.usable) throw FormatException(policy.problem!);
  String hide(String text) => policy.redactLines(policy.redact(text)).trim();
  final question = hide(item.text);
  if (question.isEmpty || question.length > guidedContextChars) {
    throw const FormatException('問いを1〜4000字で送れないため、案を出せません。');
  }
  if (item.action) return (question: question, memo: '');
  final input = item.inputId;
  final record = repo.inputRecord(input);
  if (record == null || record.pending || record.warnings.isNotEmpty) {
    throw const FormatException('もとのメモを読み取れません。同期と表示を確認してから開き直してください。');
  }
  final chain = repo.correctionChainOf(record.id);
  final first = chain?.first ?? record, latest = chain?.last ?? record;
  if (repo.correctionRequestIdForInput(input) != null ||
      repo.organizeSkipped(input) ||
      repo.organizeSkipped(latest.sourceId) ||
      latest.warnings.isNotEmpty) {
    throw const FormatException('編集が反映待ちか、読み取りの対象外のため、もとのメモを送れません。');
  }
  // AIの作業の記録や行動の本文は、メモとして渡さない。編集したときは編集前の種類も確かめる。
  if (first.kind != 'memo' ||
      first.origin != 'user-note' ||
      latest.origin != 'user-note' ||
      !const {'memo', 'correction'}.contains(latest.kind)) {
    return (question: question, memo: '');
  }
  // 先に全体を伏せてから抜粋する。長いときは、問いが出てきた所の少し前から。
  final body = hide(latest.body);
  if (body.isEmpty || body == question) return (question: question, memo: '');
  if (body.length <= guidedContextChars) {
    return (question: question, memo: body);
  }
  final at = body.indexOf(question);
  final offset = (at - guidedContextChars ~/ 2).clamp(
    0,
    body.length - guidedContextChars,
  );
  final start = clip(body, offset).length;
  final excerpt = clip(body.substring(start), guidedContextChars - 2);
  return (
    question: question,
    memo:
        '${start > 0 ? '…' : ''}$excerpt${start + excerpt.length < body.length ? '…' : ''}',
  );
}

/// AIが出した案。おすすめは比較のためだけのもので、選択肢を並べる依頼には含めない。
typedef OptionIdeas = ({
  List<ItemOption> choices,
  String recommended,
  String reason,
});

OptionIdeas parseOptionIdeas(String raw) {
  final data = jsonDecode(raw);
  if (data
      case {
        'choices': final List rows,
        'recommended': final String recommended,
        'reason': final String reason,
      }
      when data.length == 3 &&
          rows.length >= itemOptionsMin &&
          rows.length <= itemOptionsMax) {
    final choices = <ItemOption>[];
    for (final row in rows) {
      if (row
          case {
            'label': final String label,
            'pros': final String pros,
            'cons': final String cons,
          }
          when row.length == 3) {
        choices.add(ItemOption(label, pros: pros, cons: cons));
      }
    }
    if (choices.length == rows.length &&
        validOptionList(choices) &&
        choices.any((o) => o.label == recommended) &&
        validOptionText(reason, 200)) {
      return (choices: choices, recommended: recommended, reason: reason);
    }
  }
  throw const FormatException('案の形式を確認できません。');
}
