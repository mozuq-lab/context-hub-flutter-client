import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/next_row.dart' show nextDate;
import 'package:context_hub_client/ui/look/icons.dart';
import 'package:context_hub_client/ui/look/marks.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/look/select.dart' show HubSelect;
import 'package:context_hub_client/ui/look/selectable_phrase.dart';
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at, phone, text;
import 'fixtures.dart';
import 'layout_sweep.dart';
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart' show SeedAccess, noticeText;
import 'record_vault.dart';

/// 資料の画面（プロジェクトごとと、プロジェクト未定）。
const _hub = 'context-hub';

/// [n]日前の昼（日本時間の正午）。
String _on(int n) => '${addScheduleDays(hubToday(), -n)}T03:00:00Z';

String _day(int n) =>
    nextDate(addScheduleDays(hubToday(), -n), hubToday(), weekday: false);

/// 本体が書く一覧の、資料1件。[own]は、本人が資料にしたもの。
Map<String, Object?> _entry(
  int n,
  String label, {
  bool own = false,
  String? title,
  String? summary,
  List<String> urls = const [],
  int skipped = 0,
  String? file,
  List<String> projects = const [_hub],
  String? project = _hub,
  bool unread = false,
  bool failed = false,
  bool corrected = false,
  bool pending = false,
  int ago = 3,
}) => {
  'input_id': ulidId('IN', n),
  'label': label,
  'title': title,
  'ai_summary': summary,
  'added_by': own ? 'person' : 'ai',
  'mark_id': own ? ulidId('REFM', n) : null,
  'unorganized': unread,
  'failed': failed,
  'urls': urls,
  'skipped_urls': skipped,
  'file': file == null ? null : _file(file),
  'projects': projects,
  'project': project,
  'corrected': corrected,
  'pending_correction': pending,
  'occurred_at': _on(ago),
};

Map<String, Object?> _file(String name) => {
  'path': '05_files/2026-12/${'a' * 24}/$name',
  'name': name,
  'bytes': 2048,
};

/// 本体が書く一覧の、外した資料1件。
Map<String, Object?> _gone(
  int n,
  String label, {
  int ago = 1,
  List<String> projects = const [_hub],
}) => {
  'input_id': ulidId('IN', n),
  'label': label,
  'title': label,
  'mark_id': ulidId('REFM', n),
  'file': null,
  'projects': projects,
  'project': projects.firstOrNull,
  'removed_at': _on(ago),
  'occurred_at': _on(20),
};

/// [files]に、資料の一覧を足す。
Map<String, String> withShelf(
  Map<String, String> files,
  List<Map<String, Object?>> entries, [
  List<Map<String, Object?>> removed = const [],
]) => {
  ...files,
  '90_system/references.json': jsonEncode({
    'schema_version': 1,
    'generated_at': _on(0),
    'entries': entries,
    'removed': removed,
  }),
};

/// 資料の種類と状態を、ひととおり1件ずつ並べた見本。[long]なら、どの文も長くする。
Map<String, String> shelfVault({bool long = false}) {
  String words(String text) => long ? longWords(text) : text;
  Memo memo(int n, String body, {Map<String, Object?> meta = const {}}) =>
      Memo(n, words(body), at: _on(3), project: _hub, meta: meta);
  final site = 'https://example.com/${long ? 'page/' * 30 : 'spec'}',
      name = long ? '${'長い名前の見積書' * 4}.pdf' : '見積書.pdf';
  return withShelf(
    withMemoList(fixtureFiles(), [
      memo(801, '集約の設計を決めたときのメモ'),
      memo(802, '見積書の控え', meta: {'attachment': _file(name)}),
      memo(803, 'まだAIが読んでいないメモ'),
      memo(804, 'AIが読めなかったメモ'),
      memo(805, '引用した記事のメモ'),
      memo(806, '編集したメモ'),
      memo(807, '編集を読んでいる途中のメモ'),
      memo(811, 'どこにも付けていないメモ'),
      memo(821, '前に資料だったメモ'),
    ]),
    [
      _entry(
        801,
        words('集約の設計資料'),
        own: true,
        title: words('集約の設計資料'),
        summary: words('集約の設計を決めた'),
        urls: [site, 'https://example.org/a', 'https://example.net/b'],
        skipped: 1,
      ),
      _entry(802, words('見積書の控え'), own: true, file: name),
      _entry(803, words('読み取り前の資料'), own: true, unread: true),
      _entry(804, words('読めなかった資料'), own: true, unread: true, failed: true),
      _entry(805, words('引用した記事の要約'), urls: [site], project: null),
      _entry(806, words('編集した資料'), corrected: true),
      _entry(807, words('編集中の資料'), corrected: true, pending: true),
      // もとのメモが、まだこの端末に届いていない。
      _entry(808, words('届いていない資料'), urls: [site], file: name),
      _entry(811, words('どこにも付けていない資料'), projects: const [], project: null),
    ],
    [
      _gone(821, words('前の資料')),
      _gone(822, words('どこにも付けていなかった資料'), projects: const []),
    ],
  );
}

