import 'package:flutter/material.dart';

import '../app/controller.dart';
import 'guided_form.dart';
import 'write_end.dart';
import 'write_frame.dart';
import 'write_parts.dart';

/// 「AIと考える」だけの面を開く。書く画面と同じく、開いている間はVaultを切り替えない。[project]は、はじめに選んでおくプロジェクト。
Future<void> showGuided(
  BuildContext context,
  HubController c, {
  String? project,
}) async {
  if (c.composing || c.repository == null) return;
  c.composing = true;
  try {
    await openWriting(context, (_) => GuidedPage(hub: c, project: project));
  } finally {
    c.composing = false;
  }
}

/// 「AIと考える」だけの面。始める前に書いた文は、保存も開始もせずに閉じると端末のメモリに残し、次に開いたときに戻す。
class GuidedPage extends StatefulWidget {
  const GuidedPage({super.key, required this.hub, this.project});
  final HubController hub;
  final String? project;
  @override
  State<GuidedPage> createState() => _GuidedPageState();
}

class _GuidedPageState extends State<GuidedPage> {
  static const _name = 'think';
  final _text = TextEditingController(), _focus = FocusNode();
  final _place = ValueNotifier<String?>(null);
  late final GuidedForm form;
  String? _vault;

  /// 前に書いて、まだ始めていない文を戻したか。
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    final c = widget.hub, given = c.repository?.projects[widget.project];
    _vault = c.location?.identity;
    // 統合済みのプロジェクトから始めたときは、統合先のプロジェクトとして考える。
    _place.value = given == null ? null : given.mergeTarget ?? given.id;
    if (c.takeWritten<String>(_name) case final kept?) {
      _text.text = kept;
      _restored = true;
    }
    form = GuidedForm(
      c,
      text: _text,
      focus: _focus,
      place: _place,
      finish: (end) {
        if (mounted) leaveWriting(context, end);
      },
    )..addListener(_changed);
    _focus.requestFocus();
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    form
      ..removeListener(_changed)
      ..dispose();
    _place.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _close() {
    if (form.saving) return;
    final words = _text.text, wrote = !form.taken && words.trim().isNotEmpty;
    if (wrote) widget.hub.keepWritten(_vault, _name, words);
    leaveWriting(context, form.left() ?? (wrote ? writingKept : null));
  }

  @override
  Widget build(BuildContext context) {
    final started = form.started;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: WriteFrame(
        key: const Key('guided-page'),
        name: form.title,
        title: form.title,
        body: started
            ? form.body(context)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...form.above(context),
                  if (_restored && _text.text.isNotEmpty)
                    const WriteNote(
                      '前に書いて、まだ始めていない文です。',
                      key: Key('guided-restored'),
                    ),
                  const SizedBox(height: 4),
                  WriteField(
                    key: const ValueKey('write-field'),
                    name: const Key('guided-seed'),
                    label: 'AIと考えるきっかけ',
                    controller: _text,
                    focusNode: _focus,
                    hint: form.hint,
                  ),
                  form.below(context),
                ],
              ),
        aside: started ? form.aside(context) : null,
        tools: form.tools(context),
        onClose: form.saving ? null : _close,
        busy: form.saving,
        primary: form.primary(context),
        onBlank: started ? null : () => writeOn(_text, _focus),
        onSubmit: () => form.submit(context),
        onEscape: () {
          if (started) {
            if (form.escape()) _close();
          } else if (!_text.value.composing.isValid &&
              _text.text.trim().isEmpty) {
            _close();
          }
        },
      ),
    );
  }
}
