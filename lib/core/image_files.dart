import 'dart:math' as math;
import 'dart:typed_data';

/// アプリの中で表示する画像の種類と大きさの決まり。
///
/// 表示するのはPNG・JPEG・GIF・WebPだけ。名前で候補を選び、読んだ後に中身の先頭でも確かめる
/// （Vaultに書ける誰かが、別の種類のファイルを画像の名前で置いても、読み取り処理へ渡さないため）。

final _imageName = RegExp(r'\.(?:png|jpe?g|gif|webp)$', caseSensitive: false);

/// アプリの中で表示できる種類の名前か。
bool imageFileName(String name) => _imageName.hasMatch(name);

/// 中身の先頭が、表示できる画像の形か。
bool imageContent(Uint8List b) {
  bool at(int offset, List<int> bytes) =>
      b.length >= offset + bytes.length &&
      bytes.indexed.every((e) => b[offset + e.$1] == e.$2);
  return at(0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) ||
      at(0, const [0xff, 0xd8, 0xff]) ||
      at(0, 'GIF87a'.codeUnits) ||
      at(0, 'GIF89a'.codeUnits) ||
      (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits));
}

/// 本人が押さなくても読む大きさの上限。
const imageAutoBytes = 10 * 1024 * 1024;

/// アプリの中で表示する大きさの上限（ネイティブの上限と同じ）。これより大きいものは「開く」で見る。
const imageMaxBytes = 30 * 1024 * 1024;

/// 表示する画像の画素数の上限。小さなファイルでも、広げると端末のメモリを使い切るものがあるため。
const imageMaxPixels = 64 * 1000 * 1000;

/// 動く画像（コマが2つ以上のGIF・WebP）の画素数の上限。読み取り処理が縮めながら読めず、
/// 一度は元の大きさで広げるため、静止画より小さくする。
const animatedMaxPixels = 16 * 1000 * 1000;

/// 画像を縮めて読む大きさ（画素）。
class ImageBox {
  /// 枠に全体が収まる大きさ。
  const ImageBox.contain(this.width, this.height, {this.pixels = 24000000})
    : cover = false;

  /// 枠を埋める大きさ（はみ出す部分は切って見せる）。
  const ImageBox.cover(this.width, this.height, {this.pixels = 1000000})
    : cover = true;
  final double width, height;

  /// 縮めた後の画素数の上限。
  final int pixels;
  final bool cover;

  /// [w]×[h]の画像を縮める割合（広げないので1まで）。
  double scale(int w, int h) {
    final x = width / w, y = height / h;
    return [
      1.0,
      cover ? math.max(x, y) : math.min(x, y),
      math.sqrt(pixels / (w * h)),
    ].reduce(math.min);
  }

  /// [w]×[h]の画像を縮めた後の大きさ。極端に細長い画像でも、短い辺を1画素は残す。
  (int, int) target(int w, int h) {
    final s = scale(w, h);
    return s >= 1
        ? (w, h)
        : (math.max(1, (w * s).round()), math.max(1, (h * s).round()));
  }
}
