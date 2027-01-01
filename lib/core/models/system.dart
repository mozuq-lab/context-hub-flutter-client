part of '../models.dart';

// 本体の運用の状態（バックアップの確認・作業記録の下書き・受付の状況・生成物の競合・人の登録の依頼）。

/// 本体の`ctx backup verify`が残した、バックアップから復元できるかの確認結果の1件。
class BackupCheck {
  const BackupCheck({
    required this.id,
    required this.archive,
    required this.archiveCreatedAt,
    required this.checkedAt,
    required this.ok,
    required this.issueCount,
    required this.maxAgeDays,
    this.encrypted = false,
  });
  final String id, archive;

  /// ageで暗号化したバックアップ（.tar.gz.age）を復号して確かめた。
  final bool encrypted;
  final DateTime archiveCreatedAt, checkedAt;
  final bool ok;
  final int issueCount;

  /// 確認したときの本体の目安（backup.verifyMaxAgeDays）。
  final int maxAgeDays;
}

/// 「最後に確かめた復元点」。本体のbackupStatus・backupHomeLineと同じ決め方で表示する。
class BackupStatus {
  const BackupStatus({this.latest, this.restorePoint});

  /// 最後の確認と、確かめた復元点（復元できた確認のうち、いちばん新しいバックアップ）。確認がなければnull。
  final BackupCheck? latest, restorePoint;

  /// 本体のrestorePointOfと同じく、復元できたいちばん新しいバックアップ（同じなら後の確認）を復元点にする。
  /// 古いアーカイブを後から確かめても、復元点は古くならない。[checks]は確認した順。
  factory BackupStatus.of(List<BackupCheck> checks) {
    BackupCheck? point;
    for (final c in checks) {
      if (c.ok &&
          (point == null ||
              !c.archiveCreatedAt.isBefore(point.archiveCreatedAt))) {
        point = c;
      }
    }
    return BackupStatus(latest: checks.lastOrNull, restorePoint: point);
  }
  bool get isEmpty => latest == null;
  static int _days(DateTime from, DateTime now) {
    final d = now.toUtc().difference(from.toUtc()).inDays;
    return d < 0 ? 0 : d;
  }

  /// 復元点が何日前のバックアップか。
  int? ageDays(DateTime now) =>
      restorePoint == null ? null : _days(restorePoint!.archiveCreatedAt, now);

  /// 設定に出す1行。復元できた確認がなければnull。
  String? line(DateTime now) {
    final point = restorePoint;
    if (point == null) return null;
    final checked = _days(point.checkedAt, now);
    final t = point.archiveCreatedAt.toUtc().add(const Duration(hours: 9));
    String two(int n) => n.toString().padLeft(2, '0');
    return '最後に確かめた復元点: ${calendarDay(point.archiveCreatedAt)} ${two(t.hour)}:${two(t.minute)}の${point.encrypted ? '暗号化した' : ''}バックアップ（${ageDays(now)}日前 / ${checked == 0 ? '今日' : '$checked日前に'}復元できることを確認）';
  }

  /// 本人に知らせる注意。最後の確認が失敗した、または復元点が目安より古い。
  List<String> warnings(DateTime now) {
    final last = latest, point = restorePoint;
    if (last == null) return const [];
    return [
      if (!last.ok)
        '最後の確認でバックアップ（${last.archive}）から復元できませんでした（${last.issueCount}件の問題）。Mac miniで「ctx backup status」の内容を確かめ、バックアップを取り直してください。',
      if (point != null && ageDays(now)! > last.maxAgeDays)
        '確かめた復元点が${ageDays(now)}日前のバックアップです（目安は${last.maxAgeDays}日以内）。バックアップが続いているかを確認し、Mac miniで「ctx backup verify」を実行してください。',
    ];
  }
}

/// 本人が設定したリポジトリのコミット履歴から本体が作った、作業記録の下書き。
class GitDraft {
  GitDraft({
    required this.id,
    required this.projectId,
    required this.repo,
    required this.text,
    required this.hash,
    required this.commitCount,
    this.createdAt,
  });
  final String id, projectId, repo, text, hash;
  final int commitCount;
  final DateTime? createdAt;
}

class IntakeStatus {
  final String id, path;

  /// 受付の一覧に出す見出し。
  String title;
  final DateTime? at;

