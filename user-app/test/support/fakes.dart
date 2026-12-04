import 'dart:async';

import 'package:empathos_app/app.dart';
import 'package:empathos_app/data/api.dart';
import 'package:empathos_app/data/appointments_repo.dart';
import 'package:empathos_app/data/auth_repo.dart';
import 'package:empathos_app/data/consents_repo.dart';
import 'package:empathos_app/data/journal_repo.dart';
import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/data/notifications_repo.dart';
import 'package:empathos_app/data/therapists_repo.dart';
import 'package:empathos_app/features/call/call_session.dart';
import 'package:empathos_app/features/call/media.dart';
import 'package:empathos_app/router.dart';
import 'package:empathos_app/speech/speech_engine.dart';
import 'package:empathos_app/speech/transcript.dart';
import 'package:empathos_app/state/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

/// Thursday 3 December 2026, 4:00 PM: "now" in every test.
final testNow = DateTime(2026, 12, 3, 16);

const testClient = AppUser(uid: 'u1', email: 'sana@example.com', role: 'user', displayName: 'Sana Ali');

// ---------------------------------------------------------------- fixtures
const ayesha = Therapist(
  id: 't1',
  fullName: 'Dr. Ayesha Khan',
  profession: 'psychiatrist',
  badge: 'License verified with PMDC',
  title: 'Consultant psychiatrist',
  yearsExperience: 9,
  about: 'I help adults with anxiety and low mood.',
  specialties: ['Anxiety', 'Depression'],
  languages: ['Urdu', 'English'],
  sessionFee: 3000,
  city: 'Lahore',
  clinicAddress: '12 Main Boulevard, Gulberg',
  modes: {'online', 'both'},
);

const sara = Therapist(
  id: 't2',
  fullName: 'Sara Malik',
  profession: 'clinical_psychologist',
  badge: 'Degree verified with HEC',
  yearsExperience: 5,
  specialties: ['Anxiety', 'Trauma'],
  languages: ['English'],
);

const bilal = Therapist(
  id: 't3',
  fullName: 'Bilal Ahmed',
  profession: 'clinical_psychologist',
  specialties: ['Sleep'],
  languages: ['Urdu'],
  city: 'Karachi',
  modes: {'in_person'},
);

Slot slot(String id, DateTime start, {String mode = 'online', int minutes = 50, bool booked = false}) =>
    Slot(id: id, start: start, end: start.add(Duration(minutes: minutes)), mode: mode, booked: booked);

Appointment appt(
  String id, {
  required DateTime start,
  String status = ApptStatus.confirmed,
  String mode = 'online',
  String therapistId = 't1',
  String therapistName = 'Dr. Ayesha Khan',
  String userId = 'u1',
  int minutes = 50,
  int? rating,
  String note = '',
  String rejectMessage = '',
  String cancelledBy = '',
  String cancelReason = '',
  String noShowBy = '',
}) =>
    Appointment(
      id: id,
      userId: userId,
      therapistId: therapistId,
      therapistName: therapistName,
      slotId: 'slot-$id',
      start: start,
      end: start.add(Duration(minutes: minutes)),
      mode: mode,
      status: status,
      note: note,
      rating: rating,
      rejectMessage: rejectMessage,
      cancelledBy: cancelledBy,
      cancelReason: cancelReason,
      noShowBy: noShowBy,
    );

Appointment copy(Appointment a, {String? status, int? rating, String? cancelledBy, String? cancelReason}) =>
    Appointment(
      id: a.id,
      userId: a.userId,
      therapistId: a.therapistId,
      therapistName: a.therapistName,
      slotId: a.slotId,
      start: a.start,
      end: a.end,
      mode: a.mode,
      status: status ?? a.status,
      note: a.note,
      rating: rating ?? a.rating,
      rejectMessage: a.rejectMessage,
      cancelledBy: cancelledBy ?? a.cancelledBy,
      cancelReason: cancelReason ?? a.cancelReason,
      noShowBy: a.noShowBy,
    );

