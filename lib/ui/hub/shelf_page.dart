import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/image_files.dart' show imageAutoBytes;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../dialogs/reference_dialog.dart';
import '../hub_image.dart';
import '../labels.dart' show compactTime;
import '../look/buttons.dart';
import '../look/facts.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/selectable_phrase.dart';
import '../look/tap.dart';
import '../open_outside.dart';
import '../page_titles.dart' show hubLooseShelf;
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart' show nextDate, nextOn;
import 'project_actions.dart';
import 'record_pane.dart';
import 'records_page.dart';
import 'screen_head.dart';

/// 資料の画面。自分で資料にしたメモと、AIが参考資料と読み取ったメモを、プロジェクトごとに並べる（どのプロジェクトにも結び付いていない
/// ものは、まとめて1つの画面にする）。
///
/// 一覧は、本体が書いたもの（`90_system/references.json`）。行を押した先に、もとのメモと、名前を変える・外す・戻す操作を置く。本文や
/// URLは、メモの「編集」で直す。
extension HubShelf on HubViewState {
  /// 外した資料の、はじめに並べる件数。
  static const _few = 20;

  /// 資料[inputId]の、行の名前。右の欄に中身を出すときの名前にも使う。
  String referenceName(String inputId) => '$referencePane$inputId';

  /// プロジェクトの資料を開く。本体が一覧を書いていなければ（古い本体）、本体が作った資料のページ（REFERENCES.md）を、そのまま示す。
  void showShelf(HubProject project) => leaveNext(
    () => repo.referenceIndex == null
        ? _generated(project)
        : widget.onNavigate('shelf:${project.id}'),
  );

  /// どのプロジェクトにも結び付いていない資料を開く。
  void showLooseShelf() => leaveNext(() => widget.onNavigate(hubLooseShelf));

  void _generated(HubProject project) =>
      showGenerated(project, project.shelf, '資料', 'REFERENCES.md', 'shelf');

  /// 資料[inputId]の中身を、右の欄（狭い画面では、下から出る面）に出す。
  void openReference(String inputId) {
    if (repo.inputRecord(inputId) case final record?) {
      c.rememberRecent('record', record.id, record.title);
    }
    openPane(referenceName(inputId), wide: wideWindow);
  }

  // ---- 画面 ----

