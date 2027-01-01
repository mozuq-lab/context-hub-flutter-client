import 'guided.dart' show guidedContextChars;
import 'option_ideas.dart';
import 'people.dart' show foldName;
import 'repository.dart';
import 'secrets.dart' show privacyPatternsPath;
import 'work_screen.dart';
import 'work_sync.dart';

/// 本人の画面全体は渡さない。確認中の問いか、原文と突き合わせた提案の引用だけに絞る。
IdeaInput workAdviceInput(HubRepository repo, WorkView previous, WorkRow row) {
  final fresh = readWorkView(repo.snapshot.files, previous: previous);
  final candidate = row['item_id'] == null;
  final key = candidate ? 'candidate_id' : 'item_id';
  final view = fresh.screen?['view'] as WorkRow?;
  final rows = view?[candidate ? 'candidates' : 'items'] as List?;
  final current = rows
      ?.whereType<WorkRow>()
      .where((r) => r[key] == row[key])
      .firstOrNull;
  final field = candidate ? 'quote' : 'text';
  if (previous.updating ||
      fresh.updating ||
      fresh.generation != previous.generation ||
      view == null ||
      current == null ||
      current['kind'] != 'question' ||
      current['revision'] != row['revision'] ||
      current[field] != row[field] ||
      !candidate && !const ['open', 'held'].contains(current['state']) ||
      repo.snapshot.limitReached) {
    throw const FormatException('問いの状態が変わりました。表示を更新して開き直してください。');
  }
  final policy = repo.secretPolicy;
  if (!repo.snapshot.files.containsKey(privacyPatternsPath) ||
      !policy.usable ||
      repo.problemPaths.any((path) => path.startsWith('40_people/'))) {
    throw const FormatException('秘密情報や人の名前を確認できません。同期を確認してください。');
  }
  if (candidate && !_currentQuote(repo, current)) {
    throw const FormatException('元のメモを送れません。同期と編集、資料や読み取りの設定を確認してください。');
  }
  var question = policy.redactLines(policy.redact(current[field])).trim();
  for (final name in [current['waiting_for'], current['delegated_to']]) {
    if (name is String && name.isNotEmpty) {
      question = question.replaceAll(name, '（非公開）');
    }
  }
  // 他の項目の相手や人の別名が混じった場合、表記の揺れで伏せる範囲を誤らないよう止める。
  final names = <String>{
    for (final item in view['items'])
      for (final key in ['waiting_for', 'delegated_to'])
        if (item[key] case final String name) name,
    for (final p in repo.peopleForOverlap) ...[p.name, ...p.aliases],
  };
  final folded = foldName(question);
  if (names
      .map(foldName)
      .any((name) => name.isNotEmpty && folded.contains(name))) {
    throw const FormatException('相手の名前を含む可能性があるため送れません。手入力で続けてください。');
  }
  if (question.isEmpty || question.length > guidedContextChars) {
    throw const FormatException('問いを1〜4000字で送れないため、案を出せません。');
  }
  return (question: question, memo: '');
}

// 本文・資料の印・読み取り除外は、画面の次の世代より先に端末に届くことがある。
bool _currentQuote(HubRepository repo, WorkRow candidate) {
  final ref = candidate['source_ref'] as WorkRow;
  final root = repo.inputRecord(ref['input_id']);
  if (root == null || root.kind != 'memo') return false;
  final latest = repo.correctionChainOf(root.id)?.last;
  if (latest == null || latest.sourceId != ref['revision']) return false;
  for (final record in {root, latest}) {
    final id = record.sourceId;
    if (record.origin != 'user-note' ||
        record.pending ||
        record.warnings.isNotEmpty ||
        record.metadata['reference_only'] == true ||
        repo.referenceEntryOf(id) != null ||
        repo.referenceRequestIdFor(id) != null ||
        repo.correctionRequestIdForInput(id) != null ||
        repo.organizeSkipped(id) ||
        repo.organizeSkipRequestIdFor(id) != null) {
      return false;
    }
  }
  // 抜粋の前後とつながって秘密情報になる場合も、そのまま送らない。
  final text = latest.body.replaceAll(RegExp(r'\r\n?'), '\n');
  final points = text.runes.toList();
  final int start = ref['start'], end = ref['end'];
  if (end > points.length) return false;
  final quote = String.fromCharCodes(points.sublist(start, end));
  final offset = String.fromCharCodes(points.take(start)).length;
  return quote == candidate['quote'] &&
      !repo.secretPolicy
          .find(text)
          .any((hit) => hit.start < offset + quote.length && offset < hit.end);
}
