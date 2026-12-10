import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/widgets.dart';
import 'journal_actions.dart';
import 'journal_ui.dart';
import 'journal_widgets.dart';
import 'rich/rich_controller.dart';

/// Reading an entry (Journal spec: "Tap an entry. Opens it for reading").
class EntryReadScreen extends StatelessWidget {
  const EntryReadScreen({super.key, required this.entryId});

  final String entryId;

  @override
  Widget build(BuildContext context) => JournalGate(child: _Read(entryId));
}

class _Read extends ConsumerWidget {
  const _Read(this.id);

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(journalEntriesProvider);
    if (!entries.hasValue) return const Scaffold(backgroundColor: J.paper, body: Loading());
    final e = entries.value!.where((x) => x.id == id).firstOrNull;
    if (e == null) {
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
    final active = ref.watch(activeSharesByEntryProvider);
    final targets = ref.watch(shareTargetsProvider);
    final shared = isShared(active, e.id);
    final uid = ref.watch(clientUidProvider) ?? '';
    final edited = e.editedAt != null ? ' · Edited ${fmtWhen(e.editedAt!)}' : '';

    Future<void> more() async {
      final r = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => JournalTheme(
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SheetHandle(),
                  for (final (value, icon, label, danger) in [
                    ('share', Icons.share_outlined, shared ? 'Unshare with Therapist' : 'Share with Therapist', false),
                    ('export', Icons.ios_share, 'Export as PDF', false),
                    ('delete', Icons.delete_outline, 'Delete', true),
                  ])
                    ListTile(
                      leading: Icon(icon, color: danger ? J.danger : J.ink),
                      title: Text(
                        label,
                        style: J.t(16.5, w: FontWeight.w700, c: danger ? J.danger : J.ink),
                      ),
                      onTap: () => Navigator.pop(ctx, value),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      if (r == null || !context.mounted) return;
      switch (r) {
        case 'share':
          if (shared) {
            unshareEntries(ref, [e]);
            showJournalMessage(context, 'Stopped sharing this entry');
          } else if (targets.isEmpty) {
            showJournalMessage(context, 'Connect with a therapist to share entries');
          } else {
            shareEntries(ref, [e]);
            showJournalMessage(context, 'Shared with ${therapistName(targets)}');
          }
        case 'export':
          await showExportSheet(context, ref, [e]);
        case 'delete':
          if (await confirmDelete(context, 1)) {
            deleteEntries(ref, [e]);
            if (context.mounted) {
              context.go('/journal');
              showJournalMessage(context, 'Entry deleted');
            }
          }
      }
    }

    return Scaffold(
      backgroundColor: J.paper,
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 64,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  JIconButton(icon: Icons.arrow_back, tooltip: 'Back', onTap: () => context.go('/journal')),
                  const Spacer(),
                  JIconButton(
                    icon: e.bookmarked ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                    color: e.bookmarked ? J.bookmark : J.ink,
                    tooltip: e.bookmarked ? 'Remove Bookmark' : 'Add Bookmark',
                    onTap: () => ref.read(journalRepoProvider).setBookmarked(uid, e.id, !e.bookmarked),
                  ),
                  JIconButton(
                    icon: Icons.edit_outlined,
                    tooltip: 'Edit',
                    onTap: () => context.go('/journal/${e.id}/edit'),
                  ),
                  JIconButton(icon: Icons.more_vert, tooltip: 'More options', onTap: more),
                  const SizedBox(width: 8),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(J.hPad, 0, J.hPad, 28),
                children: [
                  Text('${fmtFullDay(e.createdAt)} · ${fmtTime(e.createdAt)}$edited', style: J.cardDate),
                  if (e.pendingUpload) ...[
                    const SizedBox(height: 4),
                    Text("Saved on this phone. It uploads when you're online.", style: J.t(13, c: J.muted)),
                  ],
                  const SizedBox(height: 10),
                  if (e.title.isNotEmpty) ...[Text(e.title, style: J.editorTitle), const SizedBox(height: 10)],
                  if (e.text.isNotEmpty) SelectableText.rich(docSpan(e.doc.trimmed(), J.editorText)),
                  if (e.hasPhotos) ...[
                    const SizedBox(height: 18),
                    JLabel('Photos · ${e.photos.length}', size: 12),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < e.photos.length; i++) _PhotoThumb(uid: uid, entry: e, index: i, size: 104),
                      ],
                    ),
                  ],
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: J.card,
                      border: Border.all(color: J.line),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(shared ? Icons.share_outlined : Icons.lock_outline, color: J.accent, size: 21),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            shared ? '${therapistName(targets)} can read this entry' : 'Only you can read this entry',
                            style: J.t(15, w: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A photo that loads in full when it's opened.
class _PhotoThumb extends ConsumerWidget {
  const _PhotoThumb({required this.uid, required this.entry, required this.index, required this.size});

  final String uid;
  final JournalEntry entry;
  final int index;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = entry.photos[index];
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => PhotoViewer(
            count: entry.photos.length,
            initial: index,
            load: (i) => ref.read(journalRepoProvider).photo(uid, entry.id, entry.photos[i].id),
            thumbs: [for (final x in entry.photos) x.thumb],
          ),
        ),
      ),
      child: PhotoTile(bytes: p.thumb, size: size, radius: 14, index: index, semanticLabel: 'Photo ${index + 1}, open'),
    );
  }
}

/// Full-screen photos, swiped left and right.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({super.key, required this.count, required this.initial, required this.load, required this.thumbs});

  final int count;
  final int initial;
  final Future<Uint8List?> Function(int index) load;
  final List<Uint8List?> thumbs;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final _pages = PageController(initialPage: widget.initial);
  late int _at = widget.initial;
  final _cache = <int, Future<Uint8List?>>{};

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: Text(
        '${_at + 1} of ${widget.count}',
        style: J.t(17, w: FontWeight.w700, c: Colors.white),
      ),
    ),
    body: PageView.builder(
      controller: _pages,
      itemCount: widget.count,
      onPageChanged: (i) => setState(() => _at = i),
      itemBuilder: (_, i) => FutureBuilder<Uint8List?>(
        future: _cache[i] ??= widget.load(i).catchError((Object _) => null),
        builder: (_, s) {
          final bytes = s.data ?? widget.thumbs[i];
          if (bytes == null) return const Center(child: CircularProgressIndicator(color: Colors.white));
          return InteractiveViewer(
            child: Center(child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true)),
          );
        },
      ),
    ),
  );
}
