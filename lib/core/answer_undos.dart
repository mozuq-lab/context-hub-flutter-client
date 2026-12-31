import 'json_record.dart';
import 'models.dart';

/// 反映された答えを取り消した記録の置き場（本体の`answer-undos.ts`。1つの答えに1件で、ファイルの名前は答えの記録のID）。
final answerUndoPathPattern = RegExp(
  r'^90_system/answer-undos/((?:APR|PAPR|HDM|WREP|OCC|DCK)-[0-9A-HJKMNP-TV-Z]{26})\.json$',
);

/// 取り消しで足した記録（前の期日・手順・答え合わせの日に戻した記録）なら、取り消した答えの記録のID。
String? undoneAnswerOf(Object? sourceEventId) {
  const mark = 'answer-undo:';
  return sourceEventId is String && sourceEventId.startsWith(mark)
      ? sourceEventId.substring(mark.length)
      : null;
}

/// 反映された答えを取り消した記録。
class AnswerUndo {
  const AnswerUndo({
    required this.answerId,
    required this.at,
    this.candidates = const {},
  });
  final String answerId;
  final DateTime at;

  /// 出し直した候補（外した候補のID → 同じ中身の新しい候補のID）。候補を外した答えだけ。
  final Map<String, String> candidates;

  static final _candidateId = RegExp(r'^P?CAN-[0-9A-HJKMNP-TV-Z]{26}$');

  /// 記録の本文を読む。形が違えば[RecordFormatException]（上位の版は呼び出し側が先に区別する）。
  factory AnswerUndo.read(JsonRecord r, String id) {
    r.requireVersion(1);
    r.check('answer_id', r['answer_id'] == id);
    r.check('kind', r['kind'] == AnswerKind.of(id).code);
    return AnswerUndo(
      answerId: id,
      at: r.time('created_at'),
      candidates: {
        if (r.has('candidates'))
          for (final c in r.records('candidates', max: 100))
            c.str('from', pattern: _candidateId): c.str(
              'to',
              pattern: _candidateId,
            ),
      },
    );
  }
}
