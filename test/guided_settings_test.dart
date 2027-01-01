import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/ai/guided_services.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/storage/guided_store.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart' show HubSection;
import 'package:context_hub_client/ui/look/select.dart' show HubSelect;
import 'package:context_hub_client/ui/notice_box.dart';

import 'confirm_page_test.dart' show at, phone;
import 'fixtures.dart';
import 'guided_test.dart' show FakeModel, MemorySecrets;
import 'layout_sweep.dart';
import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;

/// 端末に、「AIと考える」の設定と問答を書けない端末にもできる。
class _Access extends MemoryUIAccess {
  bool full = false;
  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (full && name == GuidedStore.fileName) throw StateError('書けない');
    return super.writeState(name, raw, exclusive: exclusive);
  }

  Map<String, Object?> get kept =>
      jsonDecode(states[GuidedStore.fileName]!) as Map<String, Object?>;
}

/// 「AIの設定」を開く。[key]は、はじめに保管してあるキー。
Future<(_Access, MemorySecrets)> _open(
  WidgetTester t, {
  String? key,
  Size size = const Size(1280, 900),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  final access = _Access(), secrets = MemorySecrets(key);
  await access.init();
  final c = HubController(
    access,
    sampleLoader: () async => fixture().files,
    guided: GuidedServices(model: FakeModel(), secrets: secrets),
  );
  addTearDown(() {
    c.dispose();
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  await c.useSample();
  await t.pumpAndSettle();
  await openGuided(t);
  await tapShown(t, at('guided-settings'));
  expect(at('guided-settings-dialog'), findsOne);
  return (access, secrets);
}

const _key = 'sk-ant-test-key-0000000000';

String? _keyState(WidgetTester t) =>
    t.widget<HubSection>(at('guided-key-state')).note;

/// 操作の結果（文と、失敗の知らせか）。
(String, bool) _told(WidgetTester t) {
  final box = t.widget<NoticeBox>(at('guided-told'));
  return (box.text, box.error);
}

bool _ready<B extends ButtonStyleButton>(WidgetTester t, String key) =>
    t.widget<B>(at(key)).onPressed != null;

Future<void> _write(WidgetTester t, String key, String words) async {
  await t.enterText(at(key), words);
  await t.pump();
}

void main() {
  testWidgets('キーは書いてから保存でき、結果は、押したボタンのすぐ下に出る', (t) async {
    final (_, secrets) = await _open(t, size: const Size(390, 640));
    expect(_keyState(t), '未登録');
    expect(at('guided-key-delete'), findsNothing);
    expect(_ready<FilledButton>(t, 'guided-key-save'), isFalse);
    await _write(t, 'guided-key', '  ');
    expect(_ready<FilledButton>(t, 'guided-key-save'), isFalse);
    await _write(t, 'guided-key', 'short');
    await tapShown(t, at('guided-key-save'));
    expect(_told(t), ('APIキーの長さを確かめてください。', true));
    // 低い画面でも、送らずに見える。書いたキーは、直せるように残す。
    expect(at('guided-told').hitTestable(), findsOne);
    expect(secrets.value, isNull);
    expect(find.text('short'), findsOne);

    await _write(t, 'guided-key', ' $_key ');
    await tapShown(t, at('guided-key-save'));
    expect(secrets.value, _key);
    expect(_told(t), ('APIキーを保存しました。', false));
    expect(_keyState(t), '登録済み');
    expect(t.widget<TextField>(at('guided-key')).controller!.text, isEmpty);
    expect(_ready<FilledButton>(t, 'guided-key-save'), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('保管したキーは、聞いてから消す', (t) async {
    final (_, secrets) = await _open(t, key: _key);
    expect(_keyState(t), '登録済み');
    await tapShown(t, at('guided-key-delete'));
    await t.tap(find.widgetWithText(TextButton, 'やめる'));
    await t.pumpAndSettle();
    expect(secrets.value, _key);
    expect(at('guided-told'), findsNothing);
    await tapShown(t, at('guided-key-delete'));
    await tapShown(t, at('confirm-action'));
    expect(secrets.value, isNull);
    expect(_keyState(t), '未登録');
    expect(_told(t), ('APIキーを削除しました。', false));
    expect(at('guided-key-delete'), findsNothing);
  });

  testWidgets('上限は、変えたときだけ保存でき、多すぎる数はその場で断る', (t) async {
    final (access, _) = await _open(t, key: _key);
    bool ready() => _ready<OutlinedButton>(t, 'guided-limit-save');
    expect(t.widget<HubSection>(at('guided-month')).note, '0 / 200回');
    expect(ready(), isFalse);
    for (final (words, why) in [
      ('', null),
      ('0200', null),
      ('10001', '0〜10000回で指定してください。'),
    ]) {
      await _write(t, 'guided-limit', words);
      expect(ready(), isFalse);
      expect(
        t.widget<TextField>(at('guided-limit')).decoration!.errorText,
        why,
      );
    }
    await _write(t, 'guided-limit', '500');
    expect(ready(), isTrue);
    // 欄でReturnを押しても保存できる。
    await t.showKeyboard(at('guided-limit'));
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(_told(t), ('月の上限を500回にしました。', false));
    expect(access.kept['limit'], 500);
    expect(t.widget<HubSection>(at('guided-month')).note, '0 / 500回');
    expect(ready(), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('端末に残せなければ、変えたところのすぐ下で知らせる', (t) async {
    final (access, _) = await _open(t, key: _key, size: phone);
    access.full = true;
    const after = 'を使いますが、次に開いたときは前の設定に戻ることがあります。';
    await choose(t, 'guided-model', 'guided-model-claude-haiku-5-5');
    expect(
      t.widget<HubSelect<String>>(at('guided-model')).value,
      'claude-haiku-5-5',
    );
    expect(_told(t).$1, endsWith('Haiku 5.5$after'));
    expect(_told(t).$2, isTrue);
    await choose(t, 'guided-summary-effort', 'guided-summary-effort-xhigh');
    expect(_told(t).$1, endsWith('xhigh$after'));
    await _write(t, 'guided-limit', '30');
    await tapShown(t, at('guided-limit-save'));
    expect(_told(t).$1, endsWith('この上限$after'));
    expect(_told(t).$2, isTrue);
    // 書けるようになれば、知らせは消える。
    access.full = false;
    await choose(t, 'guided-question-effort', 'guided-question-effort-high');
    expect(at('guided-told'), findsNothing);
    expect(
      (access.kept['model'], access.kept['question_effort']),
      ('claude-haiku-5-5', 'high'),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('閉じる動きの間に、下の書く欄へ戻ってキーボードが出ても、崩れない', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(t, key: _key, size: const Size(360, 800));
    addTearDown(t.view.resetViewInsets);
    await t.tap(at('guided-settings-close'));
    await t.pump();
    t
        .state<EditableTextState>(
          find.descendant(
            of: at('memo-text'),
            matching: find.byType(EditableText),
          ),
        )
        .widget
        .focusNode
        .requestFocus();
    await t.pump(const Duration(milliseconds: 20));
    expect(at('guided-settings-dialog'), findsOne);
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await t.pump(const Duration(milliseconds: 20));
    expect(at('guided-settings-dialog'), findsOne);
    expect(t.takeException(), isNull);
    await t.pumpAndSettle();
    expect(at('guided-settings-dialog'), findsNothing);
    expect(t.takeException(), isNull);
  });

  group('はみ出さない', () {
    for (final size in layoutCases) {
      testWidgets('幅${size.width.round()}・文字${size.scale}倍', (t) async {
        final sweep = LayoutSweep(t, size, keyboard: 300);
        await sweep.run(() async {
          await openGuided(t);
          expect(await sweep.press(at('guided-settings'), 'AIの設定'), isTrue);
          await _write(t, 'guided-key', 'short');
          await sweep.press(at('guided-key-save'), 'AIの設定（短いキー）');
          expect(_told(t).$2, isTrue);
          await sweep.typing();
          await _write(t, 'guided-key', _key);
          await sweep.press(at('guided-key-save'), 'AIの設定（保存した後）');
          await _write(t, 'guided-limit', '99999');
          await sweep.scrollThrough();
          await sweep.press(at('guided-question-effort'), '考える深さの一覧');
        });
      });
    }
  });
}
