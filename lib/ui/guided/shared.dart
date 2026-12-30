import 'package:flutter/material.dart';

import '../../core/guided.dart';
import '../../storage/guided_store.dart';

/// 「AIと考える」の画面と設定で使う小さな文字。
const guidedSmall = TextStyle(fontSize: 12, height: 1.6);

/// 今月の利用の内訳（モデル別・種類別）と、料金表による概算額の行。
List<String> usageLines(GuidedUsage usage) {
  final lines = <String>[
    for (final e in usage.models.entries)
      '${e.key}: 入力${e.value.input}・キャッシュ書込${e.value.cacheWrite}・キャッシュ読取${e.value.cacheRead}・出力${e.value.output}トークン',
  ];
  final cost = estimateCost(usage.models);
  if (usage.models.isNotEmpty) {
    lines.add(
      '概算: 約\$${cost.usd.toStringAsFixed(2)}（$claudePricesAsOf時点の料金表による目安。請求額とは異なることがあります）',
    );
  }
  if (cost.unknown.isNotEmpty) {
    lines.add('料金表にないモデル（${cost.unknown.join('、')}）の分は概算に含みません。');
  }
  if (usage.partial) {
    lines.add('内訳のない以前の記録の分は、概算に含みません。');
  }
  if (usage.uncertain > 0) {
    lines.add(
      '応答が途中で途切れ、使ったトークンを数え切れなかった呼び出しが${usage.uncertain}回あります（その分の費用が発生している可能性があります）。',
    );
  }
  return lines;
}
