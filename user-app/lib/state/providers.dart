import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config.dart';
import '../data/api.dart';
import '../data/appointments_repo.dart';
import '../data/auth_repo.dart';
import '../data/consents_repo.dart';
import '../data/journal_files.dart';
import '../data/journal_lock_repo.dart';
import '../data/journal_repo.dart';
import '../data/photo_picker.dart';
import '../data/models.dart';
import '../data/notifications_repo.dart';
import '../data/therapists_repo.dart';
import '../features/call/call_session.dart';
import '../features/call/media.dart';
import '../speech/sherpa_engine.dart';
import '../speech/speech_engine.dart';

// ---------------------------------------------------------------- services
// Tests replace these with fakes (ProviderScope overrides).
final firebaseAuthProvider = Provider<FirebaseAuth>((ref) => FirebaseAuth.instance);
final firestoreProvider = Provider<FirebaseFirestore>((ref) => FirebaseFirestore.instance);

final apiProvider = Provider<Api>((ref) {
  final auth = ref.watch(firebaseAuthProvider);
  return Api(baseUrl: apiUrl, token: () async => auth.currentUser?.getIdToken());
});

final authRepoProvider = Provider<AuthRepository>(
  (ref) => FirebaseAuthRepository(ref.watch(firebaseAuthProvider), ref.watch(apiProvider)),
);
final therapistsRepoProvider = Provider<TherapistsRepository>(
  (ref) => FirestoreTherapistsRepository(ref.watch(firestoreProvider)),
);
final appointmentsRepoProvider = Provider<AppointmentsRepository>(
  (ref) => ApiAppointmentsRepository(ref.watch(firestoreProvider), ref.watch(apiProvider)),
);
final consentsRepoProvider = Provider<ConsentsRepository>(
  (ref) => FirestoreConsentsRepository(ref.watch(firestoreProvider)),
);
final journalRepoProvider = Provider<JournalRepository>(
  (ref) => FirestoreJournalRepository(ref.watch(firestoreProvider), ref.watch(apiProvider)),
);
final journalLockRepoProvider = Provider<JournalLockRepository>(
  (ref) => FirestoreJournalLockRepository(ref.watch(firestoreProvider), ref.watch(firebaseAuthProvider)),
);
final photoPickerProvider = Provider<PhotoPicker>((ref) => ImagePickerPhotoPicker());
final journalFilesProvider = Provider<JournalFiles>((ref) => DeviceJournalFiles());
final notificationsRepoProvider = Provider<NotificationsRepository>(
  (ref) => FirestoreNotificationsRepository(ref.watch(firestoreProvider)),
);

final mediaGatewayProvider = Provider<MediaGateway>((ref) => PermissionHandlerGateway());
final mediaPreviewFactoryProvider = Provider<MediaPreview Function()>((ref) => LiveKitMediaPreview.new);
final callSessionFactoryProvider = Provider<CallSessionFactory>((ref) {
  final repo = ref.watch(appointmentsRepoProvider);
  return (aid) => LiveKitCallSession(aid, repo);
});

/// Speech to text for spoken journal entries, on the phone. One for the app's
/// lifetime: loading the models takes a while on a slow phone, so they're
/// loaded once (and warmed up when the editor opens, for people who speak).
final speechEngineProvider = Provider<SpeechEngine>((ref) {
  final engine = SherpaSpeechEngine();
  ref.onDispose(engine.dispose);
  return engine;
});

/// The clock, so tests can fix "now".
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// "Now", refreshed every 15 seconds, for countdowns and the join window.
final nowProvider = StreamProvider<DateTime>((ref) async* {
  final now = ref.watch(clockProvider);
  yield now();
  yield* Stream.periodic(const Duration(seconds: 15), (_) => now());
});

// ---------------------------------------------------------------- session
final sessionProvider = StreamProvider<AppUser?>((ref) => ref.watch(authRepoProvider).watch());

/// The signed-in client's uid (null until they're a client with role=user).
final clientUidProvider = Provider<String?>((ref) {
  final u = ref.watch(sessionProvider).valueOrNull;
  return u != null && u.isClient ? u.uid : null;
});

// ---------------------------------------------------------------- therapists
final publishedTherapistsProvider = StreamProvider.autoDispose<List<Therapist>>(
  (ref) => ref.watch(therapistsRepoProvider).watchPublished(),
);
final therapistProvider = StreamProvider.autoDispose.family<Therapist?, String>(
  (ref, tid) => ref.watch(therapistsRepoProvider).watchOne(tid),
);
final freeSlotsProvider = StreamProvider.autoDispose.family<List<Slot>, String>(
  (ref, tid) => ref.watch(therapistsRepoProvider).watchFreeSlots(tid),
);
final nextFreeSlotProvider = StreamProvider.autoDispose.family<Slot?, String>(
  (ref, tid) => ref.watch(therapistsRepoProvider).watchNextFree(tid),
);

