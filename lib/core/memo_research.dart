import 'models.dart' show researchQuestionChars;

/// メモからの調べもの（本体の`packages/core/src/research-memo.ts`と同じ規則）。メモの最初に決まった印
/// （「調べて:」「#調べて」「【調べて】」など）を付けると、本体がメモを保存したうえで「調べてまとめる」の依頼にもする。
/// 言い方（「〜を調べて欲しい」）では見分けない。本体の`rule-cases.json`の同じ例で`test/rule_cases_test.dart`が突き合わせる。

/// メモの最初の印。「調べて:」「調べて：」、1行目が「調べて」だけ、「【調べて】」、「#調べて」「＃調べて」（後に空白・コロン・改行が続くもの）。
/// 「しらべて」も同じ。印の前に置けるのは空白（全角空白などを含む）だけ。
final _marker = RegExp(
  r'^\s*(?:(?:調べて|しらべて)[^\S\n]*(?:[:：]|\n|$)|【(?:調べて|しらべて)】[^\S\n]*[:：]?|[#＃](?:調べて|しらべて)(?=\s|[:：]|$)[^\S\n]*[:：]?)',
  unicode: true,
);

/// メモの最初に調べものの印があるか。あれば、印の終わりの位置（UTF-16）を返す。
int? memoResearchMarker(String text) => _marker.firstMatch(text)?.end;

final _placeholder = RegExp(r'\[伏せ字:[^\]\n]{0,40}\]');
final _askWords = RegExp(r'調べといて|調べて|しらべて');
final _fillers = RegExp(
  r'この件|その件|あの件|これら|それら|これ|それ|あれ|ここ|そこ|あそこ|この|その|あの|ちょっと|ぜひ|是非|詳しく|くわしく|について|のこと|お願いします|お願い|します|ください|下さい|ほしい|欲しい|です|ます',
);
final _separators = RegExp(r'[\s\p{P}\p{S}]+', unicode: true);
final _particle = RegExp(r'^[をはがもにでとねよかのへ]$');

/// 頼みの言葉・指示語・つなぎの語・伏せ字・記号・助詞だけの断片を除いて、調べる中身が残るか（「調べて: これ」だけのメモは依頼にしない）。
bool memoResearchHasSubject(String question) => question
    .replaceAll(_placeholder, ' ')
    .replaceAll(_askWords, ' ')
    .replaceAll(_fillers, ' ')
    .split(_separators)
    .any((t) => t.isNotEmpty && !_particle.hasMatch(t));

/// ECMAScriptの`\s`（DartのtrimはU+0085も除くので、本体と答えをそろえるため1文字ずつ確かめる）。
final _space = RegExp(r'\s', unicode: true);

String _strip(String value) {
  var start = 0, end = value.length;
  while (start < end && _space.hasMatch(value[start])) {
    start++;
  }
  while (end > start && _space.hasMatch(value[end - 1])) {
    end--;
  }
  return value.substring(start, end);
}

/// 先頭から[limit]単位（UTF-16）までを切り出す。切れ目が絵文字などの途中（サロゲートの組の間）にあれば、その文字を含めない。
String _clip(String text, int limit) {
  if (text.length <= limit) return text;
  final high = text.codeUnitAt(limit - 1), low = text.codeUnitAt(limit);
  final split =
      high >= 0xd800 && high <= 0xdbff && low >= 0xdc00 && low <= 0xdfff;
  return text.substring(0, split ? limit - 1 : limit);
}

/// 印を付けたメモから作る依頼の文。印の後の本文（前後の空白を除き、500文字まで）。印がなければメモ全体（500文字まで）。
/// 印は1つだけ除く。本体は、メモ全体を伏せ字にしてから同じ規則で作る。
String memoResearchQuestion(String text) => _strip(
  _clip(_strip(text.substring(memoResearchMarker(text) ?? 0)), researchQuestionChars),
);

/// アプリが書くメモの作業ツールの名前（本体の`CLIENT_TOOL`。本体はこれだけをAIのメモとして見分けない）。
const memoResearchClientTool = 'context-hub-client';

const _aiSources = {'mac-agent', 'linux-agent', 'windows-agent', 'ai-agent'};

/// 依頼の欄[m]が、本体が最初の印を見るメモか（本体の`memoResearchRequest`と同じ除外。`research`の欄は見ない）。
/// 資料・調べた結果から作るメモ・質問に答えてまとめるメモ・作業記録の下書き・AIが書いたメモは、印があっても依頼にしない。
bool memoResearchEligible(Map<String, dynamic> m) {
  final meta = m['meta'], tool = m['tool'];
  return m['operation'] == 'capture' &&
      m['kind'] == 'memo' &&
      m['reference'] != true &&
      !(meta is Map &&
          (meta.containsKey('research_id') ||
              meta['capture_mode'] == 'guided' ||
              meta.containsKey('git_draft'))) &&
      (tool == null || tool == memoResearchClientTool) &&
      !_aiSources.contains(m['source']);
}
