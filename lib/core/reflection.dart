import 'models.dart';
import 'repository.dart';

/// この端末から保存したものが、Mac miniに反映される様子。左下（狭い画面では右上）の短い表示と、押したときの一覧に使う。
class Reflection {
  const Reflection({
    this.waiting = const [],
    this.refused = const [],
    this.unread = const [],
    this.last,
    this.since,
  });

  /// [repo]から求める。[mine]は、この端末から取り下げられる依頼か。
  /// [checkedAt]は最後にVaultを確かめた時刻（まだ確かめていなければnull）。
  factory Reflection.of(
    HubRepository repo, {
    required bool Function(IntakeStatus status) mine,
    DateTime? checkedAt,
  }) {
    final last = repo.review.generatedAt,
        since = last == null || checkedAt == null
        ? null
        : checkedAt.difference(last);
    return Reflection(
      waiting: [
        for (final s in repo.intake)
          if (s.state == 'waiting') s,
      ],
      // ほかの端末や、入れ直す前のこの端末が保存した依頼は、ここでは手当てできないので数えない（「保存と反映」には並ぶ）。
      refused: [
        for (final s in repo.intake)
          if (s.state == 'rejected' && mine(s)) s,
      ],
      unread: repo.organizeFailures,
      last: last,
      since: since == null || since.isNegative ? null : since,
    );
  }

  /// まだ受け取られていない依頼。
  final List<IntakeStatus> waiting;

  /// この端末から送って、受け付けられなかった依頼。
  final List<IntakeStatus> refused;

  /// AIの読み取りに失敗していて、やり直しを頼めるメモ。
  final List<HubRecord> unread;

  /// Mac miniが最後に反映した時刻と、それから最後に確かめるまでの時間。分からなければnull。
  final DateTime? last;
  final Duration? since;

  /// この時間を超えて反映がなければ、最後の反映を示す・手当てが要ると示す。
  static const quietAfter = Duration(hours: 3), lateAfter = Duration(hours: 12);

  int get failures => refused.length + unread.length;
  bool get late => since != null && since! > lateAfter;
  bool get quiet => since != null && since! > quietAfter;

  /// 失敗や遅れのように、手当てが要るか（朱で示す）。
  bool get trouble => failures > 0 || late;

  /// 示すことがあるか（狭い画面では、あるときだけ出す）。
  bool get notable => trouble || waiting.isNotEmpty || quiet;

  /// 短い表示。手当てが要るもの、反映待ち、最後の反映の順に、1つだけ出す。
  String get label => failures > 0
      ? '失敗 $failures件'
      : late
      ? '${span(since!)}、反映なし'
      : waiting.isNotEmpty
      ? '反映待ち ${waiting.length}件'
      : quiet
      ? '最後の反映 ${span(since!)}前'
      : '反映待ちなし';

  /// 時間の短い言い方（2日未満は時間、それより長ければ日数）。
  static String span(Duration value) =>
      value.inHours < 48 ? '${value.inHours}時間' : '${value.inDays}日';
}
