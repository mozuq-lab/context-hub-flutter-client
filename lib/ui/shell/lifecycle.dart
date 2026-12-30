part of '../app.dart';

/// 起動時の操作（アイコン長押し・ウィジェット）と、同期で届いた変更の自動の読込。
extension _HubShellLifecycle on _HubShellState {
  void _startAutoReloadTimer({bool hidden = false}) {
    _autoReloadTimer?.cancel();
    final every = c.autoReloadInterval;
    if (every == null) return;
    _autoReloadTimer = Timer.periodic(
      hidden && every < _HubShellState._hiddenReloadEvery ? _HubShellState._hiddenReloadEvery : every,
      (_) => _autoReload(),
    );
  }

  /// 同期で届いた変更を、表示を止めずに読み込む。入力・確認の途中や読込中は、次の機会に回す。
  Future<void> _autoReload() async {
    // 自動の読み込みを切っていても、送っていないものは、つながったら送る。
    if (mounted && !c.autoReload) await c.remote?.sendWaiting();
    if (!mounted || !c.autoReload || !idle) return;
    await c.refreshQuietly();
  }

  /// 読込が終わるまで待つ。
  Future<void> _idle() {
    if (!c.loading) return Future.value();
    final done = Completer<void>();
    void check() {
      if (!c.loading && !done.isCompleted) {
        c.removeListener(check);
        done.complete();
      }
    }

    c.addListener(check);
    return done.future;
  }

  /// アイコン長押しのショートカットやウィジェットで選んだ操作を開く。
  /// 開くだけで、保存や依頼は通常の画面と同じ確認を通る。
  Future<void> _launch() async {
    String? action;
    try {
      action = await c.access.takeLaunchAction();
      if (action != null) await _idle();
    } catch (_) {
      // 起動時の操作を読めなくても、通常の画面は使える。
      return;
    }
    if (action == null || !mounted) return;
    final navigator = Navigator.of(context);
    // 入力・保存・確認の途中には割り込まず、開けなかったことを知らせる。
    // 本文の領域に開いた選択肢の一覧なども、確認の途中として扱う。
    bool busy() =>
        c.composing ||
        c.saving ||
        _HubShellState.topRoute(navigator) is PopupRoute ||
        contentPopupOpen;
    if (busy()) {
      notice(context, '開いている入力や確認を閉じてから、もう一度お試しください。');
      return;
    }
    if (c.repository == null) {
      notice(
        context,
        c.location == null
            ? c.remote == null
                  ? '先にVaultフォルダーを選んでください。'
                  : '先にMac miniにつないでください。'
            : 'Vaultを読み込めていません。読み直してから、もう一度お試しください。',
      );
      return;
    }
    if ((action == 'attention' || action == 'due') &&
        DateTime.now().difference(c.repository!.snapshot.loadedAt) >
            const Duration(seconds: 10)) {
      // アプリを開いたままだった場合は、通知のもとになった同期済みの内容を読み込んでから開く。
      await c.reload();
      if (!mounted) return;
      // 読み込みの間に開いた入力や確認は閉じない。
      if (busy()) {
        notice(context, '開いている入力や確認を閉じてから、もう一度お試しください。');
        return;
      }
    }
    if (action == 'next' || action == 'attention' || action == 'due') {
      // 記録の詳細などを開いていたら閉じて、「次の一手」（確認することの通知からは「確認」、期日の通知からは「今日」の
      // 「期日が近いもの」）へ移る。
      navigator.popUntil((route) => route.isFirst);
      if (action == 'due') {
        openAt('home', const HubPlace(fold: HubToday.nearPart));
      } else {
        show(action == 'attention' ? 'review' : 'next');
      }
      return;
    }
    if (c.captureWarning != null) {
      notice(context, '保存を確かめるための記録を読めません。「反映待ち」を確かめてください。');
      return;
    }
    // 記録の詳細などを開いていても、その上に開く。
    if (action == 'capture') {
      await write();
    } else if (action == 'guided') {
      await showGuided(context, c);
    } else if (action == 'action') {
      if (canAddAction(c)) {
        await addAction();
      } else {
        notice(context, _HubShellState._noActionAdd);
      }
    }
  }
}
