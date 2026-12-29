import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/appearance.dart';
import '../notice.dart';
import 'buttons.dart';
import 'look.dart';

/// 見た目の設定（明るさと、自分の文の書体）。設定の画面と、左下の印から開く面の両方に出す。
class AppearanceControls extends StatelessWidget {
  const AppearanceControls({
    super.key,
    required this.controller,
    this.name = 'look',
  });
  final HubController controller;

  /// 鍵の頭に付ける名前（同じ画面に2つ出ることがあるため）。
  final String name;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.appearance,
    builder: (context, value, _) {
      final look = HubLook.of(context);
      void set(HubAppearance next) =>
          unawaited(guarded(context, () => controller.setAppearance(next)));
      Widget line(String label, Widget control, {String? note}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 116),
                  child: Text(label, style: look.bodyStyle),
                ),
                control,
              ],
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(note, style: look.noteStyle),
              ),
          ],
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line(
            '明るさ',
            HubSegments(
              label: '明るさ',
              name: '$name-brightness',
              values: [for (final v in HubBrightness.values) (v, v.label)],
              selected: value.brightness,
              onChanged: (v) => set(value.copyWith(brightness: v)),
            ),
          ),
          line(
            '自分の文の書体',
            HubSegments(
              label: '自分の文の書体',
              name: '$name-font',
              values: [for (final v in OwnFont.values) (v, v.label)],
              selected: value.font,
              onChanged: (v) => set(value.copyWith(font: v)),
            ),
          ),
        ],
      );
    },
  );
}
