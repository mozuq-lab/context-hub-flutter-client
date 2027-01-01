import 'intake_features.dart';
import 'repository.dart' show HubRepository;

import 'package:unorm_dart/unorm_dart.dart' as unicode;

/// アプリの説明（`docs/guide/`）を、場面ごとの文書のまま読む。文書をアプリに同梱し、画面用の写しは持たない。
/// 1つの説明は「見出し・使う画面と必要な本体の対応・本文」の決まった形にする。
///
/// ```markdown
/// ## 見出し
///
/// <!-- open: next, item; needs: effort -->
///
/// 本文
/// ```
///
/// `open`は使う画面（[guidePages]の名前。先頭が「この画面を開く」の行き先で、残りはその画面の「?」にも出す）、
/// `needs`は必要な本体の対応（[guideNeeds]の名前。要らなければ省く）。

/// 場面の文書。並びがそのまま画面の並びになる。
const guideScenes = [
  'write',
  'find',
  'next',
  'schedule',
  'people-and-ai',
  'projects',
  'review',
  'device',
];

/// 同梱する文書の場所。
String guideAsset(String scene) => 'docs/guide/$scene.md';

/// 文書の中の相対リンクの先（アプリからは、公開しているリポジトリの同じ文書を開く）。
final _guideBase = Uri.parse(
  'https://github.com/mozuq-lab/context-hub-flutter-client/blob/main/docs/guide/',
);

/// 説明の`open`に書ける画面。[target]は開く画面（開くものを選んでから使う画面は、選ぶ一覧を開く）。
const guidePages = <String, ({String label, String target})>{
  'home': (label: '今日', target: 'home'),
  'next': (label: '次の一手', target: 'next'),
  'review': (label: '確認', target: 'review'),
  'candidates': (label: '候補の一覧', target: 'candidates'),
  'recent': (label: '記録', target: 'recent'),
  'digest': (label: 'この7日間', target: 'digest'),
  'weekly': (label: '週次レビュー', target: 'weekly'),
  'days': (label: '月と年のふりかえり', target: 'days'),
  'ideas': (label: 'アイデア', target: 'ideas'),
  'search': (label: '記録を探す', target: 'search'),
  'intake': (label: '送ったものの一覧', target: 'intake'),
  'someday': (label: 'いつかやる', target: 'someday'),
  'people': (label: '人', target: 'people'),
  'projects': (label: 'プロジェクト', target: 'projects'),
  'recents': (label: '最近開いたもの', target: 'recents'),
  'basket': (label: '文脈かご', target: 'basket'),
  'ask': (label: 'AIに聞く', target: 'ask'),
  'research': (label: '調べてまとめる', target: 'research'),
  'settings': (label: '設定', target: 'settings'),
  // 開くものを選んでから使う画面。
  'project': (label: 'プロジェクト（プロジェクトを選ぶ）', target: 'projects'),
  'shelf': (label: '資料（プロジェクトを選ぶ）', target: 'projects'),
  'record': (label: '記録（メモを選ぶ）', target: 'recent'),
  // 入力の画面。
  'capture': (label: 'メモを書く', target: 'capture'),
  'action': (label: '次の一手を足す', target: 'action'),
  'guided': (label: 'AIと考える', target: 'guided'),
};

/// 説明の`needs`に書ける、必要な本体の対応と、今の本体で使えるかの判定。
final guideNeeds = <String, bool Function(IntakeFeatures)>{
  'aboutItem': (f) => f.aboutItem,
  'actionQuestions': (f) => f.actionQuestions,
  'actions': (f) => f.actions,
  'agenda': (f) => f.agenda,
  'answerUndo': (f) => f.answerUndoKinds.any(f.undoes),
  'areas': (f) => f.areas,
  'ask': (f) => f.ask,
  'blocks': (f) => f.blocks,
  'concerns': (f) => f.concerns,
  'contexts': (f) => f.contexts,
  'continues': (f) => f.continues,
  'dayClose': (f) => f.dayClose,
  'dayStart': (f) => f.dayStart != null,
  'decided': (f) => f.decided,
  'decisionChecks': (f) => f.decisionChecks,
  'decisions': (f) => f.decisions,
  'delegation': (f) => f.delegation,
  'dueLoad': (f) => f.dueLoad != null,
  'effort': (f) => f.effort,
  'excerpts': (f) => f.excerpts,
  'firmness': (f) => f.firmness,
  'goals': (f) => f.goals,
  'happenedOn': (f) => f.happenedOn,
  'ideaClose': (f) => f.ideaClose,
  'itemReferences': (f) => f.itemReferences,
  'keywordHints': (f) => f.keywordHints,
  'memoSplits': (f) => f.memoSplits,
  'metrics': (f) => f.metrics,
  'milestones': (f) => f.milestones,
  'notDoing': (f) => f.notDoing,
  'options': (f) => f.options,
  'organizeRetry': (f) => f.organizeRetry,
  'organizeSkip': (f) => f.organizeSkip,
  'periods': (f) => f.periods,
  'people': (f) => f.people,
  'policyKeep': (f) => f.policyKeep,
  'preferences': (f) => f.preferences,
  'progress': (f) => f.progress,
  'projectCurrent': (f) => f.projectCurrent,
  'projectOutcome': (f) => f.projectOutcome != null,
  'projectResume': (f) => f.projectResume,
  'promise': (f) => f.promise,
  'questionAnswers': (f) => f.questionAnswers,
  'repeat': (f) => f.repeat,
  'research': (f) => f.research,
  'memoResearch': (f) => f.memoResearch,
  'revisits': (f) => f.revisits,
  'someday': (f) => f.someday,
  'steps': (f) => f.steps,
  'todayPicks': (f) => f.todayPicks,
  'unassignedItems': (f) => f.unassignedItems,
  'unfold': (f) => f.unfold,
  'wait': (f) => f.wait,
  'waitReplies': (f) => f.waitReplies,
  'weeklyReview': (f) => f.weeklyReview,
};

