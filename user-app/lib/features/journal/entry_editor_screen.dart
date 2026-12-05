import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api.dart';
import '../../data/journal_photos.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/widgets.dart';
import 'editor_panels.dart';
import 'entry_read_screen.dart';
import 'journal_actions.dart';
import 'journal_ui.dart';
import 'journal_widgets.dart';
import 'rich/rich_controller.dart';

/// Create Entry (Journal spec): back, Aa and Save at the top; an optional
/// title; the writing area; photos in a strip under the text; Share to
/// Therapist at the bottom; and a toolbar for Generate prompt, gallery,
/// camera and voice. Save stores the entry on the phone at once (it uploads
/// by itself) and goes back to the list.
class EntryEditorScreen extends StatelessWidget {
  const EntryEditorScreen({super.key, this.entryId});

  /// null: a new entry.
  final String? entryId;

  @override
  Widget build(BuildContext context) => JournalGate(
    child: _Editor(key: ValueKey(entryId ?? 'new'), entryId: entryId),
  );
}

/// A photo in the editor: one already saved, or one picked just now.
class _EditPhoto {
  _EditPhoto.saved(JournalPhotoRef r) : id = r.id, saved = r, fresh = null;
  _EditPhoto.fresh(PreparedPhoto p) : id = p.id, saved = null, fresh = p;

  final String id;
  final JournalPhotoRef? saved;
  final PreparedPhoto? fresh;

  Uint8List? get thumb => fresh?.thumb ?? saved?.thumb;
}

enum _Panel { none, format, prompt, voice }

class _Editor extends ConsumerStatefulWidget {
  const _Editor({super.key, this.entryId});

  final String? entryId;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  final _title = TextEditingController();
  late RichTextController _body = RichTextController();
  final _bodyFocus = FocusNode();
  late final bool _isNew = widget.entryId == null;
  late final String _id;
  late final DateTime _openedAt;
  bool _filled = false;
  bool _leaving = false;

  final _photos = <_EditPhoto>[];
  int _preparing = 0;

  /// The client changed the Share to Therapist switch (null: as it was).
  bool? _shareChoice;

  _Panel _panel = _Panel.none;
  PromptState _promptState = PromptState.empty;
  List<String> _prompts = const [];
  String? _promptMessage;
  int _promptRequest = 0;
  bool _spoke = false;

  String _savedBody = '';
  String _savedTitle = '';

