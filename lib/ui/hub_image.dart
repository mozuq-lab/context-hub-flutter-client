import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/attachments.dart';
import '../core/image_files.dart';
import '../core/repository.dart' show HubRepository;
import '../storage/vault_access.dart';
import 'parts.dart';

// メモに添えた画像の表示。画面に出すときに1枚ずつ読み、縮めた画像だけをメモリに持つ。端末には写しを残さない。

/// 表示する画像の元（Vaultのファイルか、添える前に選んだファイル）。
class HubImageSource {
  HubImageSource._(this.identity, this.name, this.bytes, this.read);

  /// メモに添えたファイル。表示できない種類・端末・架空サンプルならnull。
  static HubImageSource? file(HubController c, HubFile file) =>
      !c.imagesAvailable || !imageFileName(file.name)
      ? null
      : HubImageSource._(
          (c.location?.handle, file.path),
          file.name,
          file.bytes,
          (max) => c.readVaultImage(file, maxBytes: max),
        );

  /// 添える前に選んだファイル。
  static HubImageSource? picked(HubController c, PickedAttachment file) =>
      !c.imagesAvailable || !imageFileName(file.name)
      ? null
      : HubImageSource._(
          file.token,
          file.name,
          file.bytes,
          (max) => c.readPickedImage(file, maxBytes: max),
        );

  /// 同じ画像かどうかを見分ける値。
  final Object identity;
  final String name;

  /// 記録にある大きさ（実際の大きさは読むときに端末が確かめる）。
  final int bytes;
  final Future<Uint8List> Function(int maxBytes) read;
}

/// 一覧の画像を同時に読まないための順番（1枚分より多くの元のデータをメモリに置かない）。
bool _reading = false;
final _waiters = <Completer<void>>[];

/// [source]を読み、[box]に合わせて縮めた最初の1コマを返す。読めない理由は本人向けの文で投げる。
/// [active]がfalseになったら（表示する部品がなくなったら）、順番が来ても読まない。
Future<ui.Image?> loadHubImage(
  HubImageSource source,
  ImageBox box, {
  int maxBytes = imageMaxBytes,
  bool queued = true,
  bool Function()? active,
}) async {
  Future<ui.Image?> load() async {
    if (active?.call() == false) return null;
    return _decode(await source.read(maxBytes), box);
  }

  if (!queued) return load();
  if (_reading) {
    final turn = Completer<void>();
    _waiters.add(turn);
    await turn.future;
  }
  _reading = true;
  try {
    return await load();
  } finally {
    // 待っているものがあれば、読んでいる印を残したまま順番を渡す。
    _waiters.isEmpty ? _reading = false : _waiters.removeAt(0).complete();
  }
}

const _undisplayable = '画像として表示できません（壊れているか、対応していない形です）。';
const _tooManyPixels = '画像の縦横が大きすぎて、ここには表示できません。';

Future<ui.Image> _decode(Uint8List bytes, ImageBox box) async {
  if (!imageContent(bytes)) throw StateError(_undisplayable);
  // 縮める前の縦横（写真の向きの情報を反映した後）。
  var w = 0, h = 0, tooMany = false;
  void limit(int pixels) {
    if (w * h <= pixels) return;
    tooMany = true;
    throw StateError(_tooManyPixels);
  }

  try {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (width, height) {
        w = width;
        h = height;
        limit(imageMaxPixels);
        final (tw, th) = box.target(w, h);
        return ui.TargetImageSize(width: tw, height: th);
      },
    );
    try {
      if (codec.frameCount > 1) limit(animatedMaxPixels);
      final frame = (await codec.getNextFrame()).image;
      final (tw, th) = box.target(w, h);
      if (tw == frame.width && th == frame.height) return frame;
      // 動く画像は読み取り処理が縮めないので、描き直して縮め、元の大きさのものはすぐに手放す。
      try {
        return await _shrink(frame, tw, th);
      } finally {
        frame.dispose();
      }
    } finally {
      codec.dispose();
    }
  } catch (_) {
    throw StateError(tooMany ? _tooManyPixels : _undisplayable);
  }
}

