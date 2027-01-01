import 'json_record.dart';

const workActivationPath = '90_system/work/activation.json';
const workSwitchState = 'work-switch.json';
const oldItemMessage = '従来の項目の変更は停止中です。一覧を更新し、新しい画面で内容を確認してください。';

final _hash = RegExp(r'^[a-f0-9]{64}$');

/// 一覧の更新では [generation] だけが変わり、切り替え・切り戻しごとに [epoch] が進む。
class WorkActivation {
  const WorkActivation(this.epoch, this.mode, this.plan, this.generation);

  final int epoch;
  final String mode, plan;
  final String? generation;

  factory WorkActivation.read(String source) {
    final doc = JsonRecord.versioned(source);
    doc.check(
      'schema_version',
      doc.integer('schema_version') == 1 && doc.raw.length == 6,
    );
    doc.check('protocol', doc.integer('protocol') == 1);
    doc.check('generation', doc.raw.containsKey('generation'));
    final mode = doc.oneOf('mode', const [
      'staging',
      'active',
      'paused',
      'legacy',
    ]);
    return WorkActivation(
      doc.integer('epoch', min: 1),
      mode,
      doc.str('plan', pattern: _hash),
      doc.optStr('generation', pattern: _hash),
    );
  }

  bool samePlan(WorkActivation? other) =>
      other != null &&
      epoch == other.epoch &&
      plan == other.plan &&
      mode == other.mode;
}

/// 切り替え済みのVaultで同期が途切れても、旧形式へ自動で戻さないための端末の控え。
/// 表示の本文も本人の入力も保存しない。確認はこの端末・このVault・この切り替えだけに有効。
class WorkApproval {
  const WorkApproval(this.signal, this.enabled, this.generatedAt);

  final WorkActivation signal;
  final bool enabled;
  final DateTime? generatedAt;

  factory WorkApproval.read(Map raw) {
    final doc = JsonRecord(raw);
    return WorkApproval(
      WorkActivation(
        doc.integer('epoch', min: 1),
        doc.oneOf('mode', const ['staging', 'active', 'paused', 'legacy']),
        doc.str('plan', pattern: _hash),
        doc.optStr('generation', pattern: _hash),
      ),
      doc.boolean('enabled'),
      doc.optTime('generated_at'),
    );
  }

  Map<String, dynamic> toJson() => {
    'epoch': signal.epoch,
    'mode': signal.mode,
    'plan': signal.plan,
    'generation': signal.generation,
    'enabled': enabled,
    'generated_at': generatedAt?.toUtc().toIso8601String(),
  };

  bool permits(WorkActivation next) =>
      next.epoch > signal.epoch || next.samePlan(signal);

  bool continues(WorkActivation next, DateTime at) {
    final prior = generatedAt;
    if (prior == null || !next.samePlan(signal)) return true;
    return at.isAfter(prior) ||
        (at.isAtSameMomentAs(prior) && signal.generation == next.generation);
  }
}

/// 直前の宣言が残ったまま新しい切り替え履歴が届いたら、遅れている宣言での操作を止める。
/// 履歴のgenerationは開始時のものなので、一覧更新後の世代との照合には使わない。
class WorkDeclaration {
  const WorkDeclaration(this.latest, this.coherent);
  final WorkActivation? latest;
  final bool coherent;
  bool get initial => coherent && latest == null;

  static const _folder = '90_system/work/transitions/';
  static final _name = RegExp(r'^[0-9]{12}\.json$');

  factory WorkDeclaration.read(Map<String, String> files) {
    final raw = files[workActivationPath];
    WorkActivation? mirror;
    try {
      if (raw != null) mirror = WorkActivation.read(raw);
    } on FormatException {
      // 読めない場合も、既に届いた切り替え履歴の番号は覚えておく。
    }
    String? last;
    for (final path in files.keys) {
      if (!path.startsWith(_folder)) continue;
      if (!_name.hasMatch(path.substring(_folder.length))) {
        return WorkDeclaration(mirror, false);
      }
      if (last == null || path.compareTo(last) > 0) last = path;
    }
    if (last == null) {
      return WorkDeclaration(mirror, raw == null || mirror != null);
    }
    try {
      final recorded = WorkActivation.read(files[last]!);
      if (last !=
          '$_folder${recorded.epoch.toString().padLeft(12, '0')}.json') {
        return WorkDeclaration(mirror, false);
      }
      if (mirror == null ||
          mirror.epoch < recorded.epoch ||
          (mirror.epoch == recorded.epoch && !recorded.samePlan(mirror))) {
        return WorkDeclaration(recorded, false);
      }
      return WorkDeclaration(mirror, recorded.samePlan(mirror));
    } on FormatException {
      return WorkDeclaration(mirror, false);
    }
  }

  bool matches(WorkActivation? known) =>
      coherent &&
      (latest == null
          ? known == null
          : latest!.samePlan(known) && latest!.generation == known?.generation);
}
