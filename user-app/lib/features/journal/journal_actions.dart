import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/journal_files.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import 'export_pdf.dart';
import 'journal_ui.dart';
import 'journal_widgets.dart';

/// Shares [entries] with every therapist the client can share with (those who
/// accepted them). Entries already shared stay as they are.
void shareEntries(WidgetRef ref, Iterable<JournalEntry> entries) {
  final uid = ref.read(clientUidProvider);
  if (uid == null) return;
  final repo = ref.read(journalRepoProvider);
  final targets = ref.read(shareTargetsProvider);
  final all = ref.read(journalSharesProvider).valueOrNull ?? const <JournalShare>[];
  final active = ref.read(activeSharesByEntryProvider);
  for (final e in entries) {
    for (final t in targets) {
      if ((active[e.id] ?? const []).any((s) => s.therapistId == t.id)) continue;
      final previous = all.where((s) => s.id == JournalShare.idFor(uid, t.id, e.id)).firstOrNull;
      repo.share(uid, t.id, e.id, previous: previous);
    }
  }
}

/// Stops every active share of [entries].
void unshareEntries(WidgetRef ref, Iterable<JournalEntry> entries) {
  final repo = ref.read(journalRepoProvider);
  final active = ref.read(activeSharesByEntryProvider);
  for (final e in entries) {
    for (final s in active[e.id] ?? const <JournalShare>[]) {
      repo.stopSharing(s);
    }
  }
}

/// Deletes [entries] straight away, with their photos and shares (FR7.7).
void deleteEntries(WidgetRef ref, Iterable<JournalEntry> entries) {
  final uid = ref.read(clientUidProvider);
  if (uid == null) return;
  final repo = ref.read(journalRepoProvider);
  final active = ref.read(activeSharesByEntryProvider);
  for (final e in entries) {
    repo.delete(uid, e, activeShares: active[e.id] ?? const []);
  }
}

Future<bool> confirmDelete(BuildContext context, int n) => confirmJournal(
  context,
  title: n == 1 ? 'Delete this entry?' : 'Delete $n entries?',
  body: n == 1
      ? "It's removed from your journal straight away, with its photos, and from your therapist if you shared it. "
            "This can't be undone."
      : "They're removed from your journal straight away, with their photos, and from your therapist if you shared "
            "them. This can't be undone.",
  yes: 'Delete',
  danger: true,
);

/// "2 entries" / "1 entry".
String entriesWord(int n) => n == 1 ? '1 entry' : '$n entries';

/// The export sheet (Journal spec, "Export"): one folder of PDFs, saved to the
/// phone or shared.
Future<void> showExportSheet(BuildContext context, WidgetRef ref, List<JournalEntry> entries) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => JournalTheme(child: _ExportSheet(entries)),
    );

class _ExportSheet extends ConsumerStatefulWidget {
  const _ExportSheet(this.entries);

  final List<JournalEntry> entries;

