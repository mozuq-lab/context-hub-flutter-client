import 'dart:async';

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/happened.dart';
import '../core/models.dart';
import '../core/parser.dart' show clip;
import '../core/repository.dart';
import '../core/tags.dart';
import 'dialogs/capture_dialog.dart';
import 'dialogs/correction_dialog.dart';
import 'dialogs/excerpt_dialog.dart';
import 'dialogs/guide_dialog.dart';
import 'dialogs/memo_split_dialog.dart';
import 'dialogs/revisit_dialog.dart';
import 'hub_image.dart';
import 'labels.dart';
import 'markdown_view.dart';
import 'notice.dart';
import 'parts.dart';
import 'reference_shelf.dart';
import 'save_checks.dart';
import 'undo.dart' show unsavedNotice;

part 'record/basket_toggle.dart';
part 'record/scaffold.dart';
part 'record/memo_split.dart';
part 'record/tags_corrections.dart';
part 'record/attachments_references.dart';
part 'record/retry_continuation.dart';
part 'record/idea_panels.dart';
part 'record/revisit.dart';
part 'record/excerpts.dart';
part 'record/backlinks.dart';

/// 記録の画面。ここには画面の入口（記録を開く`open`と`build`）だけを置き、
/// 骨組みと欄は`lib/ui/record/`の`part`ファイルの拡張に置く。
class RecordView extends StatelessWidget {
  const RecordView({
    super.key,
    required this.controller,
    required this.record,
    this.onItem,
  });
  final HubController controller;
  final HubRecord record;

  /// 項目についてのメモから、その項目の詳細を開く（アプリの画面から開いたときだけ渡す。nullなら項目の文だけを示す）。
  final void Function(String scope, NowItemRef item)? onItem;
  void open(BuildContext context, String id) {
    final r = controller.repository?.records[id];
    if (r != null) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              RecordView(controller: controller, record: r, onItem: onItem),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => _RecentVisit(
    // 記録を開いたことを、この端末の「最近開いたもの」に残す（開いたときに1回）。
    key: ValueKey(record.id),
    onVisit: () => controller.rememberRecent('record', record.id, record.title),
    child: _scaffold(context),
  );
}

/// 画面を開いたときに1回だけ[onVisit]を呼ぶ（描き直しのたびには呼ばない）。
class _RecentVisit extends StatefulWidget {
  const _RecentVisit({super.key, required this.onVisit, required this.child});
  final VoidCallback onVisit;
  final Widget child;
  @override
  State<_RecentVisit> createState() => _RecentVisitState();
}

class _RecentVisitState extends State<_RecentVisit> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onVisit();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
