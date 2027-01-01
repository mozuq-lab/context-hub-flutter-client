import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../look/look.dart';
import '../undo.dart';
import '../write_end.dart';
import '../write_frame.dart';
import '../write_parts.dart';
import 'action_form.dart';

/// 次の一手（か、「まだ決めていないこと」）を足すだけの面。AIが読み取った行をやることにするときは、その行を上に出す。
class ActionDialog extends StatefulWidget {
  const ActionDialog({
    super.key,
    required this.controller,
    required this.choices,
    required this.start,
    this.restored = false,
    this.kept,
  });
  final HubController controller;
  final ActionChoices choices;

  /// はじめから入れておく内容（選べない値は入れない）。
  final ActionDraft start;

  /// [start]に、前に書いて、まだ足していない内容が入っているか。
  final bool restored;

  /// [start]の行を戻した、端末の控え（閉じるまで残しておく）。
  final String? kept;
  @override
  State<ActionDialog> createState() => _ActionDialogState();
}

class _ActionDialogState extends State<ActionDialog> {
  HubController get c => widget.controller;
  ActionSource? get _from => widget.choices.from;

  late final _text = TextEditingController(text: _first);
  late final _place = ValueNotifier<String?>(widget.start.projectId);
  late final form = ActionForm(
    widget.choices,
    text: _text,
    focus: _focus,
    place: _place,
    extras: (
      due: widget.start.due,
      repeat: widget.start.repeat,
      firmness: widget.start.firmness,
      effort: widget.start.effort,
      contexts: widget.start.contexts ?? const [],
      question: widget.start.question,
    ),
  )..kept = widget.kept;
  final _focus = FocusNode();
  String? _vault;

  /// はじめから入れておいた文。
  String get _first => widget.start.texts.join('\n');

  /// 閉じると消えて困ることを、書いてあるか（はじめから入れておいた文だけなら、元のところに残っている）。
  bool get _wrote =>
      _text.text.trim().isNotEmpty &&
      (widget.restored || _text.text.trim() != _first.trim());

  @override
  void initState() {
    super.initState();
    _vault = c.location?.identity;
    form.addListener(_changed);
    _focus.requestFocus();
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    form.dispose();
    _place.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 書いた内容を、次に開いたときに戻せるように、端末に残す（AIの行は、アプリを閉じるまで）。
  Future<void> _keep(ActionDraft draft, [String? key]) async {
    if (_from case final from?) {
      c.keepWritten(_vault, takingName(from), (
        written: draft.texts.join('\n'),
        undone: false,
        operation: null,
      ));
    } else {
      await c.keepLines(key ?? c.newLines(_vault), draft, writing: false);
    }
  }

  /// 取り消した行を残す。AIの行を、直さずにやることにしていたときは、元の行がそのまま戻るので残さない。
  TakeBack? get _back => _from != null && !_wrote
      ? null
      : (gone) async {
          await _keep(gone);
          return wordsKept;
        };

  Future<void> _submit() async {
    final end = await form.send(context, c, back: _back);
    if (end != null && mounted) leaveWriting(context, end);
  }

  /// 「やめる」。書いたことは残さない（足せなかった後だけは残す。いまは足せずに、閉じるしかないことがある）。
  Future<void> _stop() async {
    if (form.failed && _wrote) return _leave();
    if (_closing) return;
    _closing = true;
    if (form.kept case final kept?) await c.drafts.remove(kept);
    if (mounted) leaveWriting(context, form.stopped(c, _back));
  }

  /// 端末の「戻る」。書いてあれば、残して閉じる。
  Future<void> _leave() async {
    if (form.busy || _closing) return;
    if (!_wrote) return _stop();
    _closing = true;
    final key = _from == null ? form.kept ?? c.newLines(_vault) : null;
    await _keep(form.draftOf(form.lines), key);
    if (!mounted) return;
    leaveWriting(
      context,
      form.stopped(c, _back, kept: true) ??
          (key == null ? writingKept : draftKept(c.drafts, key)),
    );
  }

  /// 閉じるところか（端末に残している間に、もう一度押しても、2度は閉じない）。
  bool _closing = false;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: WriteFrame(
        key: const Key('action-dialog'),
        name: form.title,
        title: form.title,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_from case final from?)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: WriteQuote(
                  key: const Key('action-from'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('元の行（AIの読み取り）', style: look.noteStyle),
                      Text(
                        from.text,
                        style: look.bodyStyle.copyWith(color: look.sub),
                      ),
                    ],
                  ),
                ),
              ),
            if (widget.restored)
              const WriteNote(
                '前に書いて、まだ足していない内容です。「やめる」を押すと、消えます。',
                key: Key('action-restored'),
              ),
            const SizedBox(height: 4),
            WriteField(
              name: const Key('action-text'),
              label: 'やることの文',
              controller: _text,
              focusNode: _focus,
              hint: form.hint,
              own: false,
              readOnly: form.busy,
              onDone: widget.choices.many ? null : _submit,
            ),
            form.below(context),
          ],
        ),
        tools: form.tools(context),
        onClose: form.busy ? null : _stop,
        closeLabel: 'やめる',
        busy: form.busy,
        primary: form.primary(_submit),
        onBlank: form.more ? null : form.toText,
        onSubmit: _submit,
        // Escは、書いてある間は閉じない（変換をやめるつもりのEscで閉じないように）。
        onEscape: () {
          if (!form.busy && !_text.value.composing.isValid && !_wrote) _stop();
        },
      ),
    );
  }
}
