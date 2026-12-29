import 'package:context_hub_client/core/parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('行の文から、強調・コード・リンクの印だけを除く', () {
    for (final (given, shown) in [
      ('**必ず**出す', '必ず出す'),
      ('`make all` を動かす', 'make all を動かす'),
      ('[手順](https://example.com/a(1)) を読む', '手順 を読む'),
      ('[[2026-11-01_メモ]] の続き', '2026-11-01_メモ の続き'),
      ('[[2026-11-01_メモ|先月のメモ]] の続き', '先月のメモ の続き'),
      ('![図](05_files/a.png)', '図'),
      // 印ではないものは、そのまま残す。
      ('3 * 4 * 5 を計算', '3 * 4 * 5 を計算'),
      ('snake_case_name を直す', 'snake_case_name を直す'),
      ('予算[仮]を出す', '予算[仮]を出す'),
      ('', ''),
    ]) {
      expect(plainInline(given), shown);
    }
  });

  test('メモの本文から、見出し・箇条書き・引用・コードの囲みを除き、行は残す', () {
    expect(
      plainText('''
# 打ち合わせ

- [ ] **会場**に電話する
- 台数を確かめる
> 引用の文
1. 最初にすること
```dart
final x = 1;
```
'''),
      '''
打ち合わせ

会場に電話する
台数を確かめる
引用の文
最初にすること

final x = 1;''',
    );
  });

  group('もとのメモの抜き出し', () {
    const memo =
        '今日は朝から打ち合わせだった。先方の希望は来月の頭。'
        '帰りに倉庫へ寄って、ついでに棚の寸法を測り直した。'
        '会場の駐車場が何台分あるか、まだ分かっていないので確かめたい。'
        '夜は早めに切り上げて、明日の準備をした。';

    test('短いメモは、全部を1行にして出す', () {
      expect(sourceExcerpt('会場に\n電話する。', '会場に電話する'), '会場に 電話する。');
    });

    test('長いメモは、拾った文にいちばん近いところから出す', () {
      final text = sourceExcerpt(memo, '会場の駐車場の台数を確かめる');
      expect(text, startsWith('…会場の駐車場が何台分あるか'));
      expect(text.length, lessThanOrEqualTo(74));
    });

    test('近いところが見つからなければ、メモの頭から出す', () {
      final text = sourceExcerpt(memo, 'zzz');
      expect(text, startsWith('今日は朝から'));
      expect(text, endsWith('…'));
    });

    test('句点のない長い文と、絵文字の途中では壊さない', () {
      final long = '${'あ' * 71}👨‍👩‍👧${'い' * 40}',
          text = sourceExcerpt(long, 'い' * 5);
      expect(text, startsWith('あ'));
      // 文字の片割れを残さない。
      expect(text.runes.any((r) => r >= 0xD800 && r <= 0xDFFF), isFalse);
    });
  });
}
