import 'package:budoux_dart/budoux.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 日本語の文節の区切り。アプリの起動時に1回だけモデルを読む。
class Phrases {
  Phrases._();

  static const _model = 'packages/budoux_dart/models/ja.json';
  static const _keep = 1000;

  static BudouX? _parser;

  /// 文 → つないだ文。同じ行を組み立て直すたびに分け直さない（古いものから手放す）。
  static final _joined = <String, String>{};

  /// 折り返しを禁じる、幅のない文字。
  static const _joiner = '\u2060';

  /// モデルを読む。読めなくても、文節で折り返さないだけで、画面はそのまま使える。
  static Future<void> load([AssetBundle? bundle]) async {
    if (_parser != null) return;
    try {
      _parser = BudouX(await (bundle ?? rootBundle).loadString(_model));
    } catch (_) {
      _parser = null;
    }
  }

  @visibleForTesting
  static void unload() {
    _parser = null;
    _joined.clear();
  }

  /// [text]を文節に分ける。モデルを読めていなければ、分けずに返す。
  static List<String> split(String text) => _parser?.parse(text) ?? [text];

  /// 文節の途中で折り返さない形にした文。画面に描くときだけ使う（コピーと読み上げには元の文を使う）。
  static String join(String text) {
    if (_parser == null || text.length < 2) return text;
    final kept = _joined.remove(text);
    if (kept != null) return _joined[text] = kept;
    final out = StringBuffer();
    for (final phrase in split(text)) {
      String? before;
      for (final char in phrase.characters) {
        // 英数字だけの並びはもともと途中で折れないので、和字が隣り合うところだけをつなぐ。
        if (before != null &&
            !_space(before) &&
            !_space(char) &&
            (_wide(before) || _wide(char))) {
          out.write(_joiner);
        }
        out.write(char);
        before = char;
      }
    }
    if (_joined.length >= _keep) _joined.remove(_joined.keys.first);
    return _joined[text] = '$out';
  }

  /// [join]で足した文字を除いた、元の文。
  static String plain(String joined) => joined.replaceAll(_joiner, '');

  static bool _wide(String char) => char.runes.first > 0x7f;
  static bool _space(String char) => char.trim().isEmpty;
}

/// 文節の途中で折り返さない文字。見出し・カードの題・まん中の列の行の文・知らせに使う。
///
/// 長い文（右の欄の説明・メモの本文）には使わない。文節で折ると行の長さがそろわず、かえって読みにくい。
/// [data]は元の文のままなので、文字を手がかりにするテストと読み上げは[Text]と同じに扱える。
/// 選んで写せるようにするときは`SelectablePhrase`を使う（描いている文には、折り返しを禁じる文字が入っている）。
class PhraseText extends Text {
  const PhraseText(
    super.data, {
    super.key,
    super.style,
    super.maxLines,
    super.overflow,
    super.textAlign,
  });

  @override
  Widget build(BuildContext context) {
    final defaults = DefaultTextStyle.of(context);
    var effective = defaults.style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      effective = effective.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final registrar = SelectionContainer.maybeOf(context),
        selection = DefaultSelectionStyle.of(context);
    final text = RichText(
      text: TextSpan(style: effective, text: Phrases.join(data!)),
      maxLines: maxLines ?? defaults.maxLines,
      overflow: overflow ?? defaults.overflow,
      textAlign: textAlign ?? defaults.textAlign ?? TextAlign.start,
      textScaler: MediaQuery.textScalerOf(context),
      textWidthBasis: defaults.textWidthBasis,
      textHeightBehavior: textHeightBehavior ?? defaults.textHeightBehavior,
      selectionRegistrar: registrar,
      selectionColor:
          selection.selectionColor ?? DefaultSelectionStyle.defaultColor,
    );
    return Semantics(
      label: data,
      textDirection: Directionality.of(context),
      child: ExcludeSemantics(
        child: registrar == null
            ? text
            : MouseRegion(
                cursor: selection.mouseCursor ?? SystemMouseCursors.text,
                child: text,
              ),
      ),
    );
  }
}
