part of '../models.dart';

/// 候補を指す、置き場（プロジェクトIDか`_unassigned`）と項目キー。
typedef CandidateTarget = ({String scope, String key});

/// NOWの「提案」の行（項目一覧の`proposals`の1件）。[key]は、「やらない」と断る依頼で指す。
/// 「提案」の行は項目一覧の`items`に載らないので、ほかの依頼（完了・期日など）では指せない。
class ListedProposal {
  const ListedProposal({
    required this.key,
    required this.text,
    required this.inputId,
  });
  final String key, text, inputId;

  /// 項目一覧の`proposals`。形の合わないものは飛ばす（その行を断れないだけで、一覧は読む）。
  static List<ListedProposal> parseAll(Object? raw) => [
    if (raw is List)
      for (final r in raw.take(500))
        if (r
            case {
              'key': final String key,
              'text': final String text,
              'input_id': final String input,
            }
            when _itemKeyPattern.hasMatch(key) &&
                _inputIdPattern.hasMatch(input))
          ListedProposal(key: key, text: text, inputId: input),
  ];
}

/// 「やらない」と断った候補（項目一覧の`declined`の1件）。[key]は、戻す依頼で指す。
class DeclinedCandidate {
  const DeclinedCandidate({
    required this.id,
    required this.key,
    required this.section,
    required this.text,
    required this.inputId,
    required this.at,
    this.gone = false,
  });

  /// [id]は断った記録のID、[section]は候補のあった欄（proposal・open・next）。
  final String id, key, section, text, inputId;
  final DateTime at;

  /// いまのAIの読み取りには、もうない候補（戻しても、一覧には現れない）。
  final bool gone;

  /// 一覧に出す文（強調やコードの印を除いたもの）。
  String get shown => plainInline(text);

  static DeclinedCandidate? _parse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'],
        key = raw['key'],
        section = raw['section'],
        text = raw['text'],
        input = raw['input_id'],
        at = raw['at'] is String ? DateTime.tryParse(raw['at']) : null;
    return id is String &&
            key is String &&
            _itemKeyPattern.hasMatch(key) &&
            const ['proposal', 'open', 'next'].contains(section) &&
            text is String &&
            input is String &&
            _inputIdPattern.hasMatch(input) &&
            at != null
        ? DeclinedCandidate(
            id: id,
            key: key,
            section: section as String,
            text: text,
            inputId: input,
            at: at,
            gone: raw['gone'] == true,
          )
        : null;
  }

  /// 項目一覧の`declined`（新しい順）。形の合わないものは飛ばす。
  static List<DeclinedCandidate> parseAll(Object? raw) => [
    if (raw is List)
      for (final r in raw.take(200)) ?_parse(r),
  ];
}

/// 「やらない」にした候補の1件。[way]は、元の一覧へ戻す方法。
class DroppedCandidate {
  const DroppedCandidate({
    required this.scope,
    required this.key,
    required this.shown,
    required this.at,
    required this.way,
  });
  final String scope, key, shown;

  /// 「やらない」にした日時（記録から分からなければnull）。
  final DateTime? at;
  final Reversal way;
}

final _itemKeyPattern = RegExp(r'^[a-f0-9]{64}$');
