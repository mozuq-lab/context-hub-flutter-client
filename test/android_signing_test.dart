import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  final workflow = loadYaml(
    File('.github/workflows/release.yml').readAsStringSync(),
  ) as YamlMap;
  final jobs = workflow['jobs'];
  String script(String job, String id) =>
      (jobs[job]['steps'] as List).singleWhere((s) => s['id'] == id)['run'];

  test('手動実行の既定は公開なし。Androidの基準は署名証明書のSHA-256', () {
    expect(
      workflow['on']['workflow_dispatch']['inputs']['publish']['default'],
      false,
    );
    expect(
      workflow['env']['ANDROID_CERTIFICATE_SHA256'],
      matches(RegExp(r'^[0-9a-f]{64}$')),
    );
  });

  group('Androidの公開前検査', () {
    late Directory dir;
    late File output;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('hub-signing-');
      output = File('${dir.path}/output');
      File('${dir.path}/pubspec.yaml').writeAsStringSync('version: 1.2.3+4\n');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    // 実際の鍵や端末を使わず、タグがまだない場合と署名検証ツールの応答を再現する。
    void stub(String name, String body) {
      final path = '${dir.path}/$name';
      File(path).writeAsStringSync('#!/bin/bash\n$body\n');
      expect(Process.runSync('chmod', ['700', path]).exitCode, 0);
    }

    ProcessResult run(String code, Map<String, String> env) {
      output.writeAsStringSync('');
      return Process.runSync(
        '/bin/bash',
        ['-c', code],
        workingDirectory: dir.path,
        includeParentEnvironment: false,
        environment: {
          'PATH': '${dir.path}:/usr/bin:/bin',
          'RUNNER_TEMP': dir.path,
          'GITHUB_OUTPUT': output.path,
          'GITHUB_EVENT_NAME': 'workflow_dispatch',
          ...env,
        },
      );
    }

    test('PRは検証用、手動署名はmainと該当する候補ブランチ、公開はmainのみ', () {
      stub('git', 'exit 2');
      void check(String event, String branch, bool publish, String? expected) {
        final result = run(script('prepare', 'plan'), {
          'EVENT': event,
          'REF': 'refs/heads/$branch',
          'INPUT_PUBLISH': '$publish',
        });
        if (expected == null) {
          expect(result.exitCode, isNot(0), reason: branch);
          expect(output.readAsStringSync(), isNot(contains('sign=true')));
        } else {
          expect(result.exitCode, 0, reason: branch);
          expect(output.readAsStringSync(), contains('sign=$expected'));
          expect(
            output.readAsStringSync(),
            contains('publish=${event == 'push' || publish}'),
          );
        }
      }

      check('pull_request', 'test', false, 'false');
      check('workflow_dispatch', 'main', false, 'true');
      check('workflow_dispatch', 'codex/release-1.2.3', false, 'true');
      check('workflow_dispatch', 'codex/release-1.2.4', false, null);
      check('workflow_dispatch', 'codex/release-1.2.3', true, null);
      check('workflow_dispatch', 'other', false, null);
      check('workflow_dispatch', 'main', true, 'true');
      check('push', 'main', false, 'true');
    });

    test('署名用の4項目が1つでも欠ければ停止し、PRだけ検証鍵を許す', () {
      final code = script('android', 'keystore');
      final fields = {
        'KEYSTORE_BASE64': 'ZXhhbXBsZQ==',
        'STORE_PASSWORD': 'example',
        'KEY_ALIAS': 'example',
        'KEY_PASSWORD': 'example',
      };
      stub('keytool', 'exit 0');
      expect(
        run(code, {
          'SIGN': 'false',
          'GITHUB_EVENT_NAME': 'workflow_dispatch',
        }).exitCode,
        isNot(0),
      );
      expect(
        run(code, {
          'SIGN': 'false',
          'GITHUB_EVENT_NAME': 'pull_request',
        }).exitCode,
        0,
      );
      expect(output.readAsStringSync(), contains('signed=false'));
      expect(
        run(code, {
          'SIGN': 'true',
          'GITHUB_EVENT_NAME': 'pull_request',
          ...fields,
        }).exitCode,
        isNot(0),
      );
      expect(File('${dir.path}/release.jks').existsSync(), false);
      expect(run(code, {'SIGN': 'true', ...fields}).exitCode, 0);
      expect(output.readAsStringSync(), contains('signed=true'));
      expect(File('${dir.path}/release.jks').readAsStringSync(), 'example');
      for (final field in fields.keys) {
        expect(
          run(code, {'SIGN': 'true', ...fields, field: ''}).exitCode,
          isNot(0),
          reason: field,
        );
        expect(output.readAsStringSync(), isNot(contains('signed=true')));
      }
      expect(
        run(code, {'SIGN': 'true', ...fields, 'KEYSTORE_BASE64': '?'}).exitCode,
        isNot(0),
      );
      stub('keytool', 'exit 1');
      expect(run(code, {'SIGN': 'true', ...fields}).exitCode, isNot(0));
    });

    test('アップロード前のAPKと配布に使うファイルが異なれば公開を止める', () {
      // ローカルで照合までを実行する。公開コマンドはテスト用の処理にも渡さない。
      final source = (jobs['publish']['steps'] as List).last['run'] as String;
      final stop = source.indexOf('(cd dist && sha256sum');
      expect(stop, greaterThan(0));
      final code = source.substring(0, stop);
      expect(code, isNot(contains('gh release')));
      final dist = Directory('${dir.path}/dist')..createSync();
      File('${dist.path}/context-hub-client-macos-v1.2.3.zip').createSync();
      final apk = File('${dist.path}/context-hub-client-android-v1.2.3.apk')
        ..writeAsStringSync('sample');
      final env = {
        'VERSION': '1.2.3',
        'ANDROID_SIGNED': 'true',
        'ANDROID_CERTIFICATE': 'a' * 64,
        'ANDROID_CERTIFICATE_SHA256': 'a' * 64,
        'ANDROID_APK_SHA256':
            'af2bdbe1aa9b6ec1e2ade1d694f41fc71a831d0268e9891562113d8a62add1bf',
      };
      expect(run(code, env).exitCode, 0);
      expect(run(code, {...env, 'ANDROID_SIGNED': 'false'}).exitCode, isNot(0));
      expect(
        run(code, {...env, 'ANDROID_CERTIFICATE': 'b' * 64}).exitCode,
        isNot(0),
      );
      apk.writeAsStringSync('changed');
      expect(run(code, env).exitCode, isNot(0));
    }, skip: !Platform.isLinux);

    test('署名が一致するAPKだけを通し、検証失敗・異なる証明書・複数署名は止める', () {
      final checker = File('scripts/check_android_apk.sh').absolute.path;
      File('${dir.path}/sample.apk').writeAsStringSync('sample');
      final digest = 'a' * 64;
      final line = 'Signer #1 certificate SHA-256 digest: $digest';
      stub('apksigner', r'echo "$ANSWER"; exit "$STATUS"');
      void check(String answer, bool ok, {String? expected, int status = 0}) {
        final result = run(r'bash "$CHECK" sample.apk "$EXPECTED"', {
          'CHECK': checker,
          'EXPECTED': expected ?? digest,
          'ANSWER': answer,
          'STATUS': '$status',
        });
        expect(result.exitCode, ok ? equals(0) : isNot(0));
        if (ok) expect(result.stdout, '$digest\n');
        expect('${result.stdout}${result.stderr}', isNot(contains('架空の名義')));
      }

      check('Signer #1 certificate DN: 架空の名義\n$line', true);
      check('V3 Signer: certificate SHA-256 digest: $digest', true);
      check('V2 Signer: certificate SHA-256 digest: $digest', true);
      check(line, true, expected: 'test');
      check(line, false, expected: 'b' * 64);
      check(line, false, status: 1);
      check('', false);
      check('$line\nSigner #2 certificate SHA-256 digest: $digest', false);
      check('$line\nV2 Signer: certificate SHA-256 digest: ${'b' * 64}', false);
    });
  }, skip: Platform.isWindows);
}
