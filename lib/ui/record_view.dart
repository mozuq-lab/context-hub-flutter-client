import 'dart:async';

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart';
import '../core/parser.dart' show clip;
import '../core/next_list.dart' show nextMarked;
import '../core/record_list.dart' show RecordBook, ideaSummary;
import '../core/related.dart';
import '../core/repository.dart';
import '../core/tags.dart';
import 'ask_before.dart';
import 'dialogs/capture_dialog.dart';
import 'dialogs/correction_dialog.dart';
import 'dialogs/excerpt_dialog.dart';
import 'dialogs/guide_dialog.dart';
import 'dialogs/memo_split_dialog.dart';
import 'dialogs/reference_dialog.dart';
import 'dialogs/revisit_dialog.dart';
import 'hub/next_row.dart' show nextDate, nextWritten;
import 'hub_image.dart';
import 'labels.dart';
import 'look/buttons.dart';
import 'look/choices.dart';
import 'look/facts.dart';
import 'look/focus_block.dart';
import 'look/keep_in_view.dart';
import 'look/look.dart';
import 'look/marks.dart';
import 'look/phrase_text.dart';
import 'look/row.dart' show HubRow, HubRowShape;
import 'markdown_view.dart';
import 'memo_line.dart';
import 'notice.dart';
import 'open_outside.dart';
import 'parts.dart';
import 'undo.dart' show requestNotice, sendRequest;
import 'waiting_line.dart';

part 'record/detail.dart';
part 'record/reading.dart';
part 'record/keeping.dart';
part 'record/ties.dart';
part 'record/idea_panels.dart';
part 'record/memo_split.dart';

/// 記録1件の画面。中身と操作（[RecordDetail]）は、「記録」の右の欄・下から出る面と同じものを、1画面に広げて出す。
class RecordView extends StatelessWidget {
  const RecordView({
    super.key,
    required this.controller,
    required this.record,
    this.onItem,
    this.onProject,
  });
  final HubController controller;
  final HubRecord record;

  /// 項目・プロジェクトを開く（アプリの画面から開いたときだけ渡す。nullなら、名前だけを示す）。
  final void Function(String scope, NowItemRef item)? onItem;
  final ValueChanged<String>? onProject;

  void _open(BuildContext context, String id) {
    final r = controller.repository?.records[id];
    if (r == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RecordView(
          controller: controller,
          record: r,
          onItem: onItem,
          onProject: onProject,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _RecentVisit(
    // 記録を開いたことを、この端末の「最近開いたもの」に残す（開いたときに1回）。
    key: ValueKey(record.id),
    onVisit: () => controller.rememberRecent('record', record.id, record.title),
    child: Scaffold(
      appBar: AppBar(
        title: const Text('記録の詳細'),
        actions: [
          GuideButton(controller: controller, page: 'record'),
          const SizedBox(width: 8),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: SingleChildScrollView(
            padding: pagePadding(context).copyWith(bottom: 64),
            child: RecordDetail(
              controller: controller,
              record: record,
              onOpen: (id) => _open(context, id),
              onItem: onItem,
              onProject: onProject,
            ),
          ),
        ),
      ),
    ),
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