  @override
  void initState() {
    super.initState();
    final uid = ref.read(clientUidProvider) ?? '';
    _id = widget.entryId ?? ref.read(journalRepoProvider).newId(uid);
    _openedAt = ref.read(clockProvider)();
    _filled = _isNew;
    _title.addListener(_changed);
    _body.addListener(_changed);
    // For people who speak entries: load the speech models now (slow on a
    // weak phone), so the microphone is quick.
    ref.listenManual(usedVoiceProvider, (_, next) {
      if (next.valueOrNull == true) unawaited(ref.read(speechEngineProvider).prepare().catchError((Object _) {}));
    }, fireImmediately: true);
    // Whether the prompts notice was accepted, ready before Generate prompt is tapped.
    ref.listenManual(promptsNoticeProvider, (_, _) {}, fireImmediately: true);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  void _fill(JournalEntry e) {
    _title.text = e.title;
    _body.removeListener(_changed);
    _body.dispose();
    _body = RichTextController(doc: e.doc.trimmed())..addListener(_changed);
    _photos
      ..clear()
      ..addAll(e.photos.map(_EditPhoto.saved));
    _savedTitle = e.title.trim();
    _savedBody = _body.doc.trimmed().encode();
    _filled = true;
  }

  // ---------------------------------------------------------------- photos
  int get _room => JournalEntry.maxPhotos - _photos.length - _preparing;

  Future<void> _addPhotos({required bool camera}) async {
    _closePanels();
    if (_room <= 0) {
      showJournalMessage(context, 'An entry can have up to ${JournalEntry.maxPhotos} photos.');
      return;
    }
    final picker = ref.read(photoPickerProvider);
    List<Uint8List> raw;
    try {
      raw = camera ? [?await picker.fromCamera()] : await picker.fromGallery(_room);
    } on PlatformException catch (e) {
      debugPrint('photo picker failed: $e');
      if (mounted) {
        showJournalMessage(
          context,
          camera
              ? 'EmpathOS needs the camera to take a photo. Allow it in your phone settings.'
              : "Couldn't open your photos.",
        );
      }
      return;
    }
    raw = raw.take(_room).toList();
    if (raw.isEmpty || !mounted) return;
    final uid = ref.read(clientUidProvider) ?? '';
    final repo = ref.read(journalRepoProvider);
    setState(() => _preparing += raw.length);
    for (final r in raw) {
      try {
        final p = await preparePhoto(repo.newPhotoId(uid), r);
        if (!mounted) return;
        setState(() => _photos.add(_EditPhoto.fresh(p)));
      } on Object catch (e) {
        debugPrint('photo could not be prepared: $e');
        if (mounted) showJournalMessage(context, "One photo couldn't be added.");
      } finally {
        if (mounted) setState(() => _preparing--);
      }
    }
  }

  Future<void> _removePhoto(_EditPhoto p) async {
    final ok = await confirmJournal(
      context,
      title: 'Remove this photo?',
      body: 'It’s removed from the entry when you save.',
      yes: 'Remove',
      danger: true,
    );
    if (ok && mounted) setState(() => _photos.remove(p));
  }

  // ---------------------------------------------------------------- prompts
  bool get _hasContent => _title.text.trim().isNotEmpty || !_body.doc.isEmpty || _photos.isNotEmpty;

  void _promptTapped() {
    FocusScope.of(context).unfocus();
    if (_panel == _Panel.prompt && _promptState != PromptState.notice) {
      // Tapping again asks again.
    }
    if (!_hasContent) {
      return setState(() {
        _panel = _Panel.prompt;
        _promptState = PromptState.empty;
      });
    }
    if (ref.read(promptsNoticeProvider).valueOrNull != true) {
      return setState(() {
        _panel = _Panel.prompt;
        _promptState = PromptState.notice;
      });
    }
    unawaited(_generate());
  }

  void _acceptPrompts() {
    final uid = ref.read(clientUidProvider);
    if (uid != null) ref.read(consentsRepoProvider).acceptPromptsNotice(uid);
    unawaited(_generate());
  }

  Future<void> _generate() async {
    final request = ++_promptRequest;
    setState(() {
      _panel = _Panel.prompt;
      _promptState = PromptState.loading;
    });
    final uid = ref.read(clientUidProvider) ?? '';
    final repo = ref.read(journalRepoProvider);
    try {
      final photos = <Uint8List>[];
      for (final p in _photos) {
        if (p.fresh != null) {
          photos.add(p.fresh!.bytes);
        } else {
          final b = await repo.photo(uid, _id, p.id).catchError((Object _) => null);
          if (b != null) photos.add(b);
        }
      }
      final r = await repo.prompts(title: _title.text.trim(), text: _body.doc.trimmed().text, photos: photos);
      if (!mounted || request != _promptRequest) return;
      setState(() {
        _prompts = r.prompts.take(3).toList();
        _promptState = _prompts.isEmpty ? PromptState.nothing : PromptState.suggestions;
      });
    } on ApiError catch (e) {
      if (!mounted || request != _promptRequest) return;
      setState(() {
        _promptState = PromptState.offline;
        _promptMessage = e.unreachable ? "Prompts need a connection. Try again when you're online." : e.message;
      });
    }
  }

  void _pickPrompt(String q) {
    _body.addPrompt(q);
    setState(() => _panel = _Panel.none);
    _bodyFocus.requestFocus();
  }

  // ---------------------------------------------------------------- panels
  void _closePanels() {
    if (_panel != _Panel.none) setState(() => _panel = _Panel.none);
  }

  void _toggleFormat() {
    if (_panel == _Panel.format) return _closePanels();
    // The panel takes the keyboard's place; the selection stays.
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    setState(() => _panel = _Panel.format);
  }

  void _openVoice() {
    FocusScope.of(context).unfocus();
    setState(() => _panel = _Panel.voice);
  }

  // ---------------------------------------------------------------- saving
  bool _dirty(JournalEntry? entry, bool sharedNow) {
    final shareChanged = _shareChoice != null && _shareChoice != sharedNow;
    if (_isNew) return _hasContent || shareChanged;
    final photosChanged = _photos.any((p) => p.fresh != null) || _photos.length != entry!.photos.length;
    return _title.text.trim() != _savedTitle ||
        _body.doc.trimmed().encode() != _savedBody ||
        photosChanged ||
        shareChanged;
  }

  void _save(JournalEntry? entry, bool sharedNow) {
    final uid = ref.read(clientUidProvider);
    if (uid == null) return;
    if (_preparing > 0) {
      showJournalMessage(context, 'One moment: a photo is still being added.');
      return;
    }
    if (!_dirty(entry, sharedNow)) return _leave();
    final repo = ref.read(journalRepoProvider);
    final now = ref.read(clockProvider)();
    final doc = _body.doc;
    final fresh = [
      for (final p in _photos)
        if (p.fresh != null) p.fresh!,
    ];
    if (entry == null) {
      repo.create(
        uid,
        _id,
        title: _title.text,
        doc: doc,
        at: _openedAt.isAfter(now) ? now : _openedAt,
        source: _spoke ? 'voice' : 'text',
        photos: fresh,
      );
    } else {
      final kept = {
        for (final p in _photos)
          if (p.saved != null) p.id,
      };
      final contentChanged =
          _title.text.trim() != _savedTitle ||
          doc.trimmed().encode() != _savedBody ||
          fresh.isNotEmpty ||
          kept.length != entry.photos.length;
      if (contentChanged) {
        repo.edit(
          uid,
          entry,
          title: _title.text,
          doc: doc,
          at: now,
          addPhotos: fresh,
          removePhotos: {
            for (final p in entry.photos)
              if (!kept.contains(p.id)) p.id,
          },
        );
      }
    }
    final want = _shareChoice;
    if (want != null && want != sharedNow) {
      // The entry object for a new entry doesn't exist yet: share by id.
      final e = entry ?? JournalEntry(id: _id, text: '', createdAt: now);
      want ? shareEntries(ref, [e]) : unshareEntries(ref, [e]);
    }
    _leave();
  }

  void _leave() {
    setState(() => _leaving = true);
    if (_isNew) {
      context.go('/journal');
    } else {
      context.go('/journal/$_id');
    }
  }

  // ---------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(journalEntriesProvider);
    JournalEntry? entry;
    if (!_isNew) {
      if (!entries.hasValue) return const Scaffold(backgroundColor: J.paper, body: Loading());
      entry = entries.value!.where((e) => e.id == _id).firstOrNull;
      if (entry == null) {
        return Scaffold(
          backgroundColor: J.paper,
          appBar: AppBar(
            backgroundColor: J.paper,
            leading: JIconButton(icon: Icons.arrow_back, tooltip: 'Back', onTap: () => context.go('/journal')),
          ),
          body: Center(
            child: Text('This entry was deleted.', style: J.t(16, c: J.muted)),
          ),
        );
      }
      if (!_filled) _fill(entry);
    }
    final targets = ref.watch(shareTargetsProvider);
    final sharedNow = isShared(ref.watch(activeSharesByEntryProvider), _id);
    final shareOn = _shareChoice ?? sharedNow;
    final dirty = _dirty(entry, sharedNow);
    final when = entry?.createdAt ?? _openedAt;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;

    return PopScope(
      canPop: !dirty || _leaving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_panel != _Panel.none) return _closePanels();
        final discard = await confirmJournal(
          context,
          title: 'Discard changes?',
          body: _isNew ? "This entry hasn't been saved." : "Your changes to this entry haven't been saved.",
          yes: 'Discard',
          no: 'Keep writing',
          danger: true,
        );
        if (discard && context.mounted) {
          setState(() => _leaving = true);
          context.go(_isNew ? '/journal' : '/journal/$_id');
        }
      },
      child: Scaffold(
        backgroundColor: J.paper,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              SizedBox(
                height: 64,
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    JIconButton(
                      icon: Icons.arrow_back,
                      tooltip: 'Back',
                      onTap: () => Navigator.of(context).maybePop().then((popped) {
                        if (!popped && context.mounted && !dirty) context.go(_isNew ? '/journal' : '/journal/$_id');
                      }),
                    ),
                    const Spacer(),
                    Semantics(
                      button: true,
                      toggled: _panel == _Panel.format,
                      label: 'Formatting',
                      excludeSemantics: true,
                      child: Material(
                        color: _panel == _Panel.format ? J.blueTint : Colors.transparent,
                        shape: const CircleBorder(),
                        child: InkWell(
                          key: const Key('format-button'),
                          customBorder: const CircleBorder(),
                          onTap: _toggleFormat,
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: Center(
                              child: Text(
                                'Aa',
                                style: J.t(19, w: FontWeight.w800, c: _panel == _Panel.format ? J.blueDark : J.ink),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 40,
                      child: FilledButton(
                        key: const Key('save-entry'),
                        onPressed: () => _save(entry, sharedNow),
                        style: FilledButton.styleFrom(
                          backgroundColor: J.blue,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 40), // the app theme makes buttons full width
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          textStyle: J.t(15, w: FontWeight.w800),
                        ),
                        child: const Text('Save'),
                      ),
                    ),
                    const SizedBox(width: 18),
                  ],
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () {
                    if (_panel == _Panel.prompt) _closePanels();
                  },
                  child: CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: J.hPad),
                        sliver: SliverList.list(
                          children: [
                            Text(
                              '${fmtFullDay(when)} · ${fmtTime(when)}${entry?.pendingUpload == true ? ' · Waiting to upload' : ''}',
                              style: J.cardDate,
                            ),
                            const SizedBox(height: 6),
                            TextField(
                              key: const Key('entry-title'),
                              controller: _title,
                              maxLength: JournalEntry.maxTitle,
                              buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                              textCapitalization: TextCapitalization.sentences,
                              textInputAction: TextInputAction.next,
                              onSubmitted: (_) => _bodyFocus.requestFocus(),
                              onTap: () => _panel == _Panel.format ? null : _closePanels(),
                              style: J.editorTitle,
                              decoration: InputDecoration(
                                hintText: 'Title',
                                hintStyle: J.editorTitle.copyWith(color: J.faint),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                              ),
                            ),
                            TextField(
                              key: const Key('entry-text'),
                              controller: _body,
                              focusNode: _bodyFocus,
                              autofocus: _isNew,
                              minLines: _isNew ? 6 : 2,
                              maxLines: null,
                              maxLength: JournalEntry.maxText,
                              buildCounter: (_, {required currentLength, required isFocused, maxLength}) =>
                                  currentLength >= 19000 ? Text('$currentLength / $maxLength') : null,
                              keyboardType: TextInputType.multiline,
                              textCapitalization: TextCapitalization.sentences,
                              onTap: () => _panel == _Panel.format ? null : _closePanels(),
                              style: J.editorText,
                              decoration: InputDecoration(
                                hintText: 'Start writing…',
                                hintStyle: J.editorText.copyWith(color: J.faint),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                              ),
                            ),
                            if (_photos.isNotEmpty || _preparing > 0) ...[
                              const SizedBox(height: 12),
                              JLabel('Photos · ${_photos.length + _preparing} of ${JournalEntry.maxPhotos}', size: 12),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (var i = 0; i < _photos.length; i++) _photoTile(i, entry),
                                  for (var i = 0; i < _preparing; i++)
                                    Container(
                                      width: 62,
                                      height: 62,
                                      decoration: BoxDecoration(color: J.key, borderRadius: BorderRadius.circular(12)),
                                      child: const Center(
                                        child: SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(strokeWidth: 2.2, color: J.blue),
                                        ),
                                      ),
                                    ),
                                  if (_room > 0)
                                    Semantics(
                                      button: true,
                                      label: 'Add pictures',
                                      excludeSemantics: true,
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        onTap: () => _addPhotos(camera: false),
                                        child: CustomPaint(
                                          painter: _DashedBox(),
                                          child: const SizedBox(
                                            width: 62,
                                            height: 62,
                                            child: Icon(Icons.add, color: J.faint),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 20),
                          ],
                        ),
                      ),
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(J.hPad, 0, J.hPad, 14),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            // Hidden while a panel is open, so the panel has the room (as in the mockups).
                            children: [if (_panel == _Panel.none) _shareCard(targets, shareOn)],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_panel == _Panel.prompt)
                PromptCard(
                  state: _promptState,
                  prompts: _prompts,
                  message: _promptMessage,
                  onAccept: _acceptPrompts,
                  onNotNow: _closePanels,
                  onPick: _pickPrompt,
                  onClose: _closePanels,
                ),
              if (_panel == _Panel.voice)
                VoicePanel(
                  onWords: (w) {
                    _spoke = true;
                    _body.insertText(w);
                  },
                  onClose: _closePanels,
                ),
              if (_panel == _Panel.format)
                FormatPanel(controller: _body, onClose: _closePanels)
              else
                _toolbar(keyboard),
            ],
          ),
        ),
      ),
    );
  }

  Widget _photoTile(int i, JournalEntry? entry) {
    final p = _photos[i];
    final uid = ref.read(clientUidProvider) ?? '';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              fullscreenDialog: true,
              builder: (_) => PhotoViewer(
                count: _photos.length,
                initial: i,
                thumbs: [for (final x in _photos) x.thumb],
                load: (k) async =>
                    _photos[k].fresh?.bytes ?? await ref.read(journalRepoProvider).photo(uid, _id, _photos[k].id),
              ),
            ),
          ),
          child: PhotoTile(bytes: p.thumb, size: 62, radius: 12, index: i, semanticLabel: 'Photo ${i + 1}'),
        ),
        // A 36 px target in the photo's corner (only the part inside the photo
        // can be tapped), with the 24 px button drawn where it always was.
        Positioned(
          right: 0,
          top: 0,
          child: Semantics(
            button: true,
            label: 'Remove photo ${i + 1}',
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _removePhoto(p),
              child: SizedBox(
                width: 36,
                height: 36,
                child: Align(
                  alignment: Alignment.topRight,
                  child: Transform.translate(
                    offset: const Offset(6, -6),
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: J.ink,
                        shape: BoxShape.circle,
                        border: Border.all(color: J.paper, width: 2),
                      ),
                      child: const Icon(Icons.close, size: 14, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _shareCard(List<ShareTarget> targets, bool on) {
    final none = targets.isEmpty;
    final who = none ? '' : therapistName(targets);
    final sub = none
        ? 'Once a therapist accepts your booking, you can share entries with them.'
        : on
        ? '${who[0].toUpperCase()}${who.substring(1)} will be able to read this entry'
        : 'Only you can read this entry';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: J.card,
        border: Border.all(color: J.line),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.share_outlined, color: none ? J.faint : J.blue, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Share to Therapist',
                  style: J.t(15.5, w: FontWeight.w800, c: none ? J.muted : J.ink),
                ),
                Text(sub, style: J.t(13, c: J.muted, height: 1.35)),
              ],
            ),
          ),
          Switch(
            key: const Key('share-switch'),
            value: on && !none,
            onChanged: none ? null : (v) => setState(() => _shareChoice = v),
          ),
        ],
      ),
    );
  }

  Widget _toolbar(bool keyboard) {
    Widget tool(IconData icon, String label, VoidCallback onTap, {Key? key}) => Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Tooltip(
        message: label,
        child: Material(
          color: J.tool,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(icon, color: J.blueDark, size: 23, semanticLabel: label),
            ),
          ),
        ),
      ),
    );
    final promptOpen = _panel == _Panel.prompt;
    return Container(
      decoration: const BoxDecoration(
        color: J.card,
        border: Border(top: BorderSide(color: J.line)),
      ),
      padding: EdgeInsets.fromLTRB(16, 10, 16, keyboard ? 10 : 10 + MediaQuery.paddingOf(context).bottom + 6),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 48,
              child: FilledButton.icon(
                key: const Key('generate-prompt'),
                onPressed: _promptTapped,
                icon: const Icon(Icons.auto_awesome_outlined, size: 20),
                label: const Text('Generate prompt', overflow: TextOverflow.ellipsis),
                style: FilledButton.styleFrom(
                  backgroundColor: promptOpen ? J.blue : J.promptBg,
                  foregroundColor: promptOpen ? Colors.white : J.promptFg,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  textStyle: J.t(14.5, w: FontWeight.w800),
                ),
              ),
            ),
          ),
          tool(Icons.image_outlined, 'Add pictures', () => _addPhotos(camera: false), key: const Key('add-pictures')),
          tool(Icons.photo_camera_outlined, 'Camera', () => _addPhotos(camera: true), key: const Key('camera')),
          tool(Icons.mic_none, 'Voice entry', _openVoice, key: const Key('voice-entry')),
        ],
      ),
    );
  }
}

class _DashedBox extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = J.dashed
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12));
    final path = Path()..addRRect(r.deflate(1));
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