  @override
  ConsumerState<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends ConsumerState<_ExportSheet> {
  String? _busy; // 'save' | 'share'

  Future<List<ExportFile>> _files() async {
    final uid = ref.read(clientUidProvider) ?? '';
    final repo = ref.read(journalRepoProvider);
    final items = <ExportItem>[];
    for (final e in widget.entries) {
      final photos = <Uint8List>[];
      for (final p in e.photos) {
        try {
          final b = await repo.photo(uid, e.id, p.id);
          if (b != null) photos.add(b);
        } on Object {
          if (p.thumb != null) photos.add(p.thumb!); // offline and not on this phone: the thumbnail
        }
      }
      items.add(ExportItem(e, photos));
    }
    return buildExportFiles(items, await PdfFonts.load());
  }

  Future<void> _run(String what) async {
    setState(() => _busy = what);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    final folder = exportFolderName(ref.read(clockProvider)());
    try {
      final files = await _files();
      final out = ref.read(journalFilesProvider);
      if (what == 'save') {
        final where = await out.saveFolder(folder, files);
        if (where == null) {
          // They closed the folder picker: stay on the sheet, nothing saved.
          if (mounted) setState(() => _busy = null);
          return;
        }
        nav.pop();
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('Saved to $where')));
      } else {
        await out.share(folder, files);
        nav.pop();
      }
    } on Object catch (e) {
      debugPrint('export failed: $e');
      if (mounted) setState(() => _busy = null);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text("Couldn't export. Please try again.")));
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.entries.length;
    final names = exportFileNames(widget.entries);
    final folder = exportFolderName(ref.watch(clockProvider)());
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetHandle(),
            Text('Export ${entriesWord(n)}', style: J.t(22, w: FontWeight.w800)),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              decoration: BoxDecoration(color: J.paper, borderRadius: BorderRadius.circular(16)),
              child: Row(
                children: [
                  const Icon(Icons.folder_outlined, color: J.accentDark, size: 28),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(folder, style: J.t(16, w: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text('A folder with one PDF per entry, with its photos', style: J.small),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            for (final name in names.take(3))
              Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 8),
                child: Row(
                  children: [
                    const Icon(Icons.picture_as_pdf_outlined, size: 18, color: J.danger),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name,
                        style: J.t(14.5, c: J.body),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            if (n > 3)
              Padding(
                padding: const EdgeInsets.only(left: 38, bottom: 8),
                child: Text('and ${n - 3} more', style: J.small),
              ),
            const SizedBox(height: 10),
            JButton(
              label: _busy == 'save' ? 'Making PDFs…' : 'Save folder to phone',
              icon: Icons.file_upload_outlined,
              onPressed: _busy == null ? () => _run('save') : null,
            ),
            const SizedBox(height: 12),
            JButton(
              label: _busy == 'share' ? 'Making PDFs…' : 'Share…',
              icon: Icons.share_outlined,
              secondary: true,
              onPressed: _busy == null ? () => _run('share') : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// The adaptive Share button of Select mode (Journal spec, "Sharing several
/// entries"): share the ones that aren't, or unshare when all are shared.
/// Returns whether anything was shared or unshared.
Future<bool> showShareSheet(BuildContext context, WidgetRef ref, List<JournalEntry> picked) async {
  final targets = ref.read(shareTargetsProvider);
  if (targets.isEmpty) return false;
  final active = ref.read(activeSharesByEntryProvider);
  final shared = picked.where((e) => isShared(active, e.id)).toList();
  final notShared = picked.where((e) => !isShared(active, e.id)).toList();
  final who = therapistName(targets);
  final r = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => JournalTheme(
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SheetHandle(),
              if (notShared.isEmpty) ...[
                Text('Stop sharing ${entriesWord(picked.length)}?', style: J.t(22, w: FontWeight.w800)),
                const SizedBox(height: 8),
                Text(
                  "$who won't be able to read ${picked.length == 1 ? 'it' : 'them'} any more.",
                  style: J.t(15, c: J.body, height: 1.4),
                ),
                const SizedBox(height: 20),
                JButton(
                  label: 'Unshare ${entriesWord(picked.length)}',
                  danger: true,
                  onPressed: () => Navigator.pop(ctx, 'unshare'),
                ),
              ] else ...[
                Text(
                  'Share ${entriesWord(notShared.length)} with $who?',
                  style: J.t(22, w: FontWeight.w800, height: 1.25),
                ),
                const SizedBox(height: 8),
                Text(
                  shared.isEmpty
                      ? '$who will be able to read ${notShared.length == 1 ? 'it' : 'them'}. You can stop sharing at any time.'
                      : 'You selected ${picked.length} entries. ${shared.length} ${shared.length == 1 ? 'is' : 'are'} '
                            'already shared, so only the other ${notShared.length == 1 ? 'one' : '${notShared.length}'} will be added.',
                  style: J.t(15, c: J.body, height: 1.4),
                ),
                if (shared.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final e in picked)
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: const BoxDecoration(
                              border: Border(bottom: BorderSide(color: J.line)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        e.displayTitle,
                                        style: J.t(16, w: FontWeight.w700),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(cardDate(e.createdAt).split(' · ').first, style: J.t(13, c: J.muted)),
                                    ],
                                  ),
                                ),
                                Text(
                                  isShared(active, e.id) ? 'Already shared' : 'Will be shared',
                                  style: J.t(13, w: FontWeight.w800, c: isShared(active, e.id) ? J.muted : J.accentDark),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                JButton(
                  label: 'Share ${entriesWord(notShared.length)}',
                  icon: Icons.share_outlined,
                  onPressed: () => Navigator.pop(ctx, 'share'),
                ),
                if (shared.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  JButton(
                    label: 'Unshare all ${picked.length} instead',
                    secondary: true,
                    onPressed: () => Navigator.pop(ctx, 'unshare'),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    ),
  );
  if (r == null || !context.mounted) return false;
  if (r == 'share') {
    shareEntries(ref, notShared);
    showJournalMessage(context, '${entriesWord(notShared.length)} shared with $who');
  } else {
    unshareEntries(ref, picked);
    showJournalMessage(context, 'Stopped sharing ${entriesWord(shared.length)}');
  }
  return true;
}