  /// [project]の資料の画面。nullなら、どのプロジェクトにも結び付いていないもの。
  Widget shelfScreen(HubProject? project, List<Widget> notices) {
    final index = repo.referenceIndex,
        entries = project == null
            ? repo.unassignedReferences
            : repo.referencesFor(project.id),
        removed = project == null
            ? repo.unassignedRemovedReferences
            : repo.removedReferencesFor(project.id),
        // このプロジェクトと、ここへ統合したプロジェクト。
        ids = project == null
            ? null
            : {
                project.id,
                for (final p in repo.mergedSources(project.id)) p.id,
              };
    final groups = [
          for (final (name, title, own) in const [
            ('shelf-own', '自分で資料にしたもの', true),
            ('shelf-found', 'AIが見つけたもの', false),
          ])
            (
              name: name,
              title: title,
              list: [
                for (final e in entries)
                  if (e.addedByPerson == own) e,
              ],
            ),
        ],
        open =
            nextOpened.contains('shelf-removed') ||
            removed.any((e) => referenceName(e.inputId) == nextPicked);
    return columns(
      at: 'shelf:${project?.id}',
      rows: [
        for (final g in groups)
          for (final e in g.list.take(listLimit(g.name)))
            referenceName(e.inputId),
        if (open)
          for (final e in removed.take(listLimit('shelf-removed', _few)))
            referenceName(e.inputId),
      ],
      notices: notices,
      middle: (frame) => [
        pageHead(
          '${project?.title ?? 'プロジェクト未定'}の資料',
          wide: frame.wide,
          place: project == null ? '記録' : 'プロジェクト',
          titleKey: const Key('shelf-title'),
          note: entries.isEmpty ? null : '${entries.length}件',
          noteKey: const Key('shelf-count'),
        ),
        for (final (i, (key, text)) in _about(
          index,
          empty: entries.isEmpty,
        ).indexed)
          nextInset(
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 8 : 4),
              child: PhraseText(
                text,
                key: Key(key),
                style: HubLook.of(context).noteStyle,
              ),
            ),
          ),
        for (final g in groups)
          if (g.list.isNotEmpty)
            screenPart(g.name, [
              nextInset(
                HubSection(g.title, key: Key(g.name), count: g.list.length),
              ),
              const SizedBox(height: 4),
              for (final e in g.list.take(listLimit(g.name)))
                _referenceRow(e, ids, frame),
              ?moreLine(
                g.name,
                g.list.length,
                (i) => referenceName(g.list[i].inputId),
                key: Key('${g.name}-more'),
                title: '${g.title}の',
              ),
            ]),
        if (removed.isNotEmpty) _removed(removed, frame, open: open),
        if (project?.shelf != null)
          screenPart('reference-generated', [
            HubLine(
              'Mac miniが作った資料のページ',
              key: const Key('reference-generated'),
              onPressed: () => _generated(project!),
            ),
          ], gap: 18),
        if (index != null)
          nextInset(
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: PhraseText(
                'この一覧は、Mac miniが${compactTime(index.generatedAt)}に作りました。',
                key: const Key('shelf-made'),
                style: HubLook.of(context).noteStyle,
              ),
            ),
          ),
      ],
      side: ({required roomy}) => sidePane(
        nextPickedRow(),
        today: hubToday(),
        roomy: roomy,
        idleLabel: '資料の説明',
        idle: _help,
      ),
    );
  }

  /// 題の下に添える説明（鍵と文）。
  List<(String, String)> _about(ReferenceIndex? index, {required bool empty}) {
    final editable = repo.intakeFeatures.references;
    if (index == null) {
      return const [
        ('shelf-missing', '資料の一覧を読めませんでした。Mac miniの次の反映の後に、もう一度開いてください。'),
      ];
    }
    return [
      if (!empty)
        ('shelf-about', '自分で資料にしたメモと、AIが参考資料と読み取ったメモです。行を押すと、もとのメモを読めます。')
      else if (editable)
        (
          'shelf-empty',
          'まだ資料はありません。書くときに「ほか」の「資料として保存」を選ぶか、メモを開いて「ほか」の「資料に加える」を選ぶと、ここに並びます。',
        )
      else
        ('shelf-empty', 'まだ資料はありません。AIが参考資料と読み取ったメモが、ここに並びます。'),
      if (!editable)
        ('shelf-unsupported', '名前を変えたり外したりするには、Mac miniの本体の更新が要ります。'),
    ];
  }

  /// 何も選んでいないときの右の欄。行を押すと何ができるか。
  Widget _help() {
    final look = HubLook.of(context);
    HubFact line(String label, String value) => (
      key: null,
      label: label,
      value: value,
      note: null,
      late: false,
      onTap: null,
    );
    return nextStack([
      paneSay('行を押すと、もとのメモが、ここに出ます。', key: const Key('shelf-help')),
      if (repo.intakeFeatures.references) ...[
        nextInset(
          HubFacts([
            line('名前を変える', '一覧に出す名前を、自分で付けます。空にすると、AIの要約になります。'),
            line('資料から外す', '一覧から外します。メモは残り、元に戻せます。'),
          ]),
        ),
        nextInset(PhraseText('本文やリンクは、メモの「編集」で直します。', style: look.noteStyle)),
      ],
    ]);
  }

  // ---- 行 ----

  /// 資料の1行。名前と、開く先（ファイルかリンク先）・状態の短い語。[ids]は、この画面のプロジェクト。
  Widget _referenceRow(ReferenceEntry e, Set<String>? ids, ColumnFrame frame) {
    final image = _image(e.file);
    return _row(
      e.inputId,
      e.label,
      frame,
      mark: e.failed ? const AlertMark() : _kind(e.file, e.urls),
      notes: [
        if (e.file case final file? when image == null) clip(file.name, 40),
        if (e.urls.isNotEmpty) ?_site(e.urls),
        if (ids != null && !ids.contains(e.project)) 'AIの推測で関連',
        if (e.pendingCorrection) '編集の読み取り待ち' else if (e.corrected) '編集済み',
        if (e.failed) 'AIが読めていません' else if (e.unorganized) 'AIの読み取り待ち',
      ],
      day: e.occurredAt,
      image: image,
    );
  }

  /// 外した資料。はじめは畳んでおく。
  Widget _removed(
    List<RemovedReference> removed,
    ColumnFrame frame, {
    required bool open,
  }) {
    const name = 'shelf-removed';
    return screenPart(name, [
      HubFold(
        '外した資料',
        tapKey: const Key(name),
        focusNode: nextLine(name),
        note: '${removed.length}件',
        open: open,
        onChanged: (open) => refresh(() {
          open ? nextOpened.add(name) : nextOpened.remove(name);
          if (!open &&
              removed.any((e) => referenceName(e.inputId) == nextPicked)) {
            nextPicked = null;
          }
        }),
        children: [
          for (final e in removed.take(listLimit(name, _few)))
            _row(
              e.inputId,
              e.label,
              frame,
              mark: _kind(e.file, const []),
              notes: [
                if (e.removedAt case final at?)
                  '${nextOn(hubToday(at), hubToday())}外した',
              ],
              day: e.occurredAt,
            ),
          ?moreLine(
            name,
            removed.length,
            (i) => referenceName(removed[i].inputId),
            key: const Key('$name-more'),
            title: '外した資料の',
            first: _few,
          ),
        ],
      ),
    ]);
  }

  Widget _row(
    String inputId,
    String label,
    ColumnFrame frame, {
    required Widget mark,
    required List<String> notes,
    required DateTime? day,
    HubImageSource? image,
  }) {
    final look = HubLook.of(context),
        id = referenceName(inputId),
        asked = repo.referenceRequestIdFor(inputId) != null,
        when = day == null
            ? null
            : nextDate(hubToday(day), hubToday(), weekday: false);
    return HubRow(
      key: Key('reference-$inputId'),
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: Center(child: mark),
      ),
      text: label,
      lines: 3,
      note: notes.isEmpty ? null : notes.join('・'),
      when: when,
      sent: asked,
      shape: frame.shape,
      selected: frame.wide && nextPicked == id,
      focusNode: nextLine(id),
      end: image == null
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: HubImage.thumbnail(controller: c, source: image),
            ),
      semanticLabel: [label, ...notes, ?when, if (asked) '反映待ち'].join('、'),
      onTap: () => openReference(inputId),
    );
  }

  /// 資料の種類の印。ファイル・リンク・メモ。
  Widget _kind(HubFile? file, List<String> urls) => HubIcon(
    file != null
        ? HubIcons.clip
        : urls.isNotEmpty
        ? HubIcons.link
        : HubIcons.record,
    size: 18,
    color: HubLook.of(context).mute,
  );

  /// 行に小さく出す画像。大きな画像は一覧では読まない（行を押した先で見る）。
  HubImageSource? _image(HubFile? file) =>
      file == null || file.bytes > imageAutoBytes
      ? null
      : HubImageSource.file(c, file);

  /// リンク先のサイトの短い言い方（「example.com ほか2件」）。
  String? _site(List<String> urls) {
    final host = Uri.tryParse(urls.first)?.host ?? '';
    return host.isEmpty
        ? null
        : urls.length == 1
        ? host
        : '$host ほか${urls.length - 1}件';
  }

  // ---- 右の欄 ----

  /// 選んだ資料の、名前・リンク・操作と、もとのメモ。もとのメモがこの端末になければ、一覧で分かることだけを出す。
  PaneDetail? referenceDetail(String id, {FocusNode? close}) {
    final inputId = id.substring(referencePane.length),
        entry = repo.referenceEntryOf(inputId),
        removed = entry == null ? repo.removedReferenceOf(inputId) : null,
        record = repo.inputRecord(inputId);
    if (record != null) {
      return memoDetail(
        id,
        record,
        box: _box(inputId, entry, removed, named: true),
        close: close,
      );
    }
    final label = entry?.label ?? removed?.label;
    if (label == null) return null;
    return (
      id: id,
      label: '選んだ資料の中身と操作',
      parts: [
        paneHead(
          text: label,
          note: 'もとのメモが、この端末に見つかりません。同期を待ってください。',
          close: close,
        ),
        nextInset(_box(inputId, entry, removed, named: false)!),
      ],
    );
  }

  /// 資料の名前（[named]のとき）・リンクと、名前を変える・外す・戻す操作。資料でなくなっていればnull。
  Widget? _box(
    String inputId,
    ReferenceEntry? entry,
    RemovedReference? removed, {
    required bool named,
  }) {
    if (entry == null && removed == null) return null;
    final look = HubLook.of(context),
        file = entry?.file ?? removed?.file,
        about = [
          if (entry != null)
            if (!entry.addedByPerson)
              'AIが参考資料と読み取りました。'
            else if (entry.title != null && entry.aiSummary != null)
              'AIの要約: ${entry.aiSummary}',
          if (removed?.removedAt case final at?)
            '${nextOn(hubToday(at), hubToday())}、資料から外しました。メモは残っています。',
        ];
    Widget below(Widget child, {double top = 8}) => Padding(
      padding: EdgeInsets.only(top: top),
      child: child,
    );
    return HubNote(
      key: const Key('reference-box'),
      children: [
        if (named)
          SelectablePhrase(
            entry?.label ?? removed!.label,
            key: const Key('reference-label'),
            style: look.bodyStyle.copyWith(fontWeight: FontWeight.w600),
          ),
        for (final text in about) PhraseText(text, style: look.noteStyle),
        for (final (i, url) in (entry?.urls ?? const <String>[]).indexed)
          _outside(
            url,
            key: Key('reference-url-$i'),
            label: '$urlを、ブラウザーで開く',
            onTap: () => openWebPage(context, c, url),
          ),
        if (entry != null && entry.skippedUrls > 0)
          PhraseText(
            '載せていないリンクが${entry.skippedUrls}件あります（多すぎる・長すぎる・秘密情報らしい文字列を含む）。メモの本文で確かめてください。',
            key: const Key('reference-skipped'),
            style: look.noteStyle,
          ),
        // もとのメモがあれば、ファイルはその本文の下に出る。
        if (file != null && !named)
          _outside(
            file.label,
            key: const Key('reference-file'),
            label: '${file.label}を開く',
            onTap: c.access.attachmentsSupported
                ? () => openHubFile(context, c, file)
                : null,
          ),
        if (repo.referenceRequestIdFor(inputId) case final asked?)
          below(
            waitingLine(
              repo.requestReceived(asked)
                  ? '資料の変更は、Mac miniが受け取りました。次の反映で変わります。'
                  : '資料の変更は、まだ反映されていません。',
              key: const Key('reference-requested'),
              requestId: asked,
            ),
          )
        else if (repo.intakeFeatures.references)
          below(
            top: 10,
            removed != null
                ? OutlinedButton(
                    key: const Key('reference-restore'),
                    onPressed: busy
                        ? null
                        : () => restoreReference(context, c, removed),
                    child: const Text('資料に戻す'),
                  )
                : Wrap(
                    spacing: 18,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton(
                        key: const Key('reference-rename'),
                        onPressed: busy
                            ? null
                            : () => renameReference(context, c, inputId),
                        child: const Text('名前を変える'),
                      ),
                      HubLink(
                        '資料から外す',
                        key: const Key('reference-remove'),
                        onPressed: busy
                            ? null
                            : () => removeReference(
                                context,
                                c,
                                inputId,
                                entry!.label,
                              ),
                      ),
                    ],
                  ),
          ),
      ],
    );
  }

  /// 押すと、アプリの外（ブラウザや、ファイルを開くアプリ）で開くもの。
  Widget _outside(
    String text, {
    required Key key,
    required String label,
    required VoidCallback? onTap,
  }) {
    final look = HubLook.of(context);
    return HubTap(
      key: key,
      radius: 6,
      label: label,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: look.touch ? 48 : 30),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: 1,
          child: Text(
            text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: look.bodyStyle.copyWith(
              color: onTap == null ? look.sub : look.acc,
            ),
          ),
        ),
      ),
    );
  }
}
