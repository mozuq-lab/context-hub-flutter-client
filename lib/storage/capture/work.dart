part of '../capture_service.dart';

/// 本文を含まない操作journalと、未反映の本人の入力を分けて残す。
extension CaptureWork on CaptureService {
  Future<WorkRow> _workDrafts() async =>
      jsonDecode(await access.readState('work-drafts.json') ?? '{}') as WorkRow;

  Future<CaptureResult> saveWork(
    String operationId,
    WorkRow command, {
    String? localDay,
  }) => _serial(() async {
    final body = jsonEncode(command);
    if (!_uuid.hasMatch(operationId) || body.length > 8000) {
      throw StateError('1件の操作を本体の既定の上限（8,000文字）以内にしてください。');
    }
    return _saveRequest(
      operationId,
      digest('work-change/$body/$localDay'),
      const {'operation': 'work-change', 'version': 1, 'confirmed': true},
      body,
      workAction: command['action'],
      localDay: localDay,
      stage: (id) async {
        final drafts = await _workDrafts();
        drafts[id] = command;
        final raw = jsonEncode(drafts);
        if (utf8.encode(raw).length > 65536) {
          throw StateError('保存中の入力が端末の容量を超えました。先に反映待ちの操作を確認してください。');
        }
        await access.writeState('work-drafts.json', raw);
        return {};
      },
    );
  });

  Future<void> forgetRefusedWork(String id) => _serial(() async {
    final drafts = await _workDrafts();
    drafts.remove(id);
    await access.writeState('work-drafts.json', jsonEncode(drafts));
  });

  Future<List<WorkRequest>> readWork(
    Map<String, String> files,
    WorkRow? view,
  ) => _serial(() async {
    final root = digest(location.identity),
        requests = <WorkRequest>[],
        drafts = await _workDrafts();
    final before = drafts.length;
    for (final name in await _journalNames()) {
      final j = await _readJournal(name);
      if (j == null || j['rootHash'] != root || j['workAction'] == null) {
        continue;
      }
      final id = j['requestId'] as String;
      if (j['state'] == 'discarded') {
        drafts.remove(id);
        continue;
      }
      final draft = drafts[id];
      if (draft != null &&
          digest('work-change/${jsonEncode(draft)}/${j['localDay']}') !=
              j['fingerprint']) {
        throw StateError('保存中の入力を確認できません。');
      }
      final request = readWorkRequest(
        {
          ...j,
          'work': draft ?? {'action': j['workAction']},
        },
        files,
        view,
      );
      if (draft != null || request.status != WorkStatus.refused) {
        requests.add(request);
      }
      // 受領後に同期先から受付が片付いても、対象の版と理由を失わない。
      if (request.result != null && j['workResult'] == null ||
          request.problem != null && j['workProblem'] == null) {
        if (request.result != null) j['workResult'] = request.result;
        if (request.problem != null) j['workProblem'] = request.problem;
        await access.writeState(name, jsonEncode(j));
      }
      if (request.status == WorkStatus.reflected) drafts.remove(id);
    }
    if (before != drafts.length) {
      await access.writeState('work-drafts.json', jsonEncode(drafts));
    }
    return requests;
  });
}
