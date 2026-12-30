import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart' show digest;
import 'package:context_hub_client/remote/remote_vault_access.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'remote_hub.dart';

/// 本体の窓口（`ctx app-server`）を実際に動かし、一時フォルダーの架空Vaultで読む・送る・受け取られる・取り下げるを確かめる。
/// 固定参照の本体に窓口がまだない間は、`CONTEXT_HUB_CORE`で窓口のある本体のチェックアウト（ビルド済み）を指定したときだけ動く。
void main() {
  final core = Platform.environment['CONTEXT_HUB_CORE'] ?? 'vendor/context-hub',
      cli = File('$core/packages/core/dist/cli.js').absolute.path;
  final ready = File(
    '$core/packages/core/dist/app-server.js',
  ).existsSync();
  test(
    '本体の窓口と、読む・送る・受け取られる・取り下げる',
    () async {
      final root = tempDirectory();
      addTearDown(() => root.delete(recursive: true));
      final copied = await Process.run('cp', [
        '-R',
        '$core/sample-vault',
        '${root.path}/vault',
      ]);
      expect(copied.exitCode, 0);
      final sample =
          jsonDecode(
                await File('$core/examples/config.sample.json').readAsString(),
              )
              as Map<String, dynamic>;
      final config = File('${root.path}/config.json');
      await config.writeAsString(
        jsonEncode({
          ...sample,
          'vaultPath': '${root.path}/vault',
          'statePath': '${root.path}/state',
          'logging': {...sample['logging'] as Map, 'dir': '${root.path}/logs'},
        }),
      );
      Future<String> ctx(List<String> args) async {
        final r = await Process.run('node', [
          cli,
          '--config',
          config.path,
          ...args,
        ]);
        expect(r.exitCode, 0, reason: '$args\n${r.stdout}\n${r.stderr}');
        return '${r.stdout}';
      }

      final token = (await ctx(['app-server', 'token'])).trim().split('\n').last;
      final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
          port = free.port;
      await free.close();
      final server = await Process.start('node', [
        cli,
        '--config',
        config.path,
        'app-server',
        'run',
        '--port',
        '$port',
      ]);
      addTearDown(server.kill);
      unawaited(server.stderr.drain<void>());
      await server.stdout
          .transform(utf8.decoder)
          .firstWhere((line) => line.contains('listening'))
          .timeout(const Duration(seconds: 20));

      final access = RemoteVaultAccess(
        directory: () async => Directory('${root.path}/device'),
        token: MemorySecret(),
      );
      final c = HubController(access, sampleLoader: () async => const {});
      addTearDown(c.dispose);
      await expectLater(
        c.connectRemote('http://127.0.0.1:$port', '${token}x'),
        throwsStateError,
      );
      await c.connectRemote('http://127.0.0.1:$port', token);
      expect(c.error, isNull);
      expect(c.remote!.status.value.problem, isNull);
      expect(c.repository!.projects, isNotEmpty);

      Future<void> sent() async {
        await c.reload();
        expect(c.remote!.status.value.problem, isNull);
        expect(c.remote!.status.value.unsent, 0);
      }

      final saved = await c.save(
        const CaptureDraft(
          operationId: '11111111-2222-4333-8444-555555555555',
          text: 'iPadから送った架空のメモ',
        ),
      );
      expect(saved.saved, isTrue);
      await sent();
      final file = File('${root.path}/vault/Input/${saved.requestId}.md');
      expect(await file.exists(), isTrue);

      // 受け取られる前の依頼は、窓口を通して取り下げられる。
      final second = await c.save(
        const CaptureDraft(
          operationId: '21111111-2222-4333-8444-555555555555',
          text: '取り下げる架空のメモ',
        ),
      );
      await sent();
      await c.withdrawRequest(second.requestId);
      expect(
        await File(
          '${root.path}/vault/Input/${second.requestId}.md',
        ).exists(),
        isFalse,
      );

      // 本体は、書かれてから2秒たっていない依頼を次の回に回す。待つ代わりに、更新時刻を戻す。
      await file.setLastModified(
        DateTime.now().subtract(const Duration(seconds: 10)),
      );
      await ctx(['ingest']);
      await sent();
      expect(
        c.repository!.records.values.map((r) => r.body).join('\n'),
        contains('iPadから送った架空のメモ'),
      );
      // 受け取られた後は取り下げられない。
      expect(
        await access.withdrawRequest(
          c.location!,
          saved.requestId,
          digest(await file.readAsString()),
        ),
        'started',
      );
    },
    skip: ready ? false : '固定参照の本体に窓口がありません（CONTEXT_HUB_COREで指定できます）',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
