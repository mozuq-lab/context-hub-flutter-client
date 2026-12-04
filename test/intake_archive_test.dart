import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';

void main() {
  test('本体が古い依頼を自動でまとめる日数を読み、書かれていなければnull', () {
    Map<String, Object?> features([Object? archive]) => {
      'schema_version': 1,
      'operations': ['capture'],
      'capture_fields': [],
      'intake_archive': ?archive,
    };
    expect(
      IntakeFeatures.parse(jsonEncode(features({'after_days': 90})))
          .archiveAfterDays,
      90,
    );
    expect(
      IntakeFeatures.parse(jsonEncode(features())).archiveAfterDays,
      isNull,
    );
    // 形の違う値は読まない（対応前の本体と同じに扱う）。
    for (final bad in [
      {'after_days': 0},
      {'after_days': '90'},
      90,
    ]) {
      expect(
        IntakeFeatures.parse(jsonEncode(features(bad))).archiveAfterDays,
        isNull,
      );
    }
  });

  test('受け付けた依頼のまとめは読まない記録に入れる', () {
    expect(snapshotSkippedPaths, contains('90_system/intake-archive'));
  });
}