  /// 依頼の種類（受付ファイルの`operation`）。
  final String operation;

  /// 取り消すと、本人の書いた文ごと消える依頼か（メモ・足した行動・質問への答え・手順・ひとこと・理由など）。
  /// 印や日付だけの依頼は、同じ操作をやり直せる。
  final bool written;

  /// この依頼で答えた件数（候補をまとめて「やらない」にする依頼では、候補の数。ほかの依頼は1）。
  final int count;
  String state, detail;

  /// 断られたのではなく、途中で止まった依頼か（[state]は`rejected`のまま）。Mac miniが動くたびに続きから試すので、この端末からは
  /// 片付けられない。
  bool retrying = false;

  /// 端末ごとの好み（今日やることを含む）をほかの端末とそろえる依頼の、送った端末とまとまり。ほかの依頼ではnull。
  /// 同じ端末が続けて送ったものは、最後の1件だけを並べて数える（`sentRequests`）。
  String? sharing;

  /// [sharing]の依頼を、本体が受け取った時刻と、記録したまとまり（ほかの端末の変更のほうが新しければ、記録しない）。まだ受け取られて
  /// いなければnull。
  ({DateTime? at, List groups})? received;
  IntakeStatus({
    required this.id,
    required this.path,
    required this.title,
    this.at,
    this.operation = '',
    this.written = true,
    this.count = 1,
    this.state = 'waiting',
    this.detail = '',
  });
}

/// 受け付けられなかった、ふつうのメモか資料（「メモを書く」の画面で書き直せるもの）。続き・項目についてのメモ・問いへの答え・編集・足した
/// やることは、元の画面から書き直してもらう。
class RefusedMemo {
  const RefusedMemo({
    required this.requestId,
    required this.text,
    this.project,
    this.happenedOn,
    this.reference = false,
    this.referenceTitle,
    this.fileName,
    this.noResearch = false,
  });
  final String requestId, text;

  /// 最初に「調べて:」などの印を付けたメモを、「調べてまとめる」に頼まないと選んでいたか（`research: false`）。
  final bool noResearch;

  /// 選んでいたプロジェクト・いつのことか・資料の名前・添えていたファイルの名前（選んでいなければnull）。
  /// 日付を選んでいないメモを、書いた日より後に書き直すときは、書いた日のこととする（送り直した日のことにしない）。
  final String? project, happenedOn, referenceTitle, fileName;
  final bool reference;
}

/// 手で書き換えたため更新が止まったNOW。本体の`conflict-resolve`で生成版に戻せる。
class NowConflict {
  /// 本体が退避した最新の生成版（`90_system/conflicts/NOW.<id>.<ULID>.md`）。
  final String latestPath;

  /// 退避の件数。旧版の本体は再生成のたびに1件ずつ増やす。
  final int count;

  /// 確認時点のNOW.mdのhash。依頼に結び付ける。
  final String nowHash;

  /// 手で変えた（最後に書いた生成版にない）行。
  final List<String> manualLines;

  /// 手で変える前の生成版と比べたか。falseは基準がなく最新の退避と比べた結果。
  final bool comparedWithGenerated;
  const NowConflict({
    required this.latestPath,
    required this.count,
    required this.nowHash,
    required this.manualLines,
    required this.comparedWithGenerated,
  });
}

/// 本体のconflict-resolveで戻せるNOWの対象パス。
String nowTargetPath(String projectId) => '10_projects/$projectId/NOW.md';

/// 現在の内容のうち、基準の生成版にない行（前後の空白を除き、重複は1つにする）。本体のmanualLinesと同じ。
List<String> manualLinesOf(String current, String generated) {
  final known = generated.split(RegExp(r'\r?\n')).map((l) => l.trim()).toSet();
  final seen = <String>{};
  return [
    for (final line in current.split(RegExp(r'\r?\n')).map((l) => l.trim()))
      if (line.isNotEmpty && !known.contains(line) && seen.add(line)) line,
  ];
}

/// Miniでの受付・定義の同期を待っている、アプリからの人の登録依頼。
class PendingPersonAdd {
  PendingPersonAdd({
    required this.requestId,
    required this.personId,
    required this.name,
    required this.aliases,
    required this.state,
  });
  final String requestId, personId, name, state;
  final List<String> aliases;
}
