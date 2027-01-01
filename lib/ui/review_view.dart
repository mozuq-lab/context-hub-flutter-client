import 'dart:async';

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart'
    show HubRecord, ReversalState, UndoAnswer, answerIdPattern, hubToday;
import '../core/parser.dart';
import '../core/repository.dart';
import '../core/review_candidates.dart';
import 'ask_before.dart';
import 'dialogs/guide_dialog.dart';
import 'hub/next_row.dart' show nextWritten;
import 'labels.dart';
import 'look/buttons.dart';
import 'look/choices.dart' show hubLabelWidth;
import 'look/facts.dart';
import 'look/focus_block.dart';
import 'look/look.dart';
import 'look/phrase_text.dart';
import 'look/row.dart' show HubRow;
import 'look/select.dart';
import 'look/tap.dart' show PressHold;
import 'markdown_view.dart';
import 'notice.dart';
import 'notice_box.dart';
import 'parts.dart' show pagePadding;
import 'record_view.dart';
import 'undo.dart';
import 'waiting_line.dart';
import 'write_parts.dart' show WriteQuote;

part 'review/content.dart';
part 'review/decision.dart';
part 'review/places.dart';
part 'review/policy_folds.dart';
part 'review/requests.dart';
part 'review/row_labels.dart';

/// プロジェクト案・方針の候補1件の詳細。内容ともとのメモを読んで、決める。決めた後は、見直す・使うのをやめる・元に戻す。
///
/// 上から、種類と様子・内容の文・知らせ・理由・もとのメモ・まとめた候補・決めるところ・くわしい情報を並べる。
class ReviewDetail extends StatefulWidget {
  const ReviewDetail({
    super.key,
    required this.controller,
    required this.id,
    required this.identity,
    this.places,
  });
  final HubController controller;
  final String id, identity;

  /// 使う場所に選んだもの（候補のID → [AdoptionPlace]の鍵）。「確認」で選んだ場所を引き継ぎ、ここで選んだ場所を「確認」にも残す。
  final Map<String, String>? places;
  @override
  State<ReviewDetail> createState() => _ReviewDetailState();
}

class _ReviewDetailState extends State<ReviewDetail> {
  /// 答えを送っている途中か、送った直後で、まだ押した分を受けないか（続けて押した2回目が、替わって出た「取り消す」に
  /// 当たらないようにする）、「くわしい情報」を開いているか。
  bool busy = false, _held = false, _info = false;
  Timer? _hold;

  /// まとめた案のうち、この答えから外した案。
  final excluded = <String>{};
  late final Map<String, String> places = widget.places ?? {};

  HubController get c => widget.controller;
  ReviewRepository get review => c.review!;

  /// いま答えを送れるか。読み込みや、ほかの依頼の保存の間は、押した後に終わるのを待って送る。
  bool get ready => !busy && c.captureWarning == null;

