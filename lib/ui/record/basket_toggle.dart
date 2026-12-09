part of '../record_view.dart';

/// 記録を文脈かごに入れる・外すボタン。かごの変化に合わせて表示を変える。
class BasketToggle extends StatelessWidget {
  const BasketToggle({
    super.key,
    required this.controller,
    required this.record,
    this.labeled = false,
  });
  final HubController controller;
  final HubRecord record;

  /// 記録の詳細では文字付きのボタンにする。
  final bool labeled;

  Future<void> _toggle(BuildContext context) async {
    try {
      final added = await controller.toggleBasket(record.id);
      if (context.mounted) {
        notice(
          context,
          added
              ? '文脈かごに入れました（${controller.basket.ids.length}件）'
              : '文脈かごから外しました',
        );
      }
    } catch (e) {
      if (context.mounted) notice(context, HubController.message(e));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final inside = controller.inBasket(record.id);
      if (labeled) {
        return TextButton.icon(
          key: const Key('record-basket'),
          onPressed: () => _toggle(context),
          icon: Icon(
            inside ? Icons.check_circle : Icons.add_circle_outline,
            size: 18,
          ),
          label: Text(inside ? 'かごから外す' : '文脈かごに入れる'),
        );
      }
      return IconButton(
        key: Key('basket-toggle-${record.id}'),
        tooltip: inside ? '文脈かごから外す' : '文脈かごに入れる',
        onPressed: () => _toggle(context),
        // 一覧の行では主役の題名より目立たないよう、小さめ・控えめの色にする（入っているときだけ強調色）。
        icon: Icon(
          inside ? Icons.check_circle : Icons.add_circle_outline,
          size: 20,
          color: inside
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );
    },
  );
}
