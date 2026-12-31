import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/attachments.dart';
import 'package:context_hub_client/core/image_files.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/hub_image.dart';
import 'package:context_hub_client/ui/reference_shelf.dart';
import 'package:context_hub_client/ui/views.dart' show RecordView;

import 'attachments_test.dart' show AttachUIAccess, FileAccess, openVault;
import 'capture_test.dart' show location;
import 'draft_test.dart' show openForm;
import 'fixtures.dart';
import 'work_records_test.dart' show protocol, projectId;

// 架空の画像（左が青、右が赤の40×20）。JPEGは「右へ90度回して見せる」情報を持つ。
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAACgAAAAUCAIAAABwJOjsAAAALElEQVR4nO3NwQ0AAAjCQH'
    'D/nXEHTHy1/+YsRW2R63fq8xgwMDAwMDAw8H8LZi4CJxCbxwYAAAAASUVORK5CYII=';
const _jpegRotated =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAA'
    'AAAAD/2wBDABQODxIPDRQSEBIXFRQYHjIhHhwcHj0sLiQySUBMS0dARkVQWnNiUFVtVkVG'
    'ZIhlbXd7gYKBTmCNl4x9lnN+gXz/2wBDARUXFx4aHjshITt8U0ZTfHx8fHx8fHx8fHx8fH'
    'x8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHz/wAARCAAUACgDASIAAhEB'
    'AxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBA'
    'QAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJico'
    'KSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJ'
    'WWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx'
    '8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBA'
    'QDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl'
    '8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhY'
    'aHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk'
    '5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDl6KKK+wOctWf8f4VZqtZ/x/hVmvj8z/'
    '3qfy/JH1WX/wC7R+f5sKKKK887jMooor9APhy1Z/x/hVmiivj8z/3qfy/JH1WX/wC7R+f5'
    'sKKKK887j//Z';
const _gif =
    'R0lGODdhKAAUAIEAAP8AAAAA/wAAAAAAACwAAAAAKAAUAEAIWgADCBxIsGBBAAgTKly40K'
    'BDhwwjRnxIcaDEiwkrVsSIUSNFjhc9PgQpUSREkgxNGkSZUiVBlg1dWoSZUaZAmjVt4kRo'
    '8+bOngF2AgAqlOjPnkWRHtW5VKbQgAA7';
const _webp =
    'UklGRigAAABXRUJQVlA4TBsAAAAvJ8AEAA8Q87//8x8OBAKE/1oHBgRE9D/A2gMA';

// 動く画像（2コマ、4000×3000と5000×4000）と、とても細長い画像（10000×1）。
const _animated =
    'UklGRoQAAABXRUJQVlA4WAoAAAACAAAAnw8AtwsAQU5JTQYAAAAAAAAAAABBTk1GKAAAAA'
    'AAAAAAAJ8PALcLAGQAAAJWUDhMDwAAAC+fz+0CBxD9j/4HIqL/AQBBTk1GKAAAAAAAAAAA'
    'AJ8PALcLAGQAAABWUDhMDwAAAC+fz+0CBxDR//4HIqL/AQA=';
const _animatedHuge =
    'UklGRoQAAABXRUJQVlA4WAoAAAACAAAAhxMAnw8AQU5JTQYAAAAAAAAAAABBTk1GKAAAAA'
    'AAAAAAAIcTAJ8PAGQAAAJWUDhMDwAAAC+H0+cDBxD9j/4HIqL/AQBBTk1GKAAAAAAAAAAA'
    'AIcTAJ8PAGQAAABWUDhMDwAAAC+H0+cDBxDR//4HIqL/AQA=';
const _thin =
    'iVBORw0KGgoAAAANSUhEUgAAJxAAAAABAQAAAABQpYmmAAAAEklEQVR4nGNgGAWjYBSMgm'
    'ELAATjAAHFZ+t2AAAAAElFTkSuQmCC';

final _missing = StateError(attachmentFailureMessages['file_missing']!);

