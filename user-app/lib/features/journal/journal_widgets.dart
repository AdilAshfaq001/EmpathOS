import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../call/safety_sheet.dart';

/// What Gemini's use of journal text means for the client. Kept in one place so
/// it can change with the Gemini plan EmpathOS uses (on the free tier Google
/// may use what it reads to improve its services).
const geminiDataLine = "On the plan EmpathOS uses for now, Google may keep and use that text to improve its services.";

/// Shows the journal privacy notice until the client has read it (section 3.1,
/// FR2.9: before the first journal capture), then [child].
class JournalGate extends ConsumerWidget {
  const JournalGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(journalNoticeProvider);
    return switch (notice) {
      AsyncData(value: true) => child,
      AsyncData() || AsyncError() => const JournalNoticePage(),
      _ => const Scaffold(body: Loading()),
    };
  }
}

class JournalNoticePage extends ConsumerWidget {
  const JournalNoticePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget point(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: AppColors.primary),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 15.5, height: 1.4))),
        ],
      ),
    );
    return AppPage(
      title: 'Journal',
      bottom: FilledButton(
        onPressed: () {
          final uid = ref.read(clientUidProvider);
          if (uid != null) ref.read(consentsRepoProvider).acceptJournalNotice(uid);
        },
        child: const Text('Continue'),
      ),
      children: [
        const Text(
          'Before you start your journal',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink),
        ),
        const SizedBox(height: 18),
        point(
          Icons.lock_outline,
          'Your entries are stored in Google Firebase under your account. Only you can read them.',
        ),
        point(
          Icons.people_outline,
          'You choose which entries a therapist can read, and you can stop sharing at any time.',
        ),
        point(
          Icons.auto_awesome_outlined,
          'To find the topics in an entry, like "Exams" or "Sleep", its text is sent to Gemini, '
          "Google's AI service. $geminiDataLine",
        ),
        point(Icons.delete_outline, 'You can delete any entry. Its topics are deleted with it.'),
        point(Icons.translate, 'Write in English.'),
        const SizedBox(height: 4),
        Notice(
          "No one watches your journal as you write. If you're in danger or might hurt yourself, "
          'please get help now.',
          icon: Icons.health_and_safety_outlined,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: () => showSafetySheet(context), child: const Text('Open the Safety Hub')),
        ),
      ],
    );
  }
}

/// "Topics in this entry": what Gemini found, or where that stands.
class EntryTopics extends StatelessWidget {
  const EntryTopics(this.entry, {super.key});

  final JournalEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = entry.topics;
    final List<Widget> body;
    if (t != null && (entry.topicsCurrent || entry.topicsOutdated)) {
      body = [
        if (t.isEmpty) const Muted('No topics found in this entry.') else TopicChips(t.all),
        if (entry.topicsOutdated) ...[
          const SizedBox(height: 8),
          Muted(
            entry.findingTopics ? 'Based on an earlier version. Updating…' : 'Based on an earlier version.',
            size: 13,
          ),
        ],
      ];
    } else if (entry.findingTopics) {
      body = const [Muted('Finding topics…')];
    } else {
      return const SizedBox.shrink(); // never analysed, skipped or failed
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionLabel('Topics in this entry'),
        ...body,
        const SizedBox(height: 6),
        const Muted('Found by Gemini. Therapists see them only on entries you share.', size: 12.5),
      ],
    );
  }
}

class TopicChips extends StatelessWidget {
  const TopicChips(this.topics, {super.key});

  final List<String> topics;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final t in topics)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.card,
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(t, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ),
    ],
  );
}

/// "Shared with Dr. Ayesha" / "Shared with 2 therapists".
String? sharedWithLabel(List<JournalShare>? shares, List<ShareTarget> targets) {
  if (shares == null || shares.isEmpty) return null;
  if (shares.length > 1) return 'Shared with ${shares.length} therapists';
  final name = targets.where((t) => t.id == shares.first.therapistId).map((t) => t.name).firstOrNull;
  return 'Shared with ${name ?? 'your therapist'}';
}

/// Monday of the week [d] is in.
DateTime weekStart(DateTime d) => dateOnly(d).subtract(Duration(days: d.weekday - 1));
