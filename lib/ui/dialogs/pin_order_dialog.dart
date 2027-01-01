import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/ends_row.dart';
import '../look/look.dart';
import '../notice.dart';
import '../parts.dart';

/// ピン留めするプロジェクトを選び、並びを変える。並びはこの端末にだけ保存し、Vaultには書かない。
class PinOrderDialog extends StatelessWidget {
  const PinOrderDialog({super.key, required this.controller});
  final HubController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final repo = controller.repository,
          projects = repo?.pinnedProjects ?? const <HubProject>[],
          rest = [
            for (final p in repo?.orderedProjects ?? const <HubProject>[])
              if (!p.merged && !repo!.isPinned(p.id)) p,
          ];
      return HubAlertDialog(
        key: const Key('pin-order-dialog'),
        title: const Text('ピン留め'),
        onClose: () => Navigator.pop(context),
        content: SizedBox(
          width: 440,
          child: DialogScroll(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ピン留めしたプロジェクトは、${MediaQuery.sizeOf(context).width >= hubRoomyWindow ? '左の並び・' : ''}「プロジェクト」・「次の一手」の先頭にこの順で並びます。'
                  '${controller.preferenceSyncEnabled ? '好みをそろえている、ほかの端末でも同じ順になります。' : '並びはこの端末にだけ保存し、Vaultやほかの端末には伝わりません。'}',
                  style: noteStyle(context),
                ),
                const SizedBox(height: 8),
                if (projects.isEmpty) const Text('ピン留めしたプロジェクトは、まだありません。'),
                // 幅の狭い端末でも題名を読めるよう、題名を1行使い、操作のボタンはその下に置く。
                for (final (index, project) in projects.indexed)
                  Padding(
                    key: Key('pin-row-${project.id}'),
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          project.title,
                          key: Key('pin-title-${project.id}'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (project.lifecycle != 'active')
                          Text(
                            '${project.lifecycleLabel}（「次の一手」には出ません）',
                            style: noteStyle(context),
                          ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            IconButton(
                              key: Key('pin-up-${project.id}'),
                              tooltip: '前へ',
                              onPressed: index == 0
                                  ? null
                                  : () => guarded(
                                      context,
                                      () => controller.movePin(project.id, -1),
                                    ),
                              icon: const Icon(Icons.arrow_upward, size: 18),
                            ),
                            IconButton(
                              key: Key('pin-down-${project.id}'),
                              tooltip: '後ろへ',
                              onPressed: index == projects.length - 1
                                  ? null
                                  : () => guarded(
                                      context,
                                      () => controller.movePin(project.id, 1),
                                    ),
                              icon: const Icon(Icons.arrow_downward, size: 18),
                            ),
                            IconButton(
                              key: Key('pin-remove-${project.id}'),
                              tooltip: 'ピン留めを外す',
                              onPressed: () => guarded(
                                context,
                                () => controller.setPinned(project.id, false),
                              ),
                              icon: const Icon(Icons.close, size: 18),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                if (rest.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Semantics(
                    header: true,
                    child: Text(
                      'ほかのプロジェクト',
                      style: HubLook.of(context).rowStyle
                          .copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  for (final project in rest)
                    EndsRow(
                      key: Key('pin-rest-${project.id}'),
                      labels: const ['ピン留めする'],
                      ends: [
                        HubLink(
                          'ピン留めする',
                          key: Key('pin-add-${project.id}'),
                          size: HubLook.of(context).small,
                          semanticLabel: 'ピン留めする: ${project.title}',
                          onPressed: () => guarded(
                            context,
                            () => controller.setPinned(project.id, true),
                          ),
                        ),
                      ],
                      child: Text(
                        project.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const Key('pin-order-close'),
            onPressed: () => Navigator.pop(context),
            child: const Text('閉じる'),
          ),
        ],
      );
    },
  );
}