AppNotification note(String id, String type, Map<String, dynamic> payload, {bool read = false, DateTime? at}) =>
    AppNotification(
      id: id,
      type: type,
      payload: payload,
      createdAt: at ?? testNow.subtract(const Duration(minutes: 5)),
      readAt: read ? testNow : null,
    );

// ---------------------------------------------------------------- fakes
/// A value that streams its current state, then every change (like a
/// Firestore snapshot listener).
class Live<T> {
  Live(this._value);

  T _value;
  final _changes = StreamController<T>.broadcast(sync: true);

  T get value => _value;
  set value(T v) {
    _value = v;
    _changes.add(v);
  }

  Stream<T> get stream async* {
    yield _value;
    yield* _changes.stream;
  }
}

class FakeAuth implements AuthRepository {
  FakeAuth([AppUser? user]) : _user = Live<AppUser?>(user);

  final Live<AppUser?> _user;
  final calls = <String>[];
  String? failWith;

  @override
  Stream<AppUser?> watch() => _user.stream;

  @override
  Future<void> signIn(String email, String password) async {
    calls.add('signIn $email');
    if (failWith != null) throw AuthFailure(failWith!);
    _user.value = AppUser(uid: 'u1', email: email, role: 'user', displayName: 'Sana Ali');
  }

  @override
  Future<void> signUp(String name, String email, String password) async {
    calls.add('signUp $name $email');
    if (failWith != null) throw AuthFailure(failWith!);
    _user.value = AppUser(uid: 'u1', email: email, role: 'user', displayName: name);
  }

  @override
  Future<void> sendPasswordReset(String email) async => calls.add('reset $email');

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    _user.value = null;
  }
}

class FakeTherapists implements TherapistsRepository {
  FakeTherapists(List<Therapist> therapists, Map<String, List<Slot>> slots)
      : _therapists = Live(therapists),
        _slots = {for (final e in slots.entries) e.key: Live(e.value)};

  final Live<List<Therapist>> _therapists;
  final Map<String, Live<List<Slot>>> _slots;

  Live<List<Slot>> _of(String tid) => _slots.putIfAbsent(tid, () => Live(const []));

  /// Replace a therapist's slots (someone else books one, a new one appears).
  void setSlots(String tid, List<Slot> slots) => _of(tid).value = slots;

  @override
  Stream<List<Therapist>> watchPublished() => _therapists.stream;

  @override
  Stream<Therapist?> watchOne(String tid) =>
      _therapists.stream.map((all) => all.where((t) => t.id == tid).firstOrNull);

  @override
  Stream<List<Slot>> watchFreeSlots(String tid) =>
      _of(tid).stream.map((all) => all.where((s) => !s.booked).toList());

  @override
  Stream<Slot?> watchNextFree(String tid) => watchFreeSlots(tid).map((free) => free.firstOrNull);
}

class FakeAppointments implements AppointmentsRepository {
  FakeAppointments(List<Appointment> initial) : _all = Live({for (final a in initial) a.id: a});

  final Live<Map<String, Appointment>> _all;
  final calls = <String>[];

  /// What the last booking request sent.
  Map<String, Object?>? booked;

  /// Thrown by the next call that changes something.
  ApiError? failNext;

  /// Start times for slots, so a booking becomes a believable appointment.
  final slotStarts = <String, DateTime>{};

  Appointment? operator [](String id) => _all.value[id];
  void put(Appointment a) => _all.value = {..._all.value, a.id: a};

  void _maybeFail() {
    final e = failNext;
    failNext = null;
    if (e != null) throw e;
  }

  @override
  Stream<List<Appointment>> watchMine(String uid) =>
      _all.stream.map((all) => all.values.where((a) => a.userId == uid).toList());

  @override
  Stream<Appointment?> watchOne(String aid) => _all.stream.map((all) => all[aid]);

  @override
  Stream<int> watchJoinWindowMin() => Stream.value(10);