/// 開いたURLとファイルを覚えておく端末。
class _Access extends SeedAccess {
  _Access(super.files);
  final opened = <String>[];
  bool failOpen = false;

  @override
  Future<void> openExternal(String url) async {
    if (failOpen) throw StateError('開けません');
    opened.add(url);
  }

  @override
  bool get attachmentsSupported => true;

  @override
  Future<void> openVaultFile(VaultLocation location, String path) async =>
      opened.add(path);
}

Future<(HubController, _Access)> _open(
  WidgetTester t, {
  Map<String, String>? files,
  Size size = const Size(1280, 1500),
  bool sure = false,
  String page = 'shelf:$_hub',
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  final access = _Access(files ?? shelfVault()),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(() {
    c.dispose();
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  await c.useSample();
  c.confirmComplete = sure;
  await t.pumpAndSettle();
  await openDirect(t, page);
  return (c, access);
}

String _row(int n) => 'reference-${ulidId('IN', n)}';

/// 一覧の行（上から順に、文と、添えた短い語）。
List<(String, String?)> _rows(WidgetTester t) => [
  for (final row in t.widgetList<HubRow>(
    find.byType(HubRow, skipOffstage: false),
  ))
    (row.text, row.note),
];

/// 選んだ資料の、名前と操作の箱の中にある[what]。
Finder _inBox(Finder what) =>
    find.descendant(of: at('reference-box'), matching: what);

/// 箱に出ている、資料の名前。
String _label(WidgetTester t) =>
    t.widget<SelectablePhrase>(at('reference-label')).data;

/// 送った依頼の、中身の主なところ。
(Object?, Object?, Object?, Object?) _sent(_Access access) {
  final m = parseMarkdown(access.requests.values.last).meta;
  return (m['operation'], m['input_id'], m['action'], m['title']);
}

void main() {
  testWidgets('自分で資料にしたものと、AIが見つけたものを分けて並べ、短い手がかりを添える', (t) async {
    await _open(t);
    expect(text(t, 'shelf-title'), 'AI Context Hubの資料');
    expect(text(t, 'shelf-count'), '8件');
    expect(sectionCount(t, 'shelf-own'), 4);
    expect(sectionCount(t, 'shelf-found'), 4);
    expect(_rows(t), [
      ('集約の設計資料', 'example.com ほか2件'),
      ('見積書の控え', '見積書.pdf'),
      ('読み取り前の資料', 'AIの読み取り待ち'),
      ('読めなかった資料', 'AIが読めていません'),
      ('引用した記事の要約', 'example.com・AIの推測で関連'),
      ('編集した資料', '編集済み'),
      ('編集中の資料', '編集の読み取り待ち'),
      ('届いていない資料', '見積書.pdf・example.com'),
    ]);
    // 左の印は、開く先の種類（読めなかったものだけ、手当ての印）。
    HubIcons icon(int n) => t
        .widget<HubIcon>(
          find.descendant(of: at(_row(n)), matching: find.byType(HubIcon)),
        )
        .icon;
    expect([801, 802, 803, 805].map(icon), [
      HubIcons.link,
      HubIcons.clip,
      HubIcons.record,
      HubIcons.link,
    ]);
    expect(
      find.descendant(of: at(_row(804)), matching: find.byType(AlertMark)),
      findsOne,
    );
    expect(t.widget<HubRow>(at(_row(801))).when, _day(3));
    expect(text(t, 'shelf-made'), startsWith('この一覧は、Mac miniが'));
    expect(t.takeException(), isNull);
  });

  testWidgets('行を押すと、もとのメモと、名前・リンク・操作が右の欄に出る', (t) async {
    final (_, access) = await _open(t);
    expect(at('shelf-help'), findsOne);
    await tapShown(t, at(_row(801)));
    expect(_label(t), '集約の設計資料');
    expect(_inBox(find.textContaining('AIの要約: 集約の設計を決めた')), findsOne);
    expect(text(t, 'reference-skipped'), contains('1件'));
    expect(
      find.descendant(
        of: at('record-body'),
        matching: find.textContaining('集約の設計を決めたときのメモ', findRichText: true),
      ),
      findsOne,
    );
    // 箱に出したことは、メモの「ほか」や付いている値にはくり返さない。
    expect(at('reference-status'), findsNothing);
    await openRecordMore(t);
    expect(at('reference-remove'), findsOne);
    expect(_inBox(at('reference-remove')), findsOne);

    await tapShown(t, at('reference-url-0'));
    await tapShown(t, at('reference-url-2'));
    expect(access.opened, [
      'https://example.com/spec',
      'https://example.net/b',
    ]);
    access.failOpen = true;
    await tapShown(t, at('reference-url-1'));
    expect(noticeText(t), 'リンクを開けませんでした。');
    expect(t.takeException(), isNull);
  });

  testWidgets('ユーザー名の付いたURLは、開かずに知らせる', (t) async {
    final (_, access) = await _open(
      t,
      files: withShelf(shelfVault(), [
        _entry(
          801,
          '資料',
          own: true,
          urls: ['https://example.com@evil.example/'],
        ),
      ]),
    );
    await tapShown(t, at(_row(801)));
    await tapShown(t, at('reference-url-0'));
    expect(access.opened, isEmpty);
    expect(noticeText(t), 'このURLは開けません。');
  });

  testWidgets('名前を変えると、反映待ちの印と「取り消す」が出て、反映されるまで重ねない', (t) async {
    final (_, access) = await _open(t);
    await tapShown(t, at(_row(801)));
    await tapShown(t, at('reference-rename'));
    // 変わっていない・長すぎる・秘密情報らしい名前では、送れない。
    bool ready() =>
        t.widget<FilledButton>(at('reference-title-save')).onPressed != null;
    expect(ready(), isFalse);
    for (final (words, why) in [
      ('あ' * 101, '1行・100文字以内で書いてください。'),
      ('鍵 sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123', '秘密情報'),
    ]) {
      await t.enterText(at('reference-title-field'), words);
      await t.pump();
      expect(
        find.descendant(
          of: at('reference-dialog'),
          matching: find.textContaining(why),
        ),
        findsOne,
      );
      expect(ready(), isFalse);
    }
    await t.enterText(at('reference-title-field'), '  新しい名前  ');
    await t.pump();
    expect(ready(), isTrue);
    await t.tap(at('reference-title-save'));
    await t.pumpAndSettle();
    expect(_sent(access), (
      'reference-mark',
      ulidId('IN', 801),
      'add',
      '新しい名前',
    ));
    expect(noticeText(t), '資料の名前を変えます。Mac miniで処理されると反映されます。');
    expect(waitingText(t, 'reference-requested'), '資料の変更は、まだ反映されていません。');
    expect(at('reference-rename'), findsNothing);
    expect(at('reference-remove'), findsNothing);
    expect(t.widget<HubRow>(at(_row(801))).sent, isTrue);

    // 下の案内から取り消すと元に戻り、書いた名前は、もう一度開くと戻っている。
    await t.tap(find.widgetWithText(SnackBarAction, '取り消す'));
    await t.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(at('reference-requested'), findsNothing);
    expect(t.widget<HubRow>(at(_row(801))).sent, isFalse);
    await tapShown(t, at('reference-rename'));
    expect(
      t.widget<TextField>(at('reference-title-field')).controller!.text,
      '新しい名前',
    );
    // 右の欄からも取り消せる。書いた名前ごと消えるので、先に聞く。
    await t.tap(at('reference-title-save'));
    await t.pumpAndSettle();
    await tapShown(t, at('pane-withdraw-${access.requests.keys.single}'));
    expect(access.requests, hasLength(1));
    await tapShown(t, at('confirm-action'));
    expect(access.requests, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('空にすると、付けた名前を外して、AIの要約に戻す', (t) async {
    final (_, access) = await _open(t);
    await tapShown(t, at(_row(801)));
    await tapShown(t, at('reference-rename'));
    expect(find.textContaining('AIの要約（集約の設計を決めた）を資料の名前にします。'), findsOne);
    await t.enterText(at('reference-title-field'), ' ');
    await t.pump();
    await t.tap(at('reference-title-save'));
    await t.pumpAndSettle();
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect((meta['action'], meta.containsKey('title')), ('add', false));
  });

  testWidgets('外すのは1回で送れて、下の案内から取り消せる', (t) async {
    final (_, access) = await _open(t);
    await tapShown(t, at(_row(805)));
    expect(_inBox(find.textContaining('AIが参考資料と読み取りました。')), findsOne);
    await tapShown(t, at('reference-remove'));
    expect(at('confirm-action'), findsNothing);
    expect(_sent(access), (
      'reference-mark',
      ulidId('IN', 805),
      'remove',
      null,
    ));
    expect(noticeText(t), contains('「引用した記事の要約」を、資料から外します。'));
    await t.tap(find.widgetWithText(SnackBarAction, '取り消す'));
    await t.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(at('reference-remove'), findsOne);
    expect(t.takeException(), isNull);
  });

  testWidgets('「完了などの前に確かめる」が入なら、外す前に聞く', (t) async {
    final (_, access) = await _open(t, sure: true);
    await tapShown(t, at(_row(805)));
    await tapShown(t, at('reference-remove'));
    expect(access.requests, isEmpty);
    await tapShown(t, at('confirm-action'));
    expect(access.requests, hasLength(1));
  });

  testWidgets('外した資料は畳んでおき、開いて、外す前の名前で戻せる', (t) async {
    final (_, access) = await _open(t);
    expect(at(_row(821)), findsNothing);
    await tapShown(t, at('shelf-removed'));
    expect(t.widget<HubRow>(at(_row(821))).note, '昨日外した');
    await tapShown(t, at(_row(821)));
    expect(_inBox(find.text('昨日、資料から外しました。メモは残っています。')), findsOne);
    expect(at('reference-rename'), findsNothing);
    await tapShown(t, at('reference-restore'));
    expect(_sent(access), ('reference-mark', ulidId('IN', 821), 'add', '前の資料'));
    // 畳むと、選んだ印も外れて、右の欄は説明に戻る。
    await tapShown(t, at('shelf-removed'));
    expect(at(_row(821)), findsNothing);
    expect(at('shelf-help'), findsOne);
    expect(t.takeException(), isNull);
  });

  testWidgets('もとのメモが届いていない資料も、開く・名前を変える・外すができる', (t) async {
    final (_, access) = await _open(t);
    await tapShown(t, at(_row(808)));
    expect(find.textContaining('もとのメモが、この端末に見つかりません。'), findsOne);
    await tapShown(t, at('reference-file'));
    expect(access.opened.single, endsWith('/見積書.pdf'));
    expect(at('reference-url-0'), findsOne);
    expect(at('reference-rename'), findsOne);
    expect(at('reference-remove'), findsOne);
    expect(t.takeException(), isNull);
  });

  testWidgets('プロジェクト未定の資料は、「記録」から開いて戻れる', (t) async {
    await _open(t, page: 'recent');
    await tapShown(t, at('search-kind-reference'));
    await tapShown(t, at('unassigned-shelf'));
    expect(text(t, 'shelf-title'), 'プロジェクト未定の資料');
    expect(_rows(t), [('どこにも付けていない資料', null)]);
    await tapShown(t, at('shelf-removed'));
    expect(at(_row(822)), findsOne);
    expect(at(_row(821)), findsNothing);
    await tapShown(t, at('page-back'));
    expect(topTitle(t), hubPageTitle('recent'));
    expect(t.takeException(), isNull);
  });

  testWidgets('統合したプロジェクトの資料も並べ、AIの推測とは言わない', (t) async {
    String definition(String id, String into) => encodePacket({
      'schema_version': 1,
      'id': id,
      'title': '統合した計画',
      'aliases': <String>[],
      'keywords': <String>[],
      'status': 'done',
      'merged_into': into,
    }, '# 統合した計画\n');
    await _open(
      t,
      files: withShelf(
        {
          ...shelfVault(),
          '10_projects/old-plan/project.md': definition('old-plan', _hub),
        },
        [
          _entry(801, '前の計画の資料', projects: ['old-plan'], project: 'old-plan'),
          _entry(802, 'よその資料', projects: ['other', _hub], project: 'other'),
        ],
      ),
    );
    expect(_rows(t), [('前の計画の資料', null), ('よその資料', 'AIの推測で関連')]);
  });

  testWidgets('資料がなければ、資料にする方法を示す', (t) async {
    await _open(t, files: withShelf(fixtureFiles(), const []));
    expect(text(t, 'shelf-empty'), contains('「資料として保存」'));
    expect(at('shelf-count'), findsNothing);
    expect(at('shelf-own'), findsNothing);
    expect(at('shelf-found'), findsNothing);
    expect(at('shelf-removed'), findsNothing);
    expect(_rows(t), isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('資料を直せない本体では、操作を出さずに、更新が要ることを示す', (t) async {
    final files = shelfVault(), path = '90_system/intake-features.json';
    final features = jsonDecode(files[path]!) as Map<String, dynamic>;
    features['operations'] = [
      for (final o in features['operations'] as List)
        if (o != 'reference-mark') o,
    ];
    await _open(t, files: {...files, path: jsonEncode(features)});
    expect(at('shelf-unsupported'), findsOne);
    await tapShown(t, at(_row(801)));
    expect(at('reference-box'), findsOne);
    expect(at('reference-rename'), findsNothing);
    expect(at('reference-remove'), findsNothing);
  });

  testWidgets('一覧を読めないときは、そう示す', (t) async {
    await _open(t, files: fixtureFiles());
    expect(at('shelf-missing'), findsOne);
    expect(at('shelf-made'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('多いときは50件まで並べ、外した資料は20件まで並べて、続きを開ける', (t) async {
    await _open(
      t,
      files: withShelf(
        fixtureFiles(),
        [for (var i = 1; i <= 53; i++) _entry(i, '資料$i', own: true)],
        [for (var i = 101; i <= 123; i++) _gone(i, '外した$i')],
      ),
    );
    await showInNext(t, at('shelf-own-more'));
    expect(at(_row(50)), findsOne);
    expect(at(_row(51)), findsNothing);
    await tapShown(t, at('shelf-own-more'));
    await showInNext(t, at(_row(53)));
    expect(at('shelf-own-more'), findsNothing);
    await showInNext(t, at('shelf-removed'));
    await tapShown(t, at('shelf-removed'));
    await showInNext(t, at('shelf-removed-more'));
    expect(at(_row(120)), findsOne);
    expect(at(_row(121)), findsNothing);
    await tapShown(t, at('shelf-removed-more'));
    await showInNext(t, at(_row(123)));
    expect(t.takeException(), isNull);
  });

  testWidgets('電話では、行を押すと下から面が出て、「戻る」で一覧へ、もう一度で前の画面へ戻る', (t) async {
    await _open(t, size: phone, page: 'project:$_hub');
    await openDirect(t, 'shelf:$_hub');
    expect(at('next-pane'), findsNothing);
    await tapShown(t, at(_row(801)));
    expect(at('next-sheet'), findsOne);
    expect(_label(t), '集約の設計資料');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(at('next-sheet'), findsNothing);
    expect(topTitle(t), '資料');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(topTitle(t), 'プロジェクト');
    expect(t.takeException(), isNull);
  });

  testWidgets('キーボードだけで、行を選んで開き、Escで閉じて同じ行へ戻れる', (t) async {
    await _open(t);
    await focusOn(t, _row(801));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(focusedIn(_row(802)), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(_label(t), '見積書の控え');
    expect(focusedIn(_row(802)), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(at('shelf-help'), findsOne);
    expect(focusedIn(_row(802)), isTrue);
    expect(topTitle(t), '資料');
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('行は、名前・手がかり・日付・反映待ちを、まとめて読み上げる', (t) async {
    final handle = t.ensureSemantics();
    final (_, _) = await _open(t);
    String label(int n) => t.widget<HubRow>(at(_row(n))).semanticLabel;
    expect(label(805), '引用した記事の要約、example.com、AIの推測で関連、${_day(3)}');
    await tapShown(t, at(_row(805)));
    await tapShown(t, at('reference-remove'));
    expect(label(805), endsWith('、反映待ち'));
    handle.dispose();
  });

  testWidgets('資料の画面から書くと、そのプロジェクトを選んでおく', (t) async {
    await _open(t);
    await openWrite(t, 1);
    String chosen() => t.widget<HubSelect<String>>(at('action-project')).value;
    expect(chosen(), _hub);
    await closeWrite(t);
    await openDirect(t, hubLooseShelf);
    await openWrite(t, 1);
    expect(chosen(), unassignedScope);
    expect(t.takeException(), isNull);
  });

  group('はみ出さない', () {
    for (final at in layoutCases) {
      testWidgets('幅${at.width.round()}・文字${at.scale}倍', (t) async {
        final sweep = LayoutSweep(t, at, vault: shelfVault(long: true));
        await sweep.run(() async {
          expect(await sweep.shelf(_hub), 9);
          expect(await sweep.shelf(null), 2);
        });
      });
    }
  });
}
