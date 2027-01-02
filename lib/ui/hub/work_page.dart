import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/repository.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../page_titles.dart';
import '../work_board.dart';
import '../work_trial.dart';
import 'columns.dart';
import 'hub_view.dart';
import 'project_current.dart';
import 'screen_head.dart';

/// 利用を確認した後の「今日」と「次の一手」。切り替え前の行や操作は組み立てない。
extension HubWorkPage on HubViewState {
  Widget workScreen(List<Widget> notices) {
    final page = widget.page, screen = c.work.view.screen!;
    final look = HubLook.of(context);
    return columns(
      at: 'work-$page',
      rows: const [],
      notices: notices,
      middle: (frame) => [
        if (frame.wide)
          mainHead(hubPageTitles[page]!, count: screen['day'])
        else
          dayHead(),
        const SizedBox(height: 16),
        for (final notice in workNotices(c)) nextInset(notice),
        nextInset(WorkBoard(c, key: ValueKey(page), page: page)),
        if (page == 'next' && repo.somedayEntries.any((e) => e.kind != 'item'))
          nextInset(
            ListTile(
              key: const Key('next-someday'),
              title: const Text('いつかやる'),
              subtitle: const Text('休んでいるプロジェクトとアイデア'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => widget.onNavigate('someday'),
            ),
          ),
        if (!frame.wide) ...[
          const Divider(height: 40),
          nextInset(_workLinks()),
        ],
      ],
      side: ({required roomy}) => FocusColumn(
        key: nextSide,
        toLeft: () => nextMiddle.currentState?.enter(),
        child: SingleChildScrollView(
          key: PageStorageKey((
            'work-links',
            c.location?.identity,
            page,
            nextVisit,
          )),
          primary: false,
          padding: EdgeInsets.symmetric(
            horizontal: roomy ? 24 : 20,
            vertical: roomy ? 46 : 40,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('すべてのプロジェクトと未所属', style: look.noteStyle),
              const SizedBox(height: 8),
              workCounts(context, screen),
              const Divider(height: 36),
              _workLinks(),
            ],
          ),
        ),
      ),
    );
  }

  /// 記録や決定の詳細はプロジェクト画面に集める。未反映の現在地もそこへ戻って確かめられる。
  Widget _workLinks() {
    final projects = repo.orderedProjects.where((p) => !p.merged);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('プロジェクトの現在地と決定', style: HubLook.of(context).sectionStyle()),
        const SizedBox(height: 8),
        for (final project in projects)
          ListTile(
            key: Key('work-project-${project.id}'),
            contentPadding: EdgeInsets.zero,
            title: Text(project.title),
            subtitle: repo.pendingCurrentOf(project.id) != null
                ? Text(
                    '反映待ち　${projectCurrentDisplay(c, project).lines.join(' / ')}',
                  )
                : null,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => widget.onNavigate('project:${project.id}'),
          ),
        TextButton(
          onPressed: () => widget.onNavigate('projects'),
          child: const Text('プロジェクト一覧を開く'),
        ),
        TextButton(
          onPressed: () => widget.onNavigate('intake'),
          child: const Text('送ったものの一覧'),
        ),
      ],
    );
  }
}
