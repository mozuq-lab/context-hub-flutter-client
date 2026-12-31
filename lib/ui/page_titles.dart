import '../core/intake_features.dart' show unassignedScope;

/// 左の並びと下のタブに置く、主な画面。この順に⌘1〜5を当てる。ほかの画面は、ここから開く。
const hubMainPages = ['home', 'review', 'next', 'recent', 'projects'];

/// 上の帯を付けず、画面が自分で見出しを書くか。ほかの画面では、上の帯に題名と、前の画面へ戻る印を出す。
bool hubOwnHead(String page) =>
    hubMainPages.contains(page) ||
    page == 'digest' ||
    page == 'days' ||
    page == 'basket' ||
    page == 'someday' ||
    page == 'intake' ||
    page == 'candidates' ||
    hubDetailPageTitles.keys.any(page.startsWith);

/// 本文の領域に出す画面（`HubController.openPage`に渡す名前）と、その題名。
/// 画面を足したら、ここにも足す。`test/layout_sweep_test.dart`が、ここにある画面をすべて幅と文字の大きさを変えて開く。
const hubPageTitles = {
  'home': '今日',
  'review': '確認',
  'next': '次の一手',
  'recent': '記録',
  'projects': 'プロジェクト',
  'candidates': '候補の一覧',
  'someday': 'いつかやる',
  'digest': 'この7日間',
  'days': '月と年のふりかえり',
  'basket': '文脈かご',
  'intake': '送ったものの一覧',
  'settings': '設定',
};

/// 1つのものを開く画面（`<頭><ID>`）の題名。
const hubDetailPageTitles = {
  'project:': 'プロジェクト',
  'person:': '人',
  'shelf:': '資料',
};

/// どのプロジェクトにも結び付いていない資料の画面。
const hubLooseShelf = 'shelf:$unassignedScope';

/// [page]の題名。知らない画面ではnull。
String? hubPageTitle(String page) =>
    hubPageTitles[page] ??
    hubDetailPageTitles.entries
        .where((e) => page.startsWith(e.key))
        .firstOrNull
        ?.value;

/// [page]を開いている間に、左の並びと下のタブで選んでいる印を付ける主な画面。設定と「送ったものの一覧」では、その名前のまま返す。
String hubSectionOf(String page) => switch (page) {
  'candidates' => 'review',
  'someday' => 'next',
  'digest' || 'days' || 'basket' || hubLooseShelf => 'recent',
  _ when page.startsWith('person:') => 'recent',
  _ when page.startsWith('project:') => 'projects',
  _ when page.startsWith('shelf:') => 'projects',
  _ => page,
};
