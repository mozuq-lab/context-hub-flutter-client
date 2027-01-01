import 'models.dart';
import 'repository.dart';
import 'run_status.dart';

/// 送ったものの一覧に並べる依頼（新しい順）。端末ごとの好みや今日やることをそろえる依頼は、後から送ったものだけが残るので、同じ端末の
/// 同じまとまりの、最後の1件だけにする。断られたものなど、手当てが要るものは残す。
List<IntakeStatus> sentRequests(HubRepository repo) {
  final seen = <String>{};
  return [
    for (final s in repo.intake)
      if (s.sharing == null ||
          !const ['waiting', 'accepted'].contains(s.state) ||
          seen.add(s.sharing!))
        s,
  ];
}

/// 保存したもの（この端末とほかの端末の分）が、Mac miniに反映される様子。左下（狭い画面では右上）の短い表示と、
/// 押したときの一覧に使う。
class Reflection {
  const Reflection({
    this.waiting = const [],
    this.refused = const [],
    this.unread = const [],
    this.others = 0,
    this.unreadable = 0,
    this.missed = 0,
    this.last,
    this.since,
    this.halt,
    this.parts = const [],
  });

  /// [repo]から求める。[mine]は、この端末から保存した依頼か。
  /// [checkedAt]は最後にVaultを確かめた時刻（まだ確かめていなければnull）。
  factory Reflection.of(
    HubRepository repo, {
    required bool Function(IntakeStatus status) mine,
    int missed = 0,
    DateTime? checkedAt,
  }) {
    final listed = repo.review.generatedAt,
        run = repo.runStatus,
        last = run == null ? listed : run.reflectedAt(listed),
        since = last == null || checkedAt == null
            ? null
            : checkedAt.difference(last);
    // 動作状況の記録が古いとき（Mac miniが動いていない・記録を書かない版へ戻した）は、うまくいかなかったことを示さない。
    final cycle =
            run?.fresh(listed: listed, now: checkedAt, within: lateAfter) ??
                false
            ? run!.cycle
            : null,
        waiting = [
          for (final s in sentRequests(repo))
            if (s.state == 'waiting') s,
        ],
            // 見張りが動いていれば、その回とは別に受け取っている。待っているものがなければ、困ることはない。
            halted =
            cycle != null &&
            (cycle.halted ||
                cycle.blocked &&
                    waiting.isNotEmpty &&
                    !(run?.watch?.running ?? false));
    return Reflection(
      waiting: waiting,
      // ほかの端末や、入れ直す前のこの端末が保存した依頼は、ここでは手当てできないので数えない（送ったものの一覧には並ぶ）。
      refused: [
        for (final s in repo.intake)
          if (s.state == 'rejected' && mine(s)) s,
      ],
      unread: repo.organizeFailures,
      others: repo.intake
          .where(
            (s) =>
                s.state == 'conflict' ||
                s.state == 'unknown' ||
                s.state == 'rejected' && !mine(s),
          )
          .length,
      unreadable: repo.problemPaths.where((p) => p.startsWith('Input/')).length,
      missed: missed,
      last: last,
      since: since == null || since.isNegative ? null : since,
      halt: halted ? cycle : null,
      parts: cycle == null || halted ? const [] : cycle.missed,
    );
  }

  /// まだ受け取られていない依頼。
  final List<IntakeStatus> waiting;

  /// この端末から送って、受け付けられなかった依頼（途中で止まっているものも含む）。
  final List<IntakeStatus> refused;

  /// AIの読み取りに失敗していて、やり直しを頼めるメモ。
  final List<HubRecord> unread;

  /// 待っているのでも、この端末で手当てできるのでもない、片付いていない依頼の数
  /// （同期の競合・状態を確かめられないもの・ほかの端末の断られた依頼）。
  final int others;

  /// この版で読めない依頼のファイルの数（新しい版のアプリが書いたもの・同期の途中のもの）。送ったものの一覧にも並ばない。
  final int unreadable;

  /// この端末で取り消したのに、Mac miniが先に受け取っていた依頼の数。取り消してから[missedFor]の間だけ知らせる
  /// （送ったものの一覧には、そのあとも残る）。
  final int missed;
  static const missedFor = Duration(days: 3);

  /// Mac miniが最後に反映した時刻と、それから最後に確かめるまでの時間。分からなければnull。
  final DateTime? last;
  final Duration? since;

  /// Mac miniは動いているのに、反映が途中で止まった、最後の回。止まっていない・記録を書かない本体ではnull。
  final RunCycle? halt;

  /// 止まらずに終わった最後の回で、できなかったこと。
  final List<String> parts;

  /// この時間を超えて反映がなければ、最後の反映を示す・手当てが要ると示す。
  static const quietAfter = Duration(hours: 3), lateAfter = Duration(hours: 12);

  int get failures => refused.length + unread.length;
  bool get late => since != null && since! > lateAfter;
  bool get quiet => since != null && since! > quietAfter;

  /// 反映が届かないままか（途中で止まっている・長いあいだ返事がない）。
  bool get stuck => halt != null || late;

  /// 失敗や遅れのように、手当てが要るか（朱で示す）。
  bool get trouble => failures > 0 || stuck;

  /// 書いたものを、Mac miniがぜんぶ受け取ったと言えるか。
  bool get clear =>
      waiting.isEmpty &&
      refused.isEmpty &&
      unread.isEmpty &&
      others == 0 &&
      unreadable == 0;

  /// 示すことがあるか（狭い画面では、あるときだけ出す）。
  bool get notable => trouble || waiting.isNotEmpty || missed > 0 || quiet;

  /// 短い表示。手当てが要るもの、反映待ち、取り消せなかったもの、最後の反映の順に、1つだけ出す。失敗があるときは、反映待ちの件数も
  /// 隠さない。
  String get label => failures > 0
      ? waiting.isEmpty
            ? '失敗 $failures件'
            : '失敗 $failures件・待ち ${waiting.length}件'
      : flow;

  /// 失敗を除いた短い表示（失敗を別の行に出すとき）。
  String get flow => halt != null
      ? '反映が停止中'
      : late
      ? '${span(since!)}、反映なし'
      : waiting.isNotEmpty
      ? '反映待ち ${waiting.length}件'
      : missed > 0
      ? '取り消せなかった $missed件'
      : quiet
      ? '最後の反映 ${span(since!)}前'
      : '反映待ちなし';

  /// 時間の短い言い方（2日未満は時間、それより長ければ日数）。
  static String span(Duration value) =>
      value.inHours < 48 ? '${value.inHours}時間' : '${value.inDays}日';
}
