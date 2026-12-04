import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/repository.dart';
import 'fixtures.dart';

void main() {
  // 受付の読み取りは、依頼の種類ごとの定義の登録表で操作名を振り分ける。本体が受け付ける依頼
  // （固定参照の本体が書いた対応表の`operations`）を、同じ並びですべて読めることを確かめる。
  test('受付の登録表は、本体の対応表の操作名を同じ並びですべて持つ', () {
    final features =
        jsonDecode(fixtureFiles()['90_system/intake-features.json']!) as Map;
    expect(intakeOperationNames, features['operations']);
    expect(intakeOperationNames.toSet(), hasLength(intakeOperationNames.length));
  });
}
