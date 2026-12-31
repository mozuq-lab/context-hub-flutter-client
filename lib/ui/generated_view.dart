import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart' show HubDigest;
import 'dialogs/guide_dialog.dart';
import 'labels.dart' show compactTime;
import 'look/look.dart';
import 'look/phrase_text.dart';
import 'markdown_view.dart';
import 'notice_box.dart';
import 'parts.dart' show pagePadding;

/// 本体が作った文書（プロジェクトの経緯・資料のページ）を、1画面に広げて読む。
///
/// 開いたまま読み直しても、本文と時刻は、開いたときのものを出す。
class GeneratedView extends StatelessWidget {
  const GeneratedView({
    super.key,
    required this.controller,
    required this.name,
    required this.title,
    required this.page,
    required this.path,
    required this.loadedAt,
    required this.onRecord,
  });
  final HubController controller;

  /// 鍵に付ける名前（`<name>-view`・`<name>-body`）と、上の帯の題。
  final String name, title;
  final HubDigest page;

  /// 文書の置き場（本文の中のリンクをたどるのに使う）。
  final String path;

  /// 文書を、この端末が読み込んだ時刻。
  final DateTime loadedAt;
  final ValueChanged<String> onRecord;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          GuideButton(controller: controller, page: 'project'),
          const SizedBox(width: 8),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: SingleChildScrollView(
            key: Key('$name-view'),
            padding: pagePadding(context).copyWith(bottom: 64),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PhraseText(
                  [
                    if (page.generatedAt case final at?)
                      'Mac miniが${compactTime(at)}に作り、',
                    'この端末が${compactTime(loadedAt)}に読み込んだものです。',
                  ].join(),
                  key: Key('$name-made'),
                  style: look.noteStyle,
                ),
                const SizedBox(height: 14),
                for (final warning in page.warnings)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: NoticeBox(warning),
                  ),
                SafeMarkdown(
                  key: Key('$name-body'),
                  text: page.body,
                  sourcePath: path,
                  controller: controller,
                  onRecord: onRecord,
                  style: look.bodyStyle.copyWith(
                    fontSize: look.row,
                    height: 1.85,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