  /// 拡張から描き直す（`setState`は`State`のサブクラスの中でしか呼べないため）。
  void update(VoidCallback change) => setState(change);

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  /// 答え・依頼を1つ送る。結果と失敗は、下の案内で知らせる（送っている間に「戻る」を押したときは、戻った先の画面で）。
  /// [request]は、確かめる画面で「やめる」を選んだときだけfalseを返す。
  Future<void> send(Future<bool> Function(NoticeTarget to) request) async {
    if (busy || _held) return;
    final to = NoticeTarget(context);
    var sent = true;
    setState(() => busy = true);
    try {
      await c.whenIdle();
      if (c.location?.identity != widget.identity) {
        throw StateError('Vaultが切り替わったため、送っていません。一覧へ戻って、選び直してください。');
      }
      sent = await request(to);
    } catch (e) {
      to.failure(e);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          _held = sent;
        });
        if (sent) {
          _hold = Timer(PressHold.time, () => setState(() => _held = false));
        }
      }
    }
  }

  /// 同じ画面で、別の候補を開く。
  void openOther(String id) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => ReviewDetail(
        controller: c,
        id: id,
        identity: widget.identity,
        places: places,
      ),
    ),
  );

  /// 1つの節。見出しと、その中身。
  Widget section(String title, List<Widget> children, {int? count}) =>
      FocusBlock(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HubSection(title, size: HubLook.of(context).row, count: count),
            ...children,
          ],
        ),
      );

  /// 小さく添える説明。
  Widget say(String text, {Key? key}) =>
      PhraseText(text, key: key, style: HubLook.of(context).noteStyle);

  /// 反映を待っている依頼[id]の1行。[name]は、何を送ったか。
  Widget waiting(String name, String id, {Key? key}) => WaitingLine(
    c.repository!.requestReceived(id)
        ? '$nameは、Mac miniが受け取りました。次の反映で変わります。'
        : '$nameは、まだ反映されていません。',
    key: key,
    controller: c,
    requestId: id,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final item = c.location?.identity == widget.identity
          ? c.review?.byId(widget.id)
          : null;
      return Scaffold(
        appBar: AppBar(
          title: const Text('候補の詳細'),
          actions: [
            GuideButton(controller: c, page: 'candidates'),
            const SizedBox(width: 8),
          ],
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: SingleChildScrollView(
              padding: pagePadding(context).copyWith(bottom: 64),
              child: IgnorePointer(
                ignoring: _held,
                child: item == null
                    ? say(
                        'この候補は見つかりません。一覧へ戻って、選び直してください。',
                        key: const Key('review-missing'),
                      )
                    : _detail(item),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _detail(ReviewCandidate item) {
    final look = HubLook.of(context),
        // 依頼のファイルは受け取られた後も残るので、まだ決まっていない候補でだけ見る。
        requested = item.rejectable
            ? review.requestIdFor(item.id)
            : null,
        folded = review.policyMembers(item),
        // 同じ対象を指すプロジェクト案のまとめ。答えを送った後は、その依頼に含めた案がそのまま対象になる。
        members = review.groupMembers(
          item,
        );
    final included = [
          for (final m in members)
            if (requested != null || !excluded.contains(m.id)) m,
        ],
        inset = EdgeInsets.symmetric(horizontal: HubRow.overhang(look));
    final parts = [
      Text(
        [
          if (item.kindShown) item.label,
          if (requested != null)
            '答えは反映待ち'
          else ...[
            reviewState(item),
            if (item.status == 'pending')
              item.inputIds.isEmpty ? '自分で作った候補' : 'AIがメモから拾った候補',
          ],
        ].join('・'),
        key: const Key('review-state'),
        style: look.noteStyle,
      ),
      ReviewContent(
        controller: c,
        item: item,
        notices: _notices(item, included, requested != null),
      ),
      if (folded.isNotEmpty) policyFolds(item, folded),
      if (members.isNotEmpty) together(item, members, requested != null),
      ?decision(item, included, requested),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, part) in parts.indexed)
          Padding(
            padding: inset.copyWith(
              top: switch (i) {
                0 => 0,
                1 => 6,
                _ => 26,
              },
            ),
            child: part,
          ),
        const SizedBox(height: 22),
        // 畳む行は、左右の余白を自分で持つ。
        _details(item),
      ],
    );
  }

  /// 内容の文のすぐ下に出す知らせ。
  List<Widget> _notices(
    ReviewCandidate item,
    List<ReviewCandidate> included,
    bool requested,
  ) {
    String title(String id) => review.byId(id)?.title ?? id;
    final similar = similarProjectTitles(review, [item, ...included]);
    return [
      if (item.rejectable &&
          !requested &&
          review.failedRequestIdFor(item.id) != null)
        const NoticeBox(
          '前の答えは、Mac miniが受け付けませんでした。確かめた後に、候補・使う場所・まとめた案の様子が変わったのかもしれません（「確認」に理由が出ることがあります）。内容を確かめて、もう一度決められます。',
          key: Key('review-failed'),
          error: true,
        ),
      for (final notice in reviewNotices(item.warnings)) NoticeBox(notice),
      if (similar.isNotEmpty)
        NoticeBox(
          '似たプロジェクトが既にあります: ${similar.map((t) => '「$t」').join()}。プロジェクトにすると、別のものとして作ります。同じものなら作らず、別の取り組みならプロジェクトにしてください。',
          key: const Key('review-similar-projects'),
        ),
      if (review.groupLead(item) case final lead? when !requested)
        NoticeBox(
          '「${lead.title}」と同じ対象の案として、まとめて並べています。ここで決めたことは、この案だけに記録します。',
          key: const Key('review-grouped'),
        ),
      if (review.policyLead(item) case final lead? when !requested)
        NoticeBox(
          '「${clip(lead.title, 60)}」とほぼ同じ内容の候補として、まとめて並べています。ここで決めたことは、この候補だけに記録します。',
          key: const Key('review-policy-folded'),
        ),
      if (item.coveredBy case final lead?)
        NoticeBox(
          '「${title(lead)}」と同じ対象の案として、まとめて決めました。',
          key: const Key('review-covered'),
        ),
      // 決めた案だけに示す（この端末で読めないだけの、まだ決めていない案には示さない）。
      if (const ['approved', 'rejected'].contains(item.data['status']) &&
          item.duplicates.isNotEmpty)
        NoticeBox(
          '一緒に決めた案: ${item.duplicates.map((id) => '「${title(id)}」').join()}',
          key: const Key('review-covers'),
        ),
    ];
  }

  /// IDや日時。ふだんは畳む。
  Widget _details(ReviewCandidate item) {
    final look = HubLook.of(context), target = item.adoptedTarget;
    return HubFold(
      'くわしい情報',
      tapKey: const Key('review-info'),
      open: _info,
      onChanged: (open) => setState(() => _info = open),
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            HubRow.overhang(look),
            4,
            HubRow.overhang(look),
            0,
          ),
          child: SelectableText(
            [
              '候補のID: ${item.id}',
              if (DateTime.tryParse(item.generatedAt ?? '') case final at?)
                '候補ができた日時: ${timeLabel(at)}',
              if (item.decisionId case final id?) '答えの記録のID: $id',
              if (target?.projectId case final id?) '使う場所のID: $id',
              for (final id in item.inputIds) 'もとのメモのID: $id',
              if (item.supersedes case final id?) '置き換える前のID: $id',
            ].join('\n'),
            key: const Key('review-ids'),
            style: look.noteStyle.copyWith(height: 1.8),
          ),
        ),
      ],
    );
  }
}