/// 1つの説明。[pages]は[guidePages]の、[needs]は[guideNeeds]の名前。
class GuideEntry {
  GuideEntry({
    required this.scene,
    required this.title,
    required this.body,
    required this.pages,
    required this.needs,
  });
  final String scene, title, body;
  final List<String> pages;
  final String? needs;

  late final String _title = _fold(title), _text = '$_title\n${_fold(body)}';

  /// 「この画面を開く」の行き先。
  ({String label, String target}) get page => guidePages[pages.first]!;

  /// 今の本体で使えるか。本体の対応が要らなければnull。
  bool? available(IntakeFeatures features) => switch (needs) {
    final String need => guideNeeds[need]!(features),
    null => null,
  };
}

/// 場面ごとの説明。
typedef GuideScene = ({
  String id,
  String title,
  String lead,
  List<GuideEntry> entries,
});

String _fold(String text) => unicode.nfkc(text).toLowerCase();

final _meta = RegExp(
  r'^<!-- open: ([a-z]+(?:, [a-z]+)*)(?:; needs: ([A-Za-z]+))? -->$',
);

/// 場面の文書を読む。形が違うところは[FormatException]にする（同梱した文書なので、テストで見つける）。
GuideScene parseGuideScene(String id, String source) {
  final parts = source
      .replaceAll('\r\n', '\n')
      .split(RegExp(r'^## ', multiLine: true));
  final head = parts.first.trim().split('\n');
  if (!head.first.startsWith('# ')) throw FormatException('題がありません: $id');
  final entries = <GuideEntry>[];
  for (final part in parts.skip(1)) {
    final lines = part.split('\n');
    final title = lines.first.trim();
    final rest = lines.skip(1).skipWhile((l) => l.trim().isEmpty).toList();
    final meta = rest.isEmpty ? null : _meta.firstMatch(rest.first.trim());
    if (meta == null) throw FormatException('使う画面がありません: $id「$title」');
    final pages = meta.group(1)!.split(', '), needs = meta.group(2);
    for (final p in pages) {
      if (!guidePages.containsKey(p)) {
        throw FormatException('知らない画面です: $id「$title」 $p');
      }
    }
    if (needs != null && !guideNeeds.containsKey(needs)) {
      throw FormatException('知らない本体の対応です: $id「$title」 $needs');
    }
    final body = rest.skip(1).join('\n').trim();
    if (title.isEmpty || body.isEmpty) {
      throw FormatException('本文がありません: $id「$title」');
    }
    entries.add(
      GuideEntry(
        scene: id,
        title: title,
        body: _absoluteLinks(body),
        pages: pages,
        needs: needs,
      ),
    );
  }
  return (
    id: id,
    title: head.first.substring(2).trim(),
    lead: head.skip(1).join('\n').trim(),
    entries: entries,
  );
}

/// 相対リンクを、公開しているリポジトリの文書へのリンクにする（アプリの中には、ほかの文書がない）。
String _absoluteLinks(String text) => text.replaceAllMapped(
  RegExp(r'\]\((?!https?://)([^)\s]+)\)'),
  (m) => '](${_guideBase.resolve(m.group(1)!)})',
);

/// 説明を言葉で絞り込む。「記録を探す」と同じ表記のそろえ方で、空白で区切った語をすべて含むものを残す。
/// 題に語があるものを先に並べ、同じ中では文書の順のままにする。
List<GuideEntry> searchGuide(List<GuideScene> scenes, String query) {
  final tokens = HubRepository.searchTokens(query);
  final all = [for (final s in scenes) ...s.entries];
  if (tokens.isEmpty) return all;
  final hits = [
    for (final e in all)
      if (tokens.every(e._text.contains)) e,
  ];
  bool titled(GuideEntry e) => tokens.any(e._title.contains);
  return [...hits.where(titled), ...hits.where((e) => !titled(e))];
}

/// 主な画面の中にあるところの名前と、その画面の名前。「人」は、人の画面で説明するので入れない。
const guideInside = {
  'search': 'recent',
  'recents': 'recent',
  'ideas': 'recent',
  'ask': 'recent',
  'research': 'recent',
  'weekly': 'digest',
};

/// [page]の画面で使う説明（画面の見出しの「?」）。[page]はアプリの画面の名前（`project:…`・`person:…`・`shelf:…`を含む）。
/// 主な画面では、その中にあるところ（[guideInside]）の説明も一緒に並べる。
List<GuideEntry> guideFor(List<GuideScene> scenes, String page) {
  final name = guidePageOf(page);
  bool here(String at) => at == name || guideInside[at] == name;
  final all = [
    for (final s in scenes)
      for (final e in s.entries)
        if (e.pages.any(here)) e,
  ];
  // その画面が主な行き先の説明を先に並べる。
  return [
    ...all.where((e) => here(e.pages.first)),
    ...all.where((e) => !here(e.pages.first)),
  ];
}

/// アプリの画面の名前を、説明の`open`の名前にする。
String guidePageOf(String page) => switch (page.split(':')) {
  ['project', _, ...] => 'project',
  ['person', _, ...] => 'people',
  ['shelf', _, ...] => 'shelf',
  _ => page,
};
