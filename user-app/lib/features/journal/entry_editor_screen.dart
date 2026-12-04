import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'journal_widgets.dart';

/// Journal entry editor (M7): write or edit an entry, choose which therapists
/// may read it, see its topics, delete it. Done saves on the phone at once
/// (PER-6); it uploads by itself when there's a connection.
///
/// After speaking an entry, it opens with what was heard ([spokenText]) so the
/// client can fix it; nothing is saved until Done (FR7.3, FR7.4).
class EntryEditorScreen extends StatelessWidget {
  const EntryEditorScreen({super.key, this.entryId, this.spokenText});

  /// null: a new entry.
  final String? entryId;

  /// A new entry that was spoken: the text heard.
  final String? spokenText;

  @override
  Widget build(BuildContext context) => JournalGate(
    child: _Editor(key: ValueKey(entryId ?? 'new'), entryId: entryId, spokenText: entryId == null ? spokenText : null),
  );
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor({super.key, this.entryId, this.spokenText});

  final String? entryId;
  final String? spokenText;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  final _title = TextEditingController();
  final _text = TextEditingController();
  late final bool _isNew = widget.entryId == null;
  late final bool _spoken = widget.spokenText != null;
  late final String _id;
  bool _filled = false;
  bool _leaving = false;

  /// Share switches the client changed (therapist id -> on/off).
  final _shareChoice = <String, bool>{};

