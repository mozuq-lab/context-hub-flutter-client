import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/secrets.dart';

void main() {
  test('本体の試験データと同じように検出して伏せる', () {
    final fixture =
        jsonDecode(
              File(
                'vendor/context-hub/packages/core/test/fixtures/secret-cases.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();
    expect(cases.length, greaterThan(15));
    for (final c in cases) {
      final text = c['text'] as String;
      expect(redactSecrets(text), c['redacted'], reason: c['name'] as String);
      expect(
        findSecrets(text).map((f) => f.label).toList(),
        List<String>.from(c['labels'] as List),
        reason: c['name'] as String,
      );
      final once = redactSecrets(text);
      expect(redactSecrets(once), once, reason: c['name'] as String);
    }
  });

  test('「PW」の鍵と、暗証番号・PINの数字を本体と同じように伏せる', () {
    // 本体の試験データ（secret-cases.json）に足した例と同じ。固定上流を進めた後は、上の試験が同じ例を読む。
    const cases = [
      (
        'PW: hunter22x と pw=abc12345',
        'PW: [伏せ字:パスワード等] と pw=[伏せ字:パスワード等]',
        2,
      ),
      ('mpw: abcdef12 と pwned: abcdef12', 'mpw: abcdef12 と pwned: abcdef12', 0),
      (
        '暗証番号：0412、PINは 9876、PINコード: 135790',
        '暗証番号：[伏せ字:パスワード等]、PINは [伏せ字:パスワード等]、PINコード: [伏せ字:パスワード等]',
        3,
      ),
      ('暗証番号は「0412」、pin=4321', '暗証番号は「[伏せ字:パスワード等]」、pin=[伏せ字:パスワード等]', 2),
      (
        '暗証番号：「0412」、PIN=「9876」',
        '暗証番号：「[伏せ字:パスワード等]」、PIN=「[伏せ字:パスワード等]」',
        2,
      ),
      (
        '暗証番号は2024年に変えた、PIN: 1234.5、PIN番号は0120-123-456、pin: 8080/tcp',
        '暗証番号は2024年に変えた、PIN: 1234.5、PIN番号は0120-123-456、pin: 8080/tcp',
        0,
      ),
      (
        '暗証番号は4桁で、spin: 1234 と PIN: 12a4、PIN: 123456789',
        '暗証番号は4桁で、spin: 1234 と PIN: 12a4、PIN: 123456789',
        0,
      ),
    ];
    for (final (text, redacted, count) in cases) {
      expect(redactSecrets(text), redacted, reason: text);
      expect(findSecrets(text), hasLength(count), reason: text);
      expect(redactSecrets(redacted), redacted, reason: text);
    }
  });

  test('種類ごとの件数を短く示す', () {
    final findings = findSecrets(
      'password=hunter2pass と token: abcdefgh と sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123',
    );
    expect(describeSecrets(findings), 'パスワード等×2、APIキー');
    expect(findSecrets('普通のメモ'), isEmpty);
  });

  test('鍵の名前の後に長い空白が続いても、伏せ字の検出に時間がかからない', () {
    // 後戻りが二乗に増えると5万字で数十秒かかる。混んだ環境でも誤って落ちないよう余裕を持たせる。
    final text = 'password${' ' * 50000}x';
    final watch = Stopwatch()..start();
    findSecrets(text);
    expect(watch.elapsedMilliseconds, lessThan(5000));
  });
}
