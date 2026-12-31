import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/parser.dart' show sourceExcerpt;
import '../core/repository.dart';
import 'hub/next_row.dart' show nextWritten;
import 'look/look.dart';
import 'look/tap.dart';

/// もとのメモ。[own]は自分が書いたメモか（falseならAIの作業の記録）。
typedef NextSource = ({String text, bool own, String when, String recordId});

/// [record]を、もとのメモとして出すときの文と日付。自分のメモは、[item]の元になっていそうなところから抜き出す。
/// 足したやることの記録（文は項目そのもの）ではnull。
NextSource? memoSource(
  HubRepository repo,
  HubRecord record, {
  String item = '',
}) {
  if (record.kind == 'action') return null;
  final own = record.origin == 'user-note',
      latest = repo.correctionChainOf(record.id)?.last ?? record,
      text = own ? sourceExcerpt(latest.body, item, size: 72) : '',
      at = record.at ?? record.receivedAt;
  return (
    text: text.isEmpty ? record.title : text,
    own: own,
    when: at == null ? '' : nextWritten(hubToday(at), hubToday()),
    recordId: record.id,
  );
}

/// もとのメモの1件。押すと記録を開く。AIの作業の記録は、自分の文と読み違えないよう、頭にそう書く。
///
/// [name]は、自分のメモの読み上げでの呼び方、[other]は、自分の文でない記録の呼び方。[above]は、すぐ上に出している文（題など）で、メモの文がそれと同じなら、文は繰り返さず、
/// [name]と日付だけにする。[edited]は、AIが読んだ後にメモを書き直したとき（文は、いまのメモのもの）。
class MemoLine extends StatelessWidget {
  const MemoLine(
    this.source, {
    super.key,
    required this.onTap,
    this.name = 'もとのメモ',
    this.other = 'AIの作業の記録',
    this.above = const [],
    this.edited = false,
  });
  final NextSource source;
  final VoidCallback? onTap;
  final String name, other;
  final List<String> above;
  final bool edited;

  static String _bare(String text) =>
      text.replaceAll(RegExp(r'\s+|[。．.]+$', multiLine: true), '');

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        size = look.touch ? 16.0 : 15.0,
        when = [
          if (source.when.isNotEmpty) source.when,
          if (edited) '編集済み',
        ].join('・'),
        same = above.any((text) => _bare(text) == _bare(source.text));
    return HubTap(
      radius: 6,
      label: '${source.own ? name : other}: ${source.text}、$when',
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: look.touch ? 48 : 28),
        child: Text.rich(
          TextSpan(
            children: [
              if (!source.own || same)
                TextSpan(
                  text: source.own ? name : other,
                  style: look.noteStyle.copyWith(height: 1.9),
                ),
              if (!source.own && !same) const TextSpan(text: '\u3000'),
              if (!same)
                TextSpan(
                  text: source.text,
                  style: source.own
                      ? look.ownStyle(size).copyWith(height: 1.9)
                      : look.bodyStyle.copyWith(color: look.sub),
                ),
              if (when.isNotEmpty)
                TextSpan(text: '\u3000$when', style: look.numberStyle),
            ],
          ),
        ),
      ),
    );
  }
}
