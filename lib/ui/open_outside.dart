import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart' show HubFile, isWebUrl;
import 'notice.dart';

/// Webのページ[url]を、端末の既定のブラウザで開く。開けるのは、http・httpsのURLだけ。
Future<void> openWebPage(
  BuildContext context,
  HubController c,
  String url,
) async {
  if (!isWebUrl(url)) {
    notice(context, 'このURLは開けません。');
    return;
  }
  final to = NoticeTarget(context);
  try {
    await c.access.openExternal(url);
  } catch (_) {
    to.say('リンクを開けませんでした。');
  }
}

/// メモに添えたファイル（Vaultの05_files）を、端末の既定のアプリで開く。開けなければ理由を示す。
Future<void> openHubFile(BuildContext context, HubController c, HubFile file) =>
    guarded(context, () => c.openVaultFile(file));