/// 画像を読める端末（メモリ上）。
class ImageAccess extends AttachUIAccess {
  ImageAccess({super.supported});
  Uint8List image = base64Decode(_png);
  Object? failure;
  final reads = <(String, int)>[];
  String pickName = '写真.png';
  int? pickBytes;

  /// 設定すると、終わらせるまで読み取りを待たせる。
  Completer<void>? gate;

  Future<Uint8List> _read(String id, int max) async {
    reads.add((id, max));
    await gate?.future;
    if (failure case final e?) throw e;
    if (image.length > max) {
      throw StateError(attachmentFailureMessages['file_too_large']!);
    }
    return image;
  }

  @override
  Future<PickedAttachment?> pickAttachment() async =>
      PickedAttachment('t1', pickName, pickBytes ?? image.length);
  @override
  Future<Uint8List> readVaultFile(
    VaultLocation l,
    String path, {
    required int maxBytes,
  }) => _read(path, maxBytes);
  @override
  Future<Uint8List> readPickedAttachment(
    PickedAttachment file, {
    required int maxBytes,
  }) => _read(file.token, maxBytes);
}

/// 画像の読み取り（テストの時計の外で進む）が終わるまで進める。
Future<void> settle(WidgetTester tester, [Finder? until]) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
    if (until != null && until.evaluate().isNotEmpty) break;
    if (until == null && i > 10) break;
  }
  await tester.pumpAndSettle();
}

final shown = find.byType(RawImage);