Future<ui.Image> _shrink(ui.Image image, int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
    Offset.zero & Size(width.toDouble(), height.toDouble()),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

/// 添えた画像1枚。読むまでと読めないときは、文か印で示す。押すと全画面で開く。
class HubImage extends StatefulWidget {
  /// 本文の下・添える画面の画像。[maxHeight]までの高さに収める。
  const HubImage({
    super.key,
    required this.controller,
    required this.source,
    this.maxHeight = 420,
  }) : thumbnail = false;

  /// 一覧の小さな画像。大きなファイルは読まず、印だけを出す。
  const HubImage.thumbnail({
    super.key,
    required this.controller,
    required this.source,
  }) : thumbnail = true,
       maxHeight = 72;
  final HubController controller;
  final HubImageSource source;
  final double maxHeight;
  final bool thumbnail;

  @override
  State<HubImage> createState() => _HubImageState();
}

class _HubImageState extends State<HubImage> {
  static const _maxWidth = 900.0;
  ui.Image? _image;
  String? _problem;

  /// 大きいので、本人が押すまで読まない。
  bool _waiting = false;
  HubRepository? _seen;
  int _load = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 画面の細かさを使うので、最初の読み取りはここで始める。
    if (_load == 0) _start();
  }

  @override
  void didUpdateWidget(HubImage old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
    if (old.source.identity != widget.source.identity) {
      _image?.dispose();
      _image = null;
      _start();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _load++;
    _image?.dispose();
    super.dispose();
  }

  /// まだ届いていなかったファイルは、Vaultを読み直したときにもう一度読む。
  void _changed() {
    if (_problem != null &&
        !const {_undisplayable, _tooManyPixels}.contains(_problem) &&
        _problem != attachmentFailureMessages['file_too_large'] &&
        widget.controller.repository != _seen) {
      setState(_start);
    }
  }

  void _start({bool asked = false}) {
    final run = ++_load;
    _seen = widget.controller.repository;
    _problem = null;
    _waiting = !asked && widget.source.bytes > imageAutoBytes;
    if (_waiting) return;
    final dpr = MediaQuery.devicePixelRatioOf(context),
        height = widget.maxHeight * dpr;
    unawaited(
      _read(
        run,
        widget.thumbnail
            ? ImageBox.cover(height, height)
            : ImageBox.contain(_maxWidth * dpr, height),
        asked ? imageMaxBytes : imageAutoBytes,
      ),
    );
  }

  Future<void> _read(int run, ImageBox box, int maxBytes) async {
    try {
      final image = await loadHubImage(
        widget.source,
        box,
        maxBytes: maxBytes,
        active: () => run == _load,
      );
      if (image == null) return;
      if (run != _load) return image.dispose();
      setState(() => _image = image);
    } catch (e) {
      if (run != _load) return;
      final message = HubController.message(e);
      setState(() {
        // 記録にある大きさより実際が大きいときも、本人が押せば読む（一覧では、メモを開いて見る）。
        if (!widget.thumbnail &&
            maxBytes < imageMaxBytes &&
            message == attachmentFailureMessages['file_too_large']) {
          _waiting = true;
        } else {
          _problem = message;
        }
      });
    }
  }

  void _open() => showHubImage(context, widget.source);

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (widget.thumbnail) return _thumbnail(context, image);
    if (image != null) {
      return _tappable(
        ConstrainedBox(
          constraints: BoxConstraints(
            // 小さな画像は広げない。
            maxWidth: math.min(_maxWidth, image.width.toDouble()),
            maxHeight: widget.maxHeight,
          ),
          child: AspectRatio(
            aspectRatio: image.width / image.height,
            child: RawImage(image: image, fit: BoxFit.contain),
          ),
        ),
      );
    }
    if (_waiting) {
      return widget.source.bytes > imageMaxBytes
          ? Text(
              attachmentFailureMessages['file_too_large']!,
              key: const Key('hub-image-problem'),
              style: noteStyle(context),
            )
          : OutlinedButton.icon(
              key: const Key('hub-image-load'),
              style: compactOutlinedStyle(context),
              icon: const Icon(Icons.image_outlined, size: 18),
              label: Text(
                widget.source.bytes > imageAutoBytes
                    ? '画像を表示（${fileSizeLabel(widget.source.bytes)}）'
                    : '画像を表示',
              ),
              onPressed: () => setState(() => _start(asked: true)),
            );
    }
    return Text(
      _problem ?? '画像を読み込んでいます…',
      key: Key(_problem == null ? 'hub-image-loading' : 'hub-image-problem'),
      style: noteStyle(context),
    );
  }

  Widget _tappable(Widget child) => Semantics(
    button: true,
    image: true,
    label: '画像 ${widget.source.name} を全画面で開く',
    onTap: _open,
    excludeSemantics: true,
    child: Tooltip(
      message: '全画面で開く',
      child: Stack(
        children: [
          child,
          Positioned.fill(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(key: const Key('hub-image'), onTap: _open),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _thumbnail(BuildContext context, ui.Image? image) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox.square(
        dimension: widget.maxHeight,
        child: image != null
            ? _tappable(
                SizedBox.expand(
                  child: RawImage(image: image, fit: BoxFit.cover),
                ),
              )
            : ColoredBox(
                color: scheme.surfaceContainerHighest,
                child: _problem == null
                    ? null
                    : Tooltip(
                        message: _problem,
                        child: Icon(
                          Icons.image_not_supported_outlined,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
              ),
      ),
    );
  }
}

/// 画像を全画面で開く。拡大・縮小と移動ができる。
Future<void> showHubImage(BuildContext context, HubImageSource source) =>
    showDialog<void>(
      context: context,
      builder: (_) => Dialog.fullscreen(
        key: const Key('hub-image-full'),
        child: Scaffold(
          // 閉じるボタンは、ほかのダイアログと同じく右上に置く。
          appBar: AppBar(
            automaticallyImplyLeading: false,
            title: Text(source.name, overflow: TextOverflow.ellipsis),
            actions: const [CloseButton(), SizedBox(width: 8)],
          ),
          body: SafeArea(child: _FullImage(source: source)),
        ),
      ),
    );

class _FullImage extends StatefulWidget {
  const _FullImage({required this.source});
  final HubImageSource source;

  @override
  State<_FullImage> createState() => _FullImageState();
}

class _FullImageState extends State<_FullImage> {
  ui.Image? _image;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      // 拡大しても読めるよう、細かく読む。本人が開いた1枚なので、一覧の順番を待たない。
      final image = await loadHubImage(
        widget.source,
        const ImageBox.contain(8192, 8192),
        queued: false,
      );
      if (!mounted) return image?.dispose();
      setState(() => _image = image);
    } catch (e) {
      if (mounted) setState(() => _problem = HubController.message(e));
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_image) {
    final image? => InteractiveViewer(
      maxScale: 8,
      child: SizedBox.expand(
        child: Semantics(
          image: true,
          label: widget.source.name,
          child: RawImage(
            image: image,
            // 小さな画像は広げず、大きな画像は画面に収める。
            fit: BoxFit.scaleDown,
            filterQuality: FilterQuality.medium,
          ),
        ),
      ),
    ),
    null => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(_problem ?? '画像を読み込んでいます…'),
      ),
    ),
  };
}