  @override
  Future<String> book({required String therapistId, required String slotId, String? mode, String note = ''}) async {
    calls.add('book $slotId');
    _maybeFail();
    booked = {'therapistId': therapistId, 'slotId': slotId, 'mode': mode, 'note': note};
    put(appt(
      'a-new',
      start: slotStarts[slotId] ?? testNow.add(const Duration(days: 1)),
      status: ApptStatus.pending,
      mode: mode ?? 'online',
      therapistId: therapistId,
      note: note,
    ));
    return 'a-new';
  }

  @override
  Future<void> reschedule(String aid, {required String slotId, String? mode}) async {
    calls.add('reschedule $aid $slotId $mode');
    _maybeFail();
  }

  @override
  Future<void> cancel(String aid, {String reason = ''}) async {
    calls.add('cancel $aid "$reason"');
    _maybeFail();
    final a = this[aid];
    if (a != null) put(copy(a, status: ApptStatus.cancelled, cancelledBy: 'user', cancelReason: reason));
  }

  @override
  Future<JoinInfo> join(String aid) async {
    calls.add('join $aid');
    _maybeFail();
    return const JoinInfo(
      url: 'wss://livekit.test',
      token: 'token',
      identity: 'user-u1',
      otherIdentity: 'therapist-t1',
      otherName: 'Dr. Ayesha Khan',
      status: ApptStatus.ready,
    );
  }

  @override
  Future<void> syncPresence(String aid) async => calls.add('presence $aid');

  @override
  Future<void> rate(String aid, int stars) async {
    calls.add('rate $aid $stars');
    _maybeFail();
    final a = this[aid];
    if (a != null) put(copy(a, rating: stars));
  }
}

class FakeConsents implements ConsentsRepository {
  FakeConsents(Iterable<String> acceptedFor, {bool journalNotice = true, bool voiceNotice = true})
      : accepted = {...acceptedFor},
        journalNotice = Live(journalNotice),
        voiceNotice = Live(voiceNotice);

  /// Whether the notice about speaking an entry was read.
  final Live<bool> voiceNotice;

  @override
  Stream<bool> watchVoiceNotice(String uid) => voiceNotice.stream;

  @override
  Future<void> acceptVoiceNotice(String uid) async => voiceNotice.value = true;

  /// Whether the journal privacy notice was read.
  final Live<bool> journalNotice;

  @override
  Stream<bool> watchJournalNotice(String uid) => journalNotice.stream;

  @override
  Future<void> acceptJournalNotice(String uid) async => journalNotice.value = true;

  /// Therapist ids the client accepted "This call is not recorded" for.
  final Set<String> accepted;

  @override
  Future<bool> hasCallNotice(String uid, String therapistId) async => accepted.contains(therapistId);

  @override
  Future<void> acceptCallNotice(String uid, String therapistId) async => accepted.add(therapistId);
}

/// Journal entries and shares in memory. Every write is applied at once, like
/// Firestore's store on the phone; [offline] marks new writes as waiting to upload.
class FakeJournal implements JournalRepository {
  FakeJournal(List<JournalEntry> entries, List<JournalShare> shares)
      : entries = Live(entries),
        shares = Live(shares);

  final Live<List<JournalEntry>> entries;
  final Live<List<JournalShare>> shares;
  bool offline = false;
  var _n = 0;
  final calls = <String>[];

  JournalEntry? entry(String id) => entries.value.where((e) => e.id == id).firstOrNull;

  /// The server took every waiting write.
  void reconnect() {
    offline = false;
    entries.value = [for (final e in entries.value) _copy(e, pendingUpload: false)];
  }

  static JournalEntry _copy(JournalEntry e,
          {String? title, String? text, DateTime? editedAt, int? version, String? status, bool? pendingUpload}) =>
      JournalEntry(
        id: e.id,
        title: title ?? e.title,
        text: text ?? e.text,
        createdAt: e.createdAt,
        editedAt: editedAt ?? e.editedAt,
        version: version ?? e.version,
        analysisStatus: status ?? e.analysisStatus,
        topics: e.topics,
        pendingUpload: pendingUpload ?? e.pendingUpload,
        source: e.source,
      );

  @override
  Stream<List<JournalEntry>> watchEntries(String uid) => entries.stream;