// ---------------------------------------------------------------- appointments
final myAppointmentsProvider = StreamProvider<List<Appointment>>((ref) {
  final uid = ref.watch(clientUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(appointmentsRepoProvider).watchMine(uid);
});

final appointmentProvider = StreamProvider.autoDispose.family<Appointment?, String>(
  (ref, aid) => ref.watch(appointmentsRepoProvider).watchOne(aid),
);

final joinWindowProvider = StreamProvider<int>((ref) => ref.watch(appointmentsRepoProvider).watchJoinWindowMin());

/// Upcoming (soonest first) and past (latest first).
final upcomingAppointmentsProvider = Provider<List<Appointment>>((ref) {
  final all = ref.watch(myAppointmentsProvider).valueOrNull ?? const [];
  return all.where((a) => a.isUpcoming).toList()..sort((a, b) => a.start.compareTo(b.start));
});
final pastAppointmentsProvider = Provider<List<Appointment>>((ref) {
  final all = ref.watch(myAppointmentsProvider).valueOrNull ?? const [];
  return all.where((a) => !a.isUpcoming).toList()..sort((a, b) => b.start.compareTo(a.start));
});

/// The join button's state for one appointment, kept current by [nowProvider].
JoinState watchJoinState(WidgetRef ref, Appointment a) {
  final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
  final window = ref.watch(joinWindowProvider).valueOrNull ?? defaultJoinWindowMin;
  return joinStateFor(a, now, windowMin: window);
}

// ---------------------------------------------------------------- notifications
/// One person's notifications, newest first. Keyed by uid, so a list always
/// belongs to the person it was read for (the banner watcher relies on this).
final notificationsOfProvider = StreamProvider.family<List<AppNotification>, String>(
  (ref, uid) => ref.watch(notificationsRepoProvider).watch(uid),
);

/// The signed-in client's notifications.
final notificationsProvider = Provider<AsyncValue<List<AppNotification>>>((ref) {
  final uid = ref.watch(clientUidProvider);
  return uid == null ? const AsyncData([]) : ref.watch(notificationsOfProvider(uid));
});

final unreadCountProvider = Provider<int>(
  (ref) => (ref.watch(notificationsProvider).valueOrNull ?? const []).where((n) => n.unread).length,
);

// ---------------------------------------------------------------- journal
final journalEntriesProvider = StreamProvider<List<JournalEntry>>((ref) {
  final uid = ref.watch(clientUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(journalRepoProvider).watchEntries(uid);
});

final journalSharesProvider = StreamProvider<List<JournalShare>>((ref) {
  final uid = ref.watch(clientUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(journalRepoProvider).watchShares(uid);
});

/// Active shares of each entry (entry id -> shares).
final activeSharesByEntryProvider = Provider<Map<String, List<JournalShare>>>((ref) {
  final out = <String, List<JournalShare>>{};
  for (final s in ref.watch(journalSharesProvider).valueOrNull ?? const <JournalShare>[]) {
    if (s.active) (out[s.itemRef] ??= []).add(s);
  }
  return out;
});

final journalNoticeProvider = StreamProvider<bool>((ref) {
  final uid = ref.watch(clientUidProvider);
  if (uid == null) return Stream.value(false);
  return ref.watch(consentsRepoProvider).watchJournalNotice(uid);
});

/// The one-time Generate prompt notice was accepted.
final promptsNoticeProvider = StreamProvider<bool>((ref) {
  final uid = ref.watch(clientUidProvider);
  if (uid == null) return Stream.value(false);
  return ref.watch(consentsRepoProvider).watchPromptsNotice(uid);
});

/// The client has spoken an entry before.
final usedVoiceProvider = StreamProvider<bool>((ref) {
  final uid = ref.watch(clientUidProvider);
  if (uid == null) return Stream.value(false);
  return ref.watch(consentsRepoProvider).watchUsedVoice(uid);
});

/// The journal lock (null or off: no PIN).
final journalLockProvider = StreamProvider<JournalLock?>((ref) {
  final uid = ref.watch(clientUidProvider);
  if (uid == null) return Stream.value(null);
  return ref.watch(journalLockRepoProvider).watch(uid);
});

/// The PIN was entered since the journal was opened. Leaving the journal
/// locks it again (the router clears this), so the PIN is asked on every open.
final journalUnlockedProvider = StateProvider<bool>((ref) => false);

/// Therapists the client can share entries with: those who accepted them at
/// least once (the same rule the portal uses for "my clients"), latest first.
final shareTargetsProvider = Provider<List<ShareTarget>>((ref) {
  const accepted = {
    ApptStatus.confirmed,
    ApptStatus.ready,
    ApptStatus.inProgress,
    ApptStatus.completed,
    ApptStatus.noShow,
  };
  final appts = [...(ref.watch(myAppointmentsProvider).valueOrNull ?? const <Appointment>[])]
    ..sort((a, b) => b.start.compareTo(a.start));
  final seen = <String>{};
  return [
    for (final a in appts)
      if (accepted.contains(a.status) && seen.add(a.therapistId)) ShareTarget(a.therapistId, a.therapistName),
  ];
});
