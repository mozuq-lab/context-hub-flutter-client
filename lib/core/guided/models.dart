part of '../guided.dart';

// 「AIと考える」で呼ぶモデルとEffortの選択肢、Effortに応じた1回の呼び出しの上限（出力トークンと時間）。

/// 「AIと考える」で問いとまとめを作るモデルの既定。「AIの設定」で[guidedModels]から選び直せる。
const guidedModel = 'claude-opus-5-5';

/// 「AIの設定」で選べるモデル。[fallback]は、安全上の理由で断られたときにAnthropic側で
/// 別のモデルが代わりに答える仕組み（サーバー側の代替）を使えるか（Haikuにはない）。
typedef GuidedModelChoice = ({
  String id,
  String label,
  String note,
  bool fallback,
});

const guidedModels = <GuidedModelChoice>[
  (
    id: 'claude-opus-5-5',
    label: 'Opus 5.5',
    note: '問いとまとめの質をいちばん重視します（既定）。',
    fallback: true,
  ),
  (
    id: 'claude-sonnet-5-5',
    label: 'Sonnet 5.5',
    note: '費用はOpusの約半分で、応答も速めです。',
    fallback: true,
  ),
  (
    id: 'claude-haiku-5-5',
    label: 'Haiku 5.5',
    note: '費用がいちばん安く速いですが、問いやまとめは浅くなることがあります。安全上の理由で応答が控えられたときの代わりのモデルはありません。',
    fallback: false,
  ),
];

/// 「AIの設定」で選べるEffort（考える深さ）。深いほど時間と出力トークン（費用）が増える。
/// 3つのモデルのどれでも使える。
const guidedEfforts = <({String id, String label})>[
  (id: 'low', label: 'low（速い・浅め）'),
  (id: 'medium', label: 'medium（標準）'),
  (id: 'high', label: 'high（深め）'),
  (id: 'xhigh', label: 'xhigh（さらに深め）'),
  (id: 'max', label: 'max（最大）'),
];

/// 問いを作るときと、まとめを書くときのEffortの既定。
const guidedQuestionEffort = 'low', guidedSummaryEffort = 'medium';

/// 選べるEffortならそのまま、そうでなければ[fallback]。
String guidedEffortOr(Object? effort, String fallback) =>
    guidedEfforts.any((e) => e.id == effort) ? effort as String : fallback;

/// Effortに応じた1回の呼び出しの上限。深く考えるほど応答が長く遅くなるため、
/// 出力の上限（考える分を含む）と全体の時間を広げる。
({int maxTokens, Duration timeout}) _budget(String effort, Duration base) =>
    switch (effort) {
      'high' => (maxTokens: 32000, timeout: base * 1.5),
      'xhigh' => (maxTokens: 64000, timeout: base * 2),
      'max' => (maxTokens: 64000, timeout: base * 2.5),
      _ => (maxTokens: 16000, timeout: base),
    };

/// 選べるモデルのID（[guidedModels]にないものは既定に戻す）。
GuidedModelChoice guidedModelChoice(String? id) => guidedModels.firstWhere(
  (m) => m.id == id,
  orElse: () => guidedModels.first,
);