  @override
  Stream<List<JournalShare>> watchShares(String uid) => shares.stream;

  @override
  String newId(String uid) => 'new${++_n}';

  @override
  Future<void> create(String uid, String id,
      {required String title, required String text, required DateTime at, String source = 'text'}) async {
    calls.add('create $id');
    final e = JournalEntry(
        id: id,
        title: title.trim(),
        text: text.trim(),
        createdAt: at,
        analysisStatus: 'pending',
        pendingUpload: offline,
        source: source);
    entries.value = [e, ...entries.value.where((x) => x.id != id)]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  @override
  Future<void> edit(String uid, JournalEntry entry,
      {required String title, required String text, required DateTime at}) async {
    calls.add('edit ${entry.id}');
    entries.value = [
      for (final e in entries.value)
        e.id == entry.id
            ? _copy(e,
                title: title.trim(),
                text: text.trim(),
                editedAt: at,
                version: e.version + 1,
                status: 'pending',
                pendingUpload: offline)
            : e,
    ];
  }

  @override
  Future<void> delete(String uid, String id, {Iterable<JournalShare> activeShares = const []}) async {
    for (final s in activeShares) {
      await stopSharing(s);
    }
    calls.add('delete $id');
    entries.value = entries.value.where((e) => e.id != id).toList();
  }

  @override
  Future<void> share(String uid, String therapistId, String jid, {JournalShare? previous}) async {
    calls.add('share $jid $therapistId${previous != null ? ' again' : ''}');
    final id = JournalShare.idFor(uid, therapistId, jid);
    shares.value = [
      ...shares.value.where((s) => s.id != id),
      JournalShare(id: id, therapistId: therapistId, itemType: 'journal', itemRef: jid, sharedAt: testNow),
    ];
  }

  @override
  Future<void> stopSharing(JournalShare share) async {
    calls.add('stop ${share.itemRef} ${share.therapistId}');
    shares.value = [
      for (final s in shares.value)
        s.id == share.id
            ? JournalShare(
                id: s.id,
                therapistId: s.therapistId,
                itemType: s.itemType,
                itemRef: s.itemRef,
                sharedAt: s.sharedAt,
                revokedAt: testNow)
            : s,
    ];
  }
}

class FakeNotifications implements NotificationsRepository {
  FakeNotifications(List<AppNotification> initial) : _list = Live(initial);

  final Live<List<AppNotification>> _list;
  final read = <String>[];

  /// A new notification arrives (newest first, like the real query).
  void arrive(AppNotification n) => _list.value = [n, ..._list.value];

  @override
  Stream<List<AppNotification>> watch(String uid) => _list.stream;

  @override
  Future<void> markRead(String id) async {
    read.add(id);
    _list.value = [
      for (final n in _list.value)
        n.id == id
            ? AppNotification(id: n.id, type: n.type, payload: n.payload, createdAt: n.createdAt, readAt: testNow)
            : n,
    ];
  }
}

class FakeMediaGateway implements MediaGateway {
  FakeMediaGateway({required this.camera, required this.microphone});

  bool camera;
  bool microphone;
  int settingsOpened = 0;

  @override
  Future<MediaAccess> request() async => MediaAccess(camera: camera, microphone: microphone);

  @override
  Future<bool> requestMicrophone() async => microphone;

  @override
  Future<void> openSettings() async => settingsOpened++;
}

class FakeMediaPreview extends MediaPreview {
  bool camera = false;
  bool microphone = false;
  final log = <String>[];

  @override
  double get level => microphone ? 0.6 : 0;

  @override
  Future<void> setCamera(bool on) async {
    log.add('camera $on');
    camera = on;
    notifyListeners();
  }

  @override
  Future<void> setMicrophone(bool on) async {
    log.add('mic $on');
    microphone = on;
    notifyListeners();
  }

  @override
  Widget? buildVideo() => camera ? const ColoredBox(key: Key('preview-video'), color: Colors.grey) : null;

  @override
  Future<void> stop() async {
    log.add('stop');
    camera = false;
    microphone = false;
  }
}

/// A scripted video session: tests set the fields and call [emit].
class FakeCallSession extends CallSession {
  FakeCallSession({this.onStart});