void main() {
  final path = '05_files/2026-12/${'a' * 24}/写真.png';

  test('表示する画像は、名前と中身の両方で確かめる', () {
    for (final n in ['a.png', 'b.JPG', 'c.jpeg', 'd.gif', 'e.WebP']) {
      expect(imageFileName(n), isTrue);
    }
    for (final n in ['a.pdf', 'png', 'a.svg', 'a.heic', 'a.png.exe', '']) {
      expect(imageFileName(n), isFalse);
    }
    for (final v in [_png, _jpegRotated, _gif, _webp]) {
      expect(imageContent(base64Decode(v)), isTrue);
    }
    for (final v in ['', 'RIFF', 'RIFF1234WAVE', '%PDF-1.4', '<svg/>']) {
      expect(imageContent(Uint8List.fromList(v.codeUnits)), isFalse);
    }
  });

  test('縮める割合は、枠と画素数の上限に合わせ、広げない', () {
    const box = ImageBox.contain(900, 400);
    expect(box.scale(40, 20), 1);
    expect(box.scale(1800, 400), 0.5);
    expect(box.scale(900, 4000), 0.1);
    expect(const ImageBox.cover(72, 72).scale(720, 144), 0.5);
    expect(
      const ImageBox.contain(8192, 8192, pixels: 100).scale(100, 100),
      closeTo(0.1, 1e-9),
    );
  });

  testWidgets('4種類を読み、縮めて、写真の向きに合わせる', (tester) async {
    await tester.runAsync(() async {
      final access = ImageAccess();
      await access.init();
      access.current = fixture(fixtureFiles());
      final c = HubController(access, sampleLoader: () async => {});
      await c.activate(const VaultLocation('vault', 'テスト'));
      final source = HubImageSource.file(c, HubFile(path, '写真.png', 10))!;
      Future<(int, int)> size(String raw, ImageBox box) async {
        access.image = base64Decode(raw);
        final image = (await loadHubImage(source, box))!;
        final result = (image.width, image.height);
        image.dispose();
        return result;
      }

      const full = ImageBox.contain(1000, 1000);
      expect(await size(_png, full), (40, 20));
      expect(await size(_gif, full), (40, 20));
      expect(await size(_webp, full), (40, 20));
      expect(await size(_jpegRotated, full), (20, 40));
      expect(await size(_png, const ImageBox.contain(20, 20)), (20, 10));
      expect(await size(_jpegRotated, const ImageBox.contain(20, 20)), (
        10,
        20,
      ));
      expect(await size(_png, const ImageBox.cover(10, 10)), (20, 10));

      // 動く画像も縮めて持つ。細長い画像は、短い辺を1画素は残す。
      expect(await size(_animated, const ImageBox.contain(1000, 1000)), (
        1000,
        750,
      ));
      expect(await size(_animated, const ImageBox.cover(72, 72)), (96, 72));
      expect(await size(_thin, full), (1000, 1));

      // 名前は画像でも中身が違うもの・壊れたもの・広げると大きすぎるものは、理由を示して表示しない。
      Future<void> refuses(List<int> bytes, String message) async {
        access.image = Uint8List.fromList(bytes);
        await expectLater(
          loadHubImage(source, full),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains(message),
            ),
          ),
        );
      }

      final png = base64Decode(_png);
      await refuses('%PDF-1.4'.codeUnits, '画像として表示できません');
      await refuses(png.sublist(0, 20), '画像として表示できません');
      await refuses(_wide(png, 20000, 20000), '縦横が大きすぎて');
      await refuses(base64Decode(_animatedHuge), '縦横が大きすぎて');
      // 失敗した後も、次の画像を読める。
      expect(await size(_png, full), (40, 20));
      c.dispose();
    });
  });

  test('場所の形が違うファイル・架空サンプル・扱えない端末では読まない', () async {
    final access = ImageAccess();
    await access.init();
    access.current = fixture(fixtureFiles());
    final c = HubController(access, sampleLoader: () async => fixtureFiles());
    final file = HubFile(path, '写真.png', 10);
    expect(HubImageSource.file(c, file), isNull);
    await c.activate(const VaultLocation('vault', 'テスト'));
    expect(HubImageSource.file(c, file), isNotNull);
    expect(HubImageSource.file(c, HubFile(path, 'a.pdf', 10)), isNull);
    for (final bad in ['05_files/../../etc/a.png', '00_inbox/a.png']) {
      expect(
        () => c.readVaultImage(HubFile(bad, 'a.png', 1), maxBytes: 10),
        throwsStateError,
      );
    }
    await c.activate(const VaultLocation('sample', '見本'));
    expect(HubImageSource.file(c, file), isNull);
    expect(() => c.readVaultImage(file, maxBytes: 10), throwsStateError);
    expect(access.reads, isEmpty);
    c.dispose();
  });

  group('端末との受け渡し', () {
    const channel = MethodChannel('com.mozuqlab.contexthub/vault');
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    testWidgets('場所と上限を渡し、理由のコードを本人向けの文にする', (tester) async {
      final calls = <MethodCall>[];
      String? code;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (code case final v?) throw PlatformException(code: v);
        return base64Decode(_png);
      });
      final access = NativeVaultAccess();
      final bytes = await access.readVaultFile(
        const VaultLocation('h', 'n'),
        path,
        maxBytes: 5,
      );
      expect(bytes, base64Decode(_png));
      await access.readPickedAttachment(
        const PickedAttachment('t', 'a.png', 1),
        maxBytes: 6,
      );
      expect(calls.map((c) => [c.method, c.arguments]), [
        [
          'readVaultFile',
          {'handle': 'h', 'path': path, 'maxBytes': 5},
        ],
        [
          'readPickedAttachment',
          {'token': 't', 'maxBytes': 6},
        ],
      ]);
      code = 'file_too_large';
      await expectLater(
        access.readVaultFile(const VaultLocation('h', 'n'), path, maxBytes: 5),
        throwsStateError,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('画面', () {
    late Map<String, String> files;
    late String input;
    setUpAll(() async {
      final access = FileAccess();
      await access.init();
      try {
        final data = base64Decode(_png);
        access.picked['t1'] = data;
        final saved = await CaptureService(access, location).save(
          CaptureDraft(
            operationId: 'c1111111-2222-4333-8444-666666666666',
            text: 'ホワイトボードの写真',
            project: projectId,
            reference: true,
            attachment: PickedAttachment('t1', '写真.png', data.length),
            attachmentMaxBytes: 4096,
          ),
        );
        files = await protocol(
          access,
          saved.requestId,
          'assets/sample.json',
          'attached-image',
        );
        input = HubRepository(fixture(files))
            .referencesFor(projectId)
            .singleWhere((e) => e.file != null)
            .inputId;
      } finally {
        await access.directory.delete(recursive: true);
      }
    });

    /// 記録にある大きさを変えたVault。
    Map<String, String> sized(int bytes) => {
      for (final e in files.entries)
        e.key: e.value.replaceAllMapped(
          RegExp(
            r'("?bytes"?: ?)'
            '${base64Decode(_png).length}',
          ),
          (m) => '${m[1]}$bytes',
        ),
    };

    Future<HubController> open(
      WidgetTester tester,
      ImageAccess access, {
      bool shelf = false,
      Map<String, String>? vault,
      Size? size,
      double scale = 1,
    }) async {
      final c = await openVault(tester, access, vault ?? files);
      if (size != null) tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(
        MaterialApp(
          home: shelf
              ? ReferenceShelfPage(
                  controller: c,
                  projectId: projectId,
                  title: '資料',
                  onRecord: (_, _) {},
                )
              : Scaffold(
                  body: RecordView(
                    controller: c,
                    record: c.repository!.inputRecord(input)!,
                  ),
                ),
        ),
      );
      await tester.pump();
      return c;
    }

    testWidgets('記録の画面で本文の下に出し、押すと全画面で開いて閉じられる', (tester) async {
      final access = ImageAccess();
      final gate = access.gate = Completer<void>();
      final c = await open(tester, access);
      expect(find.byKey(const Key('hub-image-loading')), findsOneWidget);
      gate.complete();
      await settle(tester, shown);
      expect(tester.getSize(shown), const Size(40, 20));
      final file = c.repository!.referenceEntryOf(input)!.file!;
      expect(access.reads, [(file.path, imageAutoBytes)]);
      expect(
        find.bySemanticsLabel(RegExp('画像 写真.png を全画面で開く')),
        findsOneWidget,
      );
      // ほかのアプリで開く操作は残す。
      expect(find.byKey(const Key('record-attachment-open')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('hub-image')));
      await tester.tap(find.byKey(const Key('hub-image')));
      await settle(tester, find.byType(InteractiveViewer));
      expect(find.byKey(const Key('hub-image-full')), findsOneWidget);
      expect(access.reads.last, (file.path, imageMaxBytes));
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hub-image-full')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('まだ届いていないファイルはそう示し、読み直しで届いたら表示する', (tester) async {
      final access = ImageAccess()..failure = _missing;
      final c = await open(tester, access);
      await settle(tester, find.byKey(const Key('hub-image-problem')));
      expect(find.textContaining('まだこの端末に届いていません'), findsOneWidget);
      // Vaultが変わらなければ読み直さない。
      final before = access.reads.length;
      // 画面を描き直す変更だけが届いた場合。
      await c.closeNote('test');
      await settle(tester);
      expect(access.reads, hasLength(before));
      access.failure = null;
      access.current = fixture({...files, '10_projects/x.md': '変わった'});
      await c.reload();
      await settle(tester, shown);
      expect(shown, findsOneWidget);
    });

    testWidgets('大きな画像は、押すまで読まない', (tester) async {
      final access = ImageAccess();
      await open(tester, access, vault: sized(imageAutoBytes + 1));
      await settle(tester);
      expect(access.reads, isEmpty);
      final button = find.byKey(const Key('hub-image-load'));
      expect(find.text('画像を表示（10.0MB）'), findsOneWidget);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(tester, shown);
      expect(access.reads.single.$2, imageMaxBytes);
      expect(shown, findsOneWidget);
    });

    testWidgets('記録より実物が大きい画像は、押せば読む。縦横が大きすぎれば理由だけを示す', (tester) async {
      final png = base64Decode(_png);
      final access = ImageAccess()
        ..image = (Uint8List(imageAutoBytes + 1)..setAll(0, png));
      await open(tester, access);
      final button = find.byKey(const Key('hub-image-load'));
      await settle(tester, button);
      expect(find.text('画像を表示'), findsOneWidget);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(tester, shown);
      expect(shown, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await open(tester, access, shelf: true);
      await settle(tester, find.byIcon(Icons.image_not_supported_outlined));
      expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await open(tester, ImageAccess()..image = _wide(png, 20000, 20000));
      await settle(tester, find.byKey(const Key('hub-image-problem')));
      expect(find.textContaining('縦横が大きすぎて'), findsOneWidget);
      expect(button, findsNothing);
    });

    testWidgets('上限を超える画像は、読まずに理由を示す', (tester) async {
      final access = ImageAccess();
      await open(tester, access, vault: sized(imageMaxBytes + 1));
      await settle(tester);
      expect(access.reads, isEmpty);
      expect(find.byKey(const Key('hub-image-load')), findsNothing);
      expect(find.textContaining('大きすぎて'), findsOneWidget);
    });

    testWidgets('資料棚では小さく出し、読めないものと大きなものは文字のまま使える', (tester) async {
      final access = ImageAccess();
      await open(tester, access, shelf: true);
      await settle(tester, shown);
      expect(tester.getSize(shown), const Size(72, 72));
      await tester.tap(find.byKey(const Key('hub-image')));
      await settle(tester, find.byType(InteractiveViewer));
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await open(tester, ImageAccess()..failure = _missing, shelf: true);
      await settle(tester, find.byIcon(Icons.image_not_supported_outlined));
      expect(find.byKey(Key('reference-file-$input')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      final large = ImageAccess();
      await open(tester, large, shelf: true, vault: sized(imageAutoBytes + 1));
      await settle(tester);
      expect(large.reads, isEmpty);
      expect(find.byType(HubImage), findsNothing);
    });

    testWidgets('画像を扱えない端末では、これまでどおり名前だけを出す', (tester) async {
      final access = ImageAccess(supported: false);
      await open(tester, access);
      expect(find.byType(HubImage), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('record-attachment')),
          matching: find.textContaining('写真.png'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('読んでいる間に画面を閉じても、失敗しない', (tester) async {
      final access = ImageAccess();
      final gate = access.gate = Completer<void>();
      await open(tester, access);
      await tester.pumpWidget(const SizedBox());
      gate.complete();
      await settle(tester);
      expect(tester.takeException(), isNull);
      // 次の画像の順番は止まらない。
      await open(tester, ImageAccess());
      await settle(tester, shown);
      expect(shown, findsOneWidget);
    });

    testWidgets('狭い幅と大きな文字でも、はみ出さない', (tester) async {
      for (final failure in [null, _missing]) {
        for (final shelf in [true, false]) {
          await tester.pumpWidget(const SizedBox());
          await open(
            tester,
            ImageAccess()..failure = failure,
            shelf: shelf,
            size: const Size(320, 640),
            scale: 2,
          );
          await settle(tester);
          expect(tester.takeException(), isNull);
        }
      }
    });

    testWidgets('メモに添える前に、選んだ画像を見せる。画像でなければ見せない', (tester) async {
      final access = ImageAccess();
      await openVault(tester, access, fixtureFiles());
      await openForm(tester);
      final pick = find.byKey(const Key('capture-attach'));
      await tester.ensureVisible(pick);
      await tester.tap(pick);
      await settle(tester, shown);
      expect(access.reads, [('t1', imageAutoBytes)]);
      expect(shown, findsOneWidget);
      // 外すと消える。
      await tester.ensureVisible(find.byTooltip('ファイルを外す'));
      await tester.tap(find.byTooltip('ファイルを外す'));
      await tester.pumpAndSettle();
      expect(shown, findsNothing);
      access.pickName = '見積書.pdf';
      await tester.ensureVisible(pick);
      await tester.tap(pick);
      await tester.pumpAndSettle();
      expect(find.byType(HubImage), findsNothing);
      expect(access.reads, hasLength(1));
    });
  });
}

/// 幅と高さだけを書き換えたPNG（中身は読まれる前に断られる）。
Uint8List _wide(Uint8List png, int width, int height) {
  final out = Uint8List.fromList(png), data = ByteData.sublistView(out);
  data
    ..setUint32(16, width)
    ..setUint32(20, height);
  var crc = 0xffffffff;
  for (final b in out.sublist(12, 29)) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  data.setUint32(29, crc ^ 0xffffffff);
  return out;
}