  @override
  void initState() {
    super.initState();
    final uid = ref.read(clientUidProvider) ?? '';
    _id = widget.entryId ?? ref.read(journalRepoProvider).newId(uid);
    _filled = _isNew;
    if (_spoken) _text.text = widget.spokenText!;
    _title.addListener(_changed);
    _text.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(journalEntriesProvider);
    JournalEntry? entry;
    if (!_isNew) {
      if (!entries.hasValue) return const Scaffold(body: Loading());
      entry = entries.value!.where((e) => e.id == _id).firstOrNull;
      if (entry == null) {
        return AppPage(
          title: 'Entry',
          children: const [EmptyState(icon: Icons.menu_book_outlined, text: 'This entry was deleted.')],
        );
      }
      if (!_filled) {
        _title.text = entry.title;
        _text.text = entry.text;
        _filled = true;
      }
    }

    final active = ref.watch(activeSharesByEntryProvider)[_id] ?? const <JournalShare>[];
    final targets = ref.watch(shareTargetsProvider);
    bool sharedNow(String tid) => active.any((s) => s.therapistId == tid);
    bool shareOn(String tid) => _shareChoice[tid] ?? sharedNow(tid);

    final textChanged = _isNew
        ? _title.text.trim().isNotEmpty || _text.text.trim().isNotEmpty
        : _title.text.trim() != entry!.title.trim() || _text.text.trim() != entry.text.trim();
    final sharesChanged = _shareChoice.entries.any((c) => c.value != sharedNow(c.key));
    final dirty = textChanged || sharesChanged;
    final canSave = _text.text.trim().isNotEmpty;

    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final String dateLine;
    if (entry == null) {
      dateLine = '${fmtLongDay(now)} · ${fmtTime(now)}';
    } else {
      final saved = entry.pendingUpload ? "Saved on this phone, uploads when you're online" : 'Saved';
      final edited = entry.editedAt != null ? ' · Edited ${fmtWhen(entry.editedAt!)}' : '';
      dateLine = '${fmtLongDay(entry.createdAt)} · ${fmtTime(entry.createdAt)}$edited · $saved';
    }

    return PopScope(
      canPop: !dirty || _leaving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await _confirm(
          title: 'Discard changes?',
          body: _spoken
              ? "What you said hasn't been saved."
              : _isNew
              ? "This entry hasn't been saved."
              : "Your changes to this entry haven't been saved.",
          yes: 'Discard',
          no: 'Keep writing',
        );
        if (discard && mounted) _leave();
      },
      child: AppPage(
        title: _isNew ? 'New entry' : 'Entry',
        actions: [
          TextButton(
            onPressed: canSave ? () => _save(entry, active, sharedNow, dirty: dirty, textChanged: textChanged) : null,
            child: const Text('Done', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          if (!_isNew)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (_) => _delete(active),
              itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Delete entry'))],
            ),
        ],
        children: [
          if (_spoken) ...[
            const Notice(
              'Check what we heard and fix anything that came out wrong. Nothing is saved until you tap Done.',
              icon: Icons.mic_none,
            ),
            const SizedBox(height: 12),
          ],
          Muted(dateLine, size: 13),
          const SizedBox(height: 12),
          TextField(
            key: const Key('entry-title'),
            controller: _title,
            maxLength: JournalEntry.maxTitle,
            buildCounter: _counterNear(100),
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            decoration: const InputDecoration(hintText: 'Title (optional)'),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('entry-text'),
            controller: _text,
            autofocus: _isNew && !_spoken,
            minLines: 10,
            maxLines: null,
            maxLength: JournalEntry.maxText,
            buildCounter: _counterNear(19000),
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(fontSize: 16.5, height: 1.5),
            decoration: const InputDecoration(hintText: "What's on your mind?"),
          ),
          if (entry != null) EntryTopics(entry),
          const SectionLabel('Share'),
          if (targets.isEmpty)
            const Muted('Once a therapist accepts your booking, you can share entries with them here.')
          else
            Card(
              child: Column(
                children: [
                  for (final t in targets)
                    SwitchListTile(
                      value: shareOn(t.id),
                      onChanged: (v) => setState(() => _shareChoice[t.id] = v),
                      secondary: const Icon(Icons.people_outline, color: AppColors.primary),
                      title: Text('Share with ${t.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(_shareSubtitle(t, active, shareOn(t.id))),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _shareSubtitle(ShareTarget t, List<JournalShare> active, bool on) {
    final s = active.where((s) => s.therapistId == t.id).firstOrNull;
    if (on && s != null && s.sharedAt != null) return 'Shared since ${fmtDay(s.sharedAt!)}';
    if (on) return '${t.name} will be able to read this entry';
    return 'Only you can read this entry';
  }

  InputCounterWidgetBuilder _counterNear(int from) =>
      (context, {required currentLength, required isFocused, maxLength}) =>
          currentLength >= from ? Text('$currentLength / $maxLength') : null;

  void _save(
    JournalEntry? entry,
    List<JournalShare> active,
    bool Function(String) sharedNow, {
    required bool dirty,
    required bool textChanged,
  }) {
    if (!dirty) return _leave();
    final uid = ref.read(clientUidProvider);
    if (uid == null) return;
    final repo = ref.read(journalRepoProvider);
    final now = ref.read(clockProvider)();
    if (entry == null) {
      repo.create(uid, _id, title: _title.text, text: _text.text, at: now, source: _spoken ? 'voice' : 'text');
    } else if (textChanged) {
      repo.edit(uid, entry, title: _title.text, text: _text.text, at: now);
    }
    final all = ref.read(journalSharesProvider).valueOrNull ?? const <JournalShare>[];
    for (final MapEntry(key: tid, value: want) in _shareChoice.entries) {
      if (want == sharedNow(tid)) continue;
      if (want) {
        final previous = all.where((s) => s.id == JournalShare.idFor(uid, tid, _id)).firstOrNull;
        repo.share(uid, tid, _id, previous: previous);
      } else {
        for (final s in active.where((s) => s.therapistId == tid)) {
          repo.stopSharing(s);
        }
      }
    }
    _leave();
  }

  Future<void> _delete(List<JournalShare> active) async {
    final ok = await _confirm(
      title: 'Delete this entry?',
      body:
          "It's removed from your journal with its topics, and from anyone you shared it with. "
          "This can't be undone.",
      yes: 'Delete',
      no: 'Cancel',
      danger: true,
    );
    if (!ok || !mounted) return;
    final uid = ref.read(clientUidProvider);
    if (uid == null) return;
    final messenger = ScaffoldMessenger.of(context);
    ref.read(journalRepoProvider).delete(uid, _id, activeShares: active);
    _leave();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Entry deleted')));
  }

  void _leave() {
    setState(() => _leaving = true);
    context.go('/journal');
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String yes,
    required String no,
    bool danger = false,
  }) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(no)),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: danger ? TextButton.styleFrom(foregroundColor: AppColors.dangerFg) : null,
            child: Text(yes),
          ),
        ],
      ),
    );
    return r ?? false;
  }
}