  final void Function(FakeCallSession s)? onStart;
  final log = <String>[];
  ({bool mic, bool camera})? startedWith;
  bool disposed = false;

  @override
  CallPhase phase = CallPhase.connecting;
  @override
  String otherName = 'Dr. Ayesha Khan';
  @override
  String? message;
  @override
  bool otherLeft = false;
  @override
  bool reconnecting = false;
  @override
  bool weakConnection = false;
  @override
  bool audioOnly = false;
  @override
  bool micOn = true;
  @override
  bool cameraOn = true;
  @override
  bool frontCamera = true;
  @override
  bool otherVideoOn = true;
  @override
  DateTime? startedAt;

  bool get _final =>
      phase == CallPhase.ended || phase == CallPhase.left || phase == CallPhase.removed || phase == CallPhase.failed;

  void emit([void Function(FakeCallSession s)? change]) {
    change?.call(this);
    notifyListeners();
  }

  /// The therapist is in the room.
  void therapistJoins() => emit((s) {
        s.phase = CallPhase.inCall;
        s.otherLeft = false;
        s.startedAt ??= DateTime.now();
      });

  @override
  Future<void> start({required bool mic, required bool camera}) async {
    startedWith = (mic: mic, camera: camera);
    micOn = mic;
    cameraOn = camera;
    phase = CallPhase.waiting;
    onStart?.call(this);
    notifyListeners();
  }

  @override
  Future<void> setMic(bool on) async {
    log.add('mic $on');
    emit((s) => s.micOn = on);
  }

  @override
  Future<void> setCamera(bool on) async {
    log.add('camera $on');
    emit((s) => s.cameraOn = on);
  }

  @override
  Future<void> flipCamera() async {
    log.add('flip');
    emit((s) => s.frontCamera = !s.frontCamera);
  }

  @override
  Future<void> setAudioOnly(bool on) async {
    log.add('audioOnly $on');
    emit((s) => s.audioOnly = on);
  }

  @override
  Future<void> leave() async {
    log.add('leave');
    emit((s) => s.phase = CallPhase.left);
  }

  @override
  void endedElsewhere() {
    log.add('endedElsewhere');
    if (!_final) emit((s) => s.phase = CallPhase.ended);
  }

  @override
  Widget? buildRemoteVideo() => phase == CallPhase.inCall && otherVideoOn && !audioOnly
      ? const ColoredBox(key: Key('remote-video'), color: Colors.blueGrey)
      : null;

  @override
  Widget? buildLocalVideo() => cameraOn ? const ColoredBox(key: Key('local-video'), color: Colors.teal) : null;

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

/// Speech to text, scripted: [hear] shows words still being spoken, [say]
/// finishes a sentence; [stop] finishes whatever was still being heard.
class FakeSpeechEngine implements SpeechEngine {
  FakeSpeechEngine({this.available = true});

  final bool available;
  final _out = StreamController<Transcript>.broadcast();
  final log = <String>[];
  Transcript heard = Transcript.empty;
  bool _prepared = false;
  bool disposed = false;

  void hear(String partial) => _out.add(heard = heard.withPartial(partial));
  void say(String sentence) => _out.add(heard = heard.withSentence(sentence));

  @override
  bool get isPrepared => _prepared;

  @override
  Stream<Transcript> get transcripts => _out.stream;

  /// Set to keep the models "loading" until it completes.
  Completer<void>? loading;

  @override
  Future<void> prepare() async {
    log.add('prepare');
    if (!available) throw const SpeechUnavailable('not on this device');
    if (loading != null) await loading!.future;
    _prepared = true;
  }

  @override
  Future<void> start() async {
    log.add('start');
    _out.add(heard = Transcript.empty);
  }

  @override
  Future<void> pause() async => log.add('pause');

  @override
  Future<void> resume() async => log.add('resume');

  @override
  Future<Transcript> stop() async {
    log.add('stop');
    if (heard.partial.isNotEmpty) say(tidySentence(heard.partial));
    return heard;
  }

