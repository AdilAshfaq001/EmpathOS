import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/widgets.dart';
import '../call/safety_sheet.dart';
import 'journal_ui.dart';
import 'pin_screen.dart';

/// What Gemini's use of journal text means for the client. Kept in one place so
/// it can change with the Gemini plan EmpathOS uses (on the free tier Google
/// may use what it reads to improve its services).
const geminiDataLine =
    'On the plan EmpathOS uses for now, Google may keep and use what it reads to improve its services.';

/// Every journal screen sits behind this: the journal privacy notice until the
/// client has read it (FR2.9: before the first journal capture), then the PIN
/// when the journal is locked (Journal spec: asked every time it's opened,
/// before any entry or insight is shown).
class JournalGate extends ConsumerWidget {
  const JournalGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(journalNoticeProvider);
    final lock = ref.watch(journalLockProvider);
    final unlocked = ref.watch(journalUnlockedProvider);
    final Widget page = switch (notice) {
      AsyncData(value: true) => switch (lock) {
        AsyncData(:final value) when value != null && value.on && !unlocked => const PinScreen(mode: PinMode.unlock),
        AsyncData() || AsyncError() => child,
        _ => const Scaffold(backgroundColor: J.paper, body: Loading()),
      },
      AsyncData() || AsyncError() => const JournalNoticePage(),
      _ => const Scaffold(backgroundColor: J.paper, body: Loading()),
    };
    return JournalTheme(child: page);
  }
}

class JournalNoticePage extends ConsumerWidget {
  const JournalNoticePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget point(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: J.accent),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: J.t(15.5, height: 1.45))),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: J.paper,
      appBar: AppBar(
        backgroundColor: J.paper,
        leading: JIconButton(icon: Icons.arrow_back, tooltip: 'Back', onTap: () => context.go('/')),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(J.hPad, 0, J.hPad, 16),
                children: [
                  Text('Before you start your journal', style: J.t(26, w: FontWeight.w800, height: 1.2)),
                  const SizedBox(height: 20),
                  point(
                    Icons.lock_outline,
                    'Your entries and photos are stored in Google Firebase under your account. Only you can read them. '
                    'You can also lock the journal with a PIN.',
                  ),
                  point(
                    Icons.share_outlined,
                    'You choose which entries a therapist can read, and you can stop sharing at any time.',
                  ),
                  point(
                    Icons.auto_awesome_outlined,
                    'To find what an entry is about, like "Exams" or "Sleep", its text and photos are sent to Gemini, '
                    "Google's AI service. $geminiDataLine",
                  ),
                  point(
                    Icons.mic_none,
                    'If you speak an entry, your voice is sent through EmpathOS to Deepgram, a speech-to-text '
                    "service, to turn it into words while you talk. The recording isn't kept, and Deepgram is asked "
                    'not to use it to improve its service.',
                  ),
                  point(
                    Icons.delete_outline,
                    'You can delete any entry. It is removed straight away, with its photos.',
                  ),
                  point(Icons.translate, 'Write or speak in English.'),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: J.card,
                      border: Border.all(color: J.line),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.health_and_safety_outlined, color: J.accent, size: 22),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "No one watches your journal as you write. If you're in danger or might hurt yourself, "
                                'please get help now.',
                                style: J.t(14.5, c: J.body, height: 1.45),
                              ),
                              const SizedBox(height: 4),
                              TextButton(
                                onPressed: () => showSafetySheet(context),
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  foregroundColor: J.accent,
                                  textStyle: J.t(14.5, w: FontWeight.w800),
                                ),
                                child: const Text('Open the Safety Hub'),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(J.hPad, 8, J.hPad, 16),
              child: JButton(
                label: 'Continue',
                onPressed: () {
                  final uid = ref.read(clientUidProvider);
                  if (uid != null) ref.read(consentsRepoProvider).acceptJournalNotice(uid);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Monday of the week [d] is in.
DateTime weekStart(DateTime d) => dateOnly(d).subtract(Duration(days: d.weekday - 1));

/// "Tue 1 Dec · 10:42 PM".
String cardDate(DateTime d) => '${fmtDay(d)} · ${fmtTime(d)}';

/// The therapists an entry can be shared with, as the editor and sheets name
/// them: "Dr. Ayesha" for one, "your 2 therapists" for more.
String therapistName(List<ShareTarget> targets) {
  if (targets.length == 1) return shortTherapistName(targets.first.name);
  return 'your ${targets.length} therapists';
}

/// "Dr. Ayesha Khan" -> "Dr. Ayesha".
String shortTherapistName(String full) {
  final parts = full.trim().split(RegExp(r'\s+'));
  if (parts.length >= 3 && parts.first.toLowerCase().startsWith('dr')) return '${parts[0]} ${parts[1]}';
  return full.trim();
}

/// Whether [entryId] is shared with every therapist the client can share with.
bool isShared(Map<String, List<JournalShare>> active, String entryId) => (active[entryId] ?? const []).isNotEmpty;
