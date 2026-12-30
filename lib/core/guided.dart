/// 「AIと考える」の土台。モデルの選択肢と料金、問答の型、モデルへの依頼の組み立て、まとめの検証と保存する本文を、
/// 役目ごとの`part`ファイル（`guided/`）に置く。画面は`lib/ui/guided_view.dart`、呼び出しは`lib/ai/`。
library;

import 'secrets.dart';
import 'dart:convert';
import 'parser.dart' show clip, projectIdPattern;

part 'guided/models.dart';
part 'guided/usage.dart';
part 'guided/session.dart';
part 'guided/prompts.dart';
part 'guided/output.dart';