  @override
  Future<void> cancel() async {
    log.add('cancel');
    heard = Transcript.empty;
  }

  @override
  Future<void> dispose() async {
    log.add('dispose');
    disposed = true;
    await _out.close();
  }
}

// ---------------------------------------------------------------- the app
/// The real app and router, with every outside dependency replaced.
class TestApp {
  TestApp({
    AppUser? user = testClient,
    List<Therapist> therapists = const [ayesha],
    Map<String, List<Slot>> slots = const {},
    List<Appointment> appointments = const [],
    List<AppNotification> notifications = const [],
    Iterable<String> noticeAcceptedFor = const [],
    bool journalNotice = true,
    bool voiceNotice = true,
    this.speechAvailable = true,
    List<JournalEntry> journal = const [],
    List<JournalShare> shares = const [],
    bool camera = true,
    bool microphone = true,
    this.onCallStart,
  })  : auth = FakeAuth(user),
        therapistsRepo = FakeTherapists(therapists, slots),
        appointmentsRepo = FakeAppointments(appointments),
        consents = FakeConsents(noticeAcceptedFor, journalNotice: journalNotice, voiceNotice: voiceNotice),
        journalRepo = FakeJournal(journal, shares),
        notificationsRepo = FakeNotifications(notifications),
        media = FakeMediaGateway(camera: camera, microphone: microphone);

  final FakeAuth auth;
  final FakeTherapists therapistsRepo;
  final FakeAppointments appointmentsRepo;
  final FakeConsents consents;
  final FakeJournal journalRepo;
  final FakeNotifications notificationsRepo;
  final FakeMediaGateway media;
  final void Function(FakeCallSession s)? onCallStart;
  final previews = <FakeMediaPreview>[];
  final sessions = <FakeCallSession>[];

  /// Whether speech to text works on this "device".
  final bool speechAvailable;
  late final speech = FakeSpeechEngine(available: speechAvailable);

  FakeMediaPreview get preview => previews.last;
  FakeCallSession get session => sessions.last;

  List<Override> get overrides => [
        authRepoProvider.overrideWithValue(auth),
        therapistsRepoProvider.overrideWithValue(therapistsRepo),
        appointmentsRepoProvider.overrideWithValue(appointmentsRepo),
        consentsRepoProvider.overrideWithValue(consents),
        journalRepoProvider.overrideWithValue(journalRepo),
        notificationsRepoProvider.overrideWithValue(notificationsRepo),
        mediaGatewayProvider.overrideWithValue(media),
        mediaPreviewFactoryProvider.overrideWithValue(() => FakeMediaPreview()..also(previews.add)),
        callSessionFactoryProvider.overrideWithValue((_) => FakeCallSession(onStart: onCallStart)..also(sessions.add)),
        speechEngineProvider.overrideWithValue(speech),
        clockProvider.overrideWithValue(() => testNow),
        nowProvider.overrideWith((ref) => Stream.value(testNow)),
      ];

  /// Starts the app on a tablet-sized screen and opens [location].
  Future<void> open(WidgetTester tester, String location, {Object? extra, bool settle = true}) async {
    tester.view.physicalSize = const Size(800, 1280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: overrides, child: const EmpathosApp()));
    await tester.pump(); // the session arrives
    await tester.pump();
    if (location != '/' || extra != null) router(tester).go(location, extra: extra);
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump();
    }
  }

  GoRouter router(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(EmpathosApp))).read(routerProvider);

  String location(WidgetTester tester) => router(tester).state.matchedLocation;
}

extension _Also<T> on T {
  void also(void Function(T) f) => f(this);
}

/// Waiting-room rings respect "remove animations"; tests turn it on so
/// pumpAndSettle can finish.
void disableAnimations(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

/// The Material button showing [label] (FilledButton.icon and friends are
/// subclasses, so find.widgetWithText can't see them).
Finder button(String label) => find
    .ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton))
    .first;

bool enabled(WidgetTester tester, String label) => tester.widget<ButtonStyleButton>(button(label)).enabled;
