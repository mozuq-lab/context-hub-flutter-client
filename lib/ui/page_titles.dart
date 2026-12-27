/// 本文の領域に出す画面（`HubController.openPage`に渡す名前）と、上の帯に出す題名。
/// 画面を足したら、ここにも足す。`test/layout_sweep_test.dart`が、ここにある画面をすべて幅と文字の大きさを変えて開く。
const hubPageTitles = {
  'home': 'ホーム',
  'next': '次の一手',
  'someday': 'いつかやる',
  'digest': 'ふりかえり',
  'days': '日付から振り返る',
  'weekly': '週次レビュー',
  'recent': '最近のメモ',
  'ideas': 'アイデア',
  'review': '確認待ち',
  'search': '検索',
  'ask': '記録に聞く',
  'research': '調べてまとめる',
  'basket': '文脈かご',
  'recents': '最近開いたもの',
  'people': '人',
  'projects': 'プロジェクト一覧',
  'intake': '保存と反映',
  'settings': '設定',
};

/// 1つのものを開く画面（`<頭><ID>`）の題名。
const hubDetailPageTitles = {'project:': 'プロジェクト', 'person:': '人'};
