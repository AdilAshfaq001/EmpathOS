import 'dart:async';
import 'dart:io';

import 'package:empathos_app/app.dart';
import 'package:empathos_app/data/api.dart';
import 'package:empathos_app/data/appointments_repo.dart';
import 'package:empathos_app/data/auth_repo.dart';
import 'package:empathos_app/data/consents_repo.dart';
import 'package:empathos_app/data/journal_files.dart';
import 'package:empathos_app/data/journal_lock_repo.dart';
import 'package:empathos_app/data/journal_photos.dart';
import 'package:empathos_app/data/journal_repo.dart';
import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/data/notifications_repo.dart';
import 'package:empathos_app/data/photo_picker.dart';
import 'package:empathos_app/data/therapists_repo.dart';
import 'package:empathos_app/features/journal/rich/rich_doc.dart';
import 'package:empathos_app/features/call/call_session.dart';
import 'package:empathos_app/features/call/media.dart';
import 'package:empathos_app/router.dart';
import 'package:empathos_app/speech/speech_engine.dart';
import 'package:empathos_app/speech/transcript.dart';
import 'package:empathos_app/state/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  gender: 'female',
  agreedToRules: true,
  reliability: Reliability(sessions: 40, broken: 0.5, score: 98.8, band: 'green'),
  reviews: ReviewSummary(stars: [0, 0, 1, 1, 4], average: 4.5),
);

const sara = Therapist(
  id: 't2',
  fullName: 'Sara Malik',
  profession: 'clinical_psychologist',
  badge: 'Degree verified with HEC',
  yearsExperience: 5,
  specialties: ['Anxiety', 'Trauma'],
  languages: ['English'],
  gender: 'unspecified',
  sessionFee: 2500,
  agreedToRules: true,
);

const bilal = Therapist(
  id: 't3',
  fullName: 'Bilal Ahmed',
  profession: 'clinical_psychologist',
  specialties: ['Sleep'],
  languages: ['Urdu'],
  gender: 'male',
  city: 'Karachi', // no fee and hasn't agreed to the rules: listed, not bookable
);

Slot slot(String id, DateTime start, {int minutes = 50, bool booked = false}) =>
    Slot(id: id, start: start, end: start.add(Duration(minutes: minutes)), booked: booked);

Appointment appt(
  String id, {
  required DateTime start,
  String status = ApptStatus.confirmed,
  String therapistId = 't1',
  String therapistName = 'Dr. Ayesha Khan',
  String userId = 'u1',
  int minutes = 50,
  int fee = 3000,
  int? rating,
  String note = '',
  DateTime? replyBy,
  DateTime? payBy,
  DateTime? bookedAt,
  List<Slot> offer = const [],
  String offerNote = '',
  Change? change,
  int? lockedPercent,
  DateTime? lockedUntil,
  DateTime? previousStart,
  String movedBy = '',
  Money? money,
  String rejectMessage = '',
  String moveRejectMessage = '',
  String closedReason = '',
  String cancelledBy = '',
  String cancelReason = '',
  String noShowBy = '',
  EarlyEnd? earlyEnd,
  EndRequest? endRequest,
  bool joinAnytime = false,
}) => Appointment(
  joinAnytime: joinAnytime,
  id: id,
  userId: userId,
  therapistId: therapistId,
  therapistName: therapistName,
  slotId: 'slot-$id',
  start: start,
  end: start.add(Duration(minutes: minutes)),
  status: status,
  fee: fee,
  note: note,
  replyBy: replyBy,
  payBy: payBy,
  bookedAt: bookedAt,
  offer: offer,
  offerNote: offerNote,
  change: change,
  lockedPercent: lockedPercent,
  lockedUntil: lockedUntil,
  previousStart: previousStart,
  movedBy: movedBy,
  money: money,
  rating: rating,
  rejectMessage: rejectMessage,
  moveRejectMessage: moveRejectMessage,
  closedReason: closedReason,
  cancelledBy: cancelledBy,
  cancelReason: cancelReason,
  noShowBy: noShowBy,
  earlyEnd: earlyEnd,
  endRequest: endRequest,
);

/// The same booking in another state. Offers, an open reschedule and the money
/// are only carried over when given.
Appointment copy(
  Appointment a, {
  String? status,
  DateTime? start,
  int? rating,
  DateTime? payBy,
  Change? change,
  Money? money,
  String? closedReason,
  String? cancelledBy,
  EarlyEnd? earlyEnd,
  EndRequest? endRequest,
}) => appt(
  a.id,
  start: start ?? a.start,
  status: status ?? a.status,
  therapistId: a.therapistId,
  therapistName: a.therapistName,
  userId: a.userId,
  minutes: a.minutes,
  fee: a.fee,
  note: a.note,
  rating: rating ?? a.rating,
  replyBy: a.replyBy,
  payBy: payBy ?? a.payBy,
  change: change,
  money: money,
  rejectMessage: a.rejectMessage,
  moveRejectMessage: a.moveRejectMessage,
  closedReason: closedReason ?? a.closedReason,
  cancelledBy: cancelledBy ?? a.cancelledBy,
  cancelReason: a.cancelReason,
  noShowBy: a.noShowBy,
  earlyEnd: earlyEnd ?? a.earlyEnd,
  endRequest: endRequest ?? a.endRequest,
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
  Stream<Therapist?> watchOne(String tid) => _therapists.stream.map((all) => all.where((t) => t.id == tid).firstOrNull);

  @override
  Stream<List<Slot>> watchSlots(String tid) => _of(tid).stream;

  @override
  Stream<Slot?> watchNextFree(String tid) => watchSlots(tid).map((all) => all.where((s) => !s.booked).firstOrNull);

  List<Review> reviews = const [];

  @override
  Stream<List<Review>> watchReviews(String tid) => Stream.value(reviews);

  /// Photos by therapist id; [photoReads] counts the downloads.
  final photos = <String, TherapistPhoto>{};
  int photoReads = 0;

  @override
  Future<TherapistPhoto?> photo(String tid) async {
    photoReads++;
    return photos[tid];
  }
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
  Future<String> book({required String therapistId, required String slotId, String note = ''}) async {
    calls.add('book $slotId');
    _maybeFail();
    booked = {'therapistId': therapistId, 'slotId': slotId, 'note': note};
    put(
      appt(
        'a-new',
        start: slotStarts[slotId] ?? testNow.add(const Duration(days: 1)),
        status: ApptStatus.pending,
        replyBy: testNow.add(const Duration(hours: 24)),
        therapistId: therapistId,
        note: note,
      ),
    );
    return 'a-new';
  }

  Slot? _choice(Appointment a, String slotId) =>
      [...a.offer, ...?a.change?.slots].where((s) => s.id == slotId).firstOrNull;

  @override
  Future<void> pick(String aid, String slotId) async {
    calls.add('pick $aid $slotId');
    _maybeFail();
    final a = this[aid]!, s = _choice(a, slotId)!;
    put(
      a.status == ApptStatus.offered
          ? copy(a, status: ApptStatus.accepted, start: s.start, payBy: testNow.add(const Duration(hours: 12)))
          : copy(a, start: s.start),
    );
  }

  @override
  Future<void> declineOffer(String aid) async {
    calls.add('decline $aid');
    _maybeFail();
    final a = this[aid]!;
    if (a.status == ApptStatus.offered) {
      put(copy(a, status: ApptStatus.cancelled, closedReason: 'none_fit', cancelledBy: 'user'));
    } else if (a.change!.byClient) {
      put(copy(a));
    } else {
      put(copy(
        a,
        status: ApptStatus.cancelled,
        closedReason: 'move_declined',
        cancelledBy: 'therapist',
        money: Money(paid: a.fee, refund: a.fee),
      ));
    }
  }

  @override
  Future<void> pay(String aid, int amount) async {
    calls.add('pay $aid $amount');
    _maybeFail();
    put(copy(this[aid]!, status: ApptStatus.confirmed));
  }

  @override
  Future<void> reschedule(String aid, String slotId, {required int percent}) async {
    calls.add('reschedule $aid $slotId $percent%');
    _maybeFail();
    put(
      copy(
        this[aid]!,
        change: Change(
          byClient: true,
          offered: false,
          slots: [slot(slotId, slotStarts[slotId] ?? testNow.add(const Duration(days: 3)))],
          replyBy: testNow.add(const Duration(hours: 12)),
          percent: percent,
        ),
      ),
    );
  }

  @override
  Future<void> withdraw(String aid) async {
    calls.add('withdraw $aid');
    _maybeFail();
    final a = this[aid]!;
    put(
      a.change == null
          ? copy(a, status: ApptStatus.cancelled, closedReason: 'withdrawn', cancelledBy: 'user')
          : copy(a),
    );
  }

  /// What the backend says cancelling or rescheduling would do. The last one repeats.
  List<ChangeOptions> nextOptions = const [ChangeOptions(canCancel: true, canReschedule: true, refund: 3000, percent: 100, why: 'over_24h')];

  @override
  Future<ChangeOptions> options(String aid) async {
    _maybeFail();
    final o = nextOptions.first;
    if (nextOptions.length > 1) nextOptions = nextOptions.sublist(1);
    return o;
  }

  @override
  Future<void> cancel(String aid, {required int refund}) async {
    calls.add('cancel $aid $refund');
    _maybeFail();
    final a = this[aid]!;
    put(copy(
      a,
      status: ApptStatus.cancelled,
      closedReason: 'cancelled',
      cancelledBy: 'user',
      money: Money(paid: a.fee, refund: refund, refundBy: DateTime(2026, 12, 10)),
    ));
  }

  List<FreeAround> free = const [];

  @override
  Future<List<FreeAround>> freeAround(DateTime at, {String exclude = ''}) async =>
      free.where((t) => t.therapistId != exclude).toList();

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
  Future<void> rate(String aid, int stars, {String text = ''}) async {
    calls.add('rate $aid $stars${text.isEmpty ? '' : ' "$text"'}');
    _maybeFail();
    final a = this[aid];
    if (a != null) put(copy(a, rating: stars));
  }

  @override
  Future<void> answerEndRequest(String aid, {required bool agreed}) async {
    calls.add('end-answer $aid $agreed');
    _maybeFail();
    final a = this[aid]!;
    put(copy(
      a,
      status: agreed ? ApptStatus.completed : null,
      endRequest: EndRequest(state: agreed ? 'agreed' : 'declined', until: a.endRequest?.until),
    ));
  }
}

class FakeConsents implements ConsentsRepository {
  FakeConsents(
    Iterable<String> acceptedFor, {
    bool journalNotice = true,
    bool promptsNotice = false,
    bool usedVoice = false,
    bool bookingRules = true,
  }) : accepted = {...acceptedFor},
       bookingRules = Live(bookingRules),
       journalNotice = Live(journalNotice),
       promptsNotice = Live(promptsNotice),
       usedVoice = Live(usedVoice);

  /// Whether "I understand" was ticked on how booking works.
  final Live<bool> bookingRules;

  @override
  Stream<bool> watchBookingRules(String uid) => bookingRules.stream;

  @override
  Future<void> acceptBookingRules(String uid) async => bookingRules.value = true;

  /// Whether the journal privacy notice was read.
  final Live<bool> journalNotice;

  @override
  Stream<bool> watchJournalNotice(String uid) => journalNotice.stream;

  @override
  Future<void> acceptJournalNotice(String uid) async => journalNotice.value = true;

  /// Whether the Generate prompt notice was accepted.
  final Live<bool> promptsNotice;

  @override
  Stream<bool> watchPromptsNotice(String uid) => promptsNotice.stream;

  @override
  Future<void> acceptPromptsNotice(String uid) async => promptsNotice.value = true;

  /// Whether the client has spoken an entry before.
  final Live<bool> usedVoice;

  @override
  Stream<bool> watchUsedVoice(String uid) => usedVoice.stream;

  @override
  Future<void> markUsedVoice(String uid) async => usedVoice.value = true;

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
  FakeJournal(List<JournalEntry> entries, List<JournalShare> shares) : entries = Live(entries), shares = Live(shares);

  final Live<List<JournalEntry>> entries;
  final Live<List<JournalShare>> shares;
  bool offline = false;
  var _n = 0;
  var _p = 0;
  final calls = <String>[];

  /// Full-size photos by id.
  final photos = <String, Uint8List>{};

  /// What Generate prompt answers (an exception to throw, or the questions).
  Object promptAnswer = const ['What made the walk feel good?', 'Who else was there?'];
  final promptRequests = <({String title, String text, int photos})>[];

  /// The "seemed to help" note (null: nothing stood out).
  HelpedNote? helped;

  JournalEntry? entry(String id) => entries.value.where((e) => e.id == id).firstOrNull;

  /// The server took every waiting write.
  void reconnect() {
    offline = false;
    entries.value = [for (final e in entries.value) copyEntry(e, pendingUpload: false)];
  }

  static JournalEntry copyEntry(
    JournalEntry e, {
    String? title,
    String? text,
    Object? body = _keep,
    DateTime? editedAt,
    int? version,
    String? status,
    bool? pendingUpload,
    bool? bookmarked,
    List<JournalPhotoRef>? photos,
  }) => JournalEntry(
    id: e.id,
    title: title ?? e.title,
    text: text ?? e.text,
    body: identical(body, _keep) ? e.body : body as RichDoc?,
    createdAt: e.createdAt,
    editedAt: editedAt ?? e.editedAt,
    version: version ?? e.version,
    analysisStatus: status ?? e.analysisStatus,
    topics: e.topics,
    pendingUpload: pendingUpload ?? e.pendingUpload,
    source: e.source,
    bookmarked: bookmarked ?? e.bookmarked,
    photos: photos ?? e.photos,
  );

  static const _keep = Object();

  @override
  Stream<List<JournalEntry>> watchEntries(String uid) => entries.stream;

  @override
  Stream<List<JournalShare>> watchShares(String uid) => shares.stream;

  @override
  String newId(String uid) => 'new${++_n}';

  @override
  String newPhotoId(String uid) => 'photo${++_p}';

  JournalPhotoRef _ref(PreparedPhoto p) {
    photos[p.id] = p.bytes;
    return JournalPhotoRef(id: p.id, thumb: p.thumb, width: p.width, height: p.height);
  }

  @override
  Future<void> create(
    String uid,
    String id, {
    required String title,
    required RichDoc doc,
    required DateTime at,
    String source = 'text',
    List<PreparedPhoto> photos = const [],
  }) async {
    calls.add('create $id');
    final f = FirestoreJournalRepository.textFields(title, doc);
    final e = JournalEntry(
      id: id,
      title: f['title'] as String,
      text: f['text'] as String,
      body: RichDoc.decode(f['body']),
      createdAt: at,
      analysisStatus: 'pending',
      pendingUpload: offline,
      source: source,
      photos: [for (final p in photos.take(JournalEntry.maxPhotos)) _ref(p)],
    );
    entries.value = [e, ...entries.value.where((x) => x.id != id)]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  @override
  Future<void> edit(
    String uid,
    JournalEntry entry, {
    required String title,
    required RichDoc doc,
    required DateTime at,
    List<PreparedPhoto> addPhotos = const [],
    Set<String> removePhotos = const {},
  }) async {
    calls.add('edit ${entry.id}');
    final f = FirestoreJournalRepository.textFields(title, doc);
    final kept = entry.photos.where((p) => !removePhotos.contains(p.id)).toList();
    entries.value = [
      for (final e in entries.value)
        e.id == entry.id
            ? copyEntry(
                e,
                title: f['title'] as String,
                text: f['text'] as String,
                body: RichDoc.decode(f['body']),
                editedAt: at,
                version: e.version + 1,
                status: 'pending',
                pendingUpload: offline,
                photos: [...kept, ...addPhotos.take(JournalEntry.maxPhotos - kept.length).map(_ref)],
              )
            : e,
    ];
  }

  @override
  Future<void> setBookmarked(String uid, String id, bool on) async {
    calls.add('bookmark $id $on');
    entries.value = [for (final e in entries.value) e.id == id ? copyEntry(e, bookmarked: on) : e];
  }

  @override
  Future<void> delete(String uid, JournalEntry entry, {Iterable<JournalShare> activeShares = const []}) async {
    for (final s in activeShares) {
      await stopSharing(s);
    }
    calls.add('delete ${entry.id}');
    entries.value = entries.value.where((e) => e.id != entry.id).toList();
  }

  @override
  Future<Uint8List?> photo(String uid, String jid, String photoId) async => photos[photoId];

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
                revokedAt: testNow,
              )
            : s,
    ];
  }

  @override
  Future<PromptResult> prompts({required String title, required String text, List<Uint8List> photos = const []}) async {
    promptRequests.add((title: title, text: text, photos: photos.length));
    final a = promptAnswer;
    if (a is List<String>) return PromptResult(a);
    throw a;
  }

  @override
  Future<HelpedNote?> helpedNote(DateTime weekStart) async => helped;
}

/// The journal lock in memory. PINs are kept as plain text here; the real
/// repository's hashing is tested on its own.
class FakeJournalLock implements JournalLockRepository {
  FakeJournalLock([String? pin]) : lock = Live(pin == null ? null : _lockFor(pin));

  final Live<JournalLock?> lock;
  final resets = <String>[];
  Object? resetError;

  String? get pin => lock.value?.on == true ? lock.value!.hash : null;

  static JournalLock _lockFor(String pin) => JournalLock(salt: 's', hash: pin, iterations: 1, digits: pin.length);

  /// The emailed link was opened: the PIN is gone, and the app says so once.
  void resetByEmail() => lock.value = JournalLock(resetAt: testNow);

  @override
  Stream<JournalLock?> watch(String uid) => lock.stream;

  @override
  Future<void> setPin(String uid, String pin) async => lock.value = _lockFor(pin);

  @override
  Future<void> turnOff(String uid) async => lock.value = null;

  @override
  Future<bool> check(JournalLock lock, String pin) async => lock.hash == pin;

  @override
  Future<void> sendReset(String uid) async {
    if (resetError != null) throw resetError!;
    resets.add(uid);
  }
}

/// Photos "picked" in tests: whatever is queued.
class FakePhotoPicker implements PhotoPicker {
  final gallery = <Uint8List>[];
  Uint8List? camera;
  final calls = <String>[];

  @override
  Future<List<Uint8List>> fromGallery(int limit) async {
    calls.add('gallery $limit');
    final out = gallery.take(limit).toList();
    gallery.clear();
    return out;
  }

  @override
  Future<Uint8List?> fromCamera(BuildContext context) async {
    calls.add('camera');
    final c = camera;
    camera = null;
    return c;
  }
}

/// Exports kept in memory.
class FakeJournalFiles implements JournalFiles {
  final saved = <String, List<ExportFile>>{};
  final shared = <String, List<ExportFile>>{};

  /// False when the person closes the folder picker without choosing.
  bool picks = true;

  @override
  Future<String?> saveFolder(String folder, List<ExportFile> files) async {
    if (!picks) return null;
    saved[folder] = files;
    return 'Download/$folder';
  }

  @override
  Future<void> share(String folder, List<ExportFile> files) async => shared[folder] = files;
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
    if (heard.partial.isNotEmpty) say(heard.partial);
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
    bool promptsNotice = false,
    bool usedVoice = false,
    bool bookingRules = true,
    String? journalPin,
    this.speechAvailable = true,
    List<JournalEntry> journal = const [],
    List<JournalShare> shares = const [],
    bool camera = true,
    bool microphone = true,
    this.onCallStart,
    this.size = const Size(800, 1280),
  }) : auth = FakeAuth(user),
       therapistsRepo = FakeTherapists(therapists, slots),
       appointmentsRepo = FakeAppointments(appointments),
       consents = FakeConsents(
         noticeAcceptedFor,
         journalNotice: journalNotice,
         promptsNotice: promptsNotice,
         usedVoice: usedVoice,
         bookingRules: bookingRules,
       ),
       journalRepo = FakeJournal(journal, shares),
       journalLock = FakeJournalLock(journalPin),
       notificationsRepo = FakeNotifications(notifications),
       media = FakeMediaGateway(camera: camera, microphone: microphone);

  /// Tablet-sized unless a test asks for a phone.
  final Size size;

  final FakeAuth auth;
  final FakeTherapists therapistsRepo;
  final FakeAppointments appointmentsRepo;
  final FakeConsents consents;
  final FakeJournal journalRepo;
  final FakeJournalLock journalLock;
  final photoPicker = FakePhotoPicker();
  final files = FakeJournalFiles();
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
    journalLockRepoProvider.overrideWithValue(journalLock),
    photoPickerProvider.overrideWithValue(photoPicker),
    journalFilesProvider.overrideWithValue(files),
    notificationsRepoProvider.overrideWithValue(notificationsRepo),
    mediaGatewayProvider.overrideWithValue(media),
    mediaPreviewFactoryProvider.overrideWithValue(() => FakeMediaPreview()..also(previews.add)),
    callSessionFactoryProvider.overrideWithValue((_) => FakeCallSession(onStart: onCallStart)..also(sessions.add)),
    speechEngineProvider.overrideWithValue(speech),
    clockProvider.overrideWithValue(() => testNow),
    nowProvider.overrideWith((ref) => Stream.value(testNow)),
  ];

  /// Starts the app and opens [location].
  Future<void> open(WidgetTester tester, String location, {Object? extra, bool settle = true}) async {
    tester.view.physicalSize = size;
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

/// Tests draw every letter as a square, about twice as wide as real text. For
/// checks that a screen fits a phone, load the fonts the app really uses.
Future<void> loadRealFonts() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  Future<ByteData> file(String name) async => ByteData.sublistView(await File('$dir/$name').readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final w in ['Regular', 'Medium', 'Bold', 'Black']) {
    roboto.addFont(file('Roboto-$w.ttf'));
  }
  await roboto.load();
  final nunito = FontLoader('Nunito');
  for (final w in ['Regular', 'SemiBold', 'Bold', 'ExtraBold']) {
    nunito.addFont(File('assets/fonts/Nunito-$w.ttf').readAsBytes().then(ByteData.sublistView));
  }
  await nunito.load();
  await (FontLoader('MaterialIcons')..addFont(file('MaterialIcons-Regular.otf'))).load();
}

/// Waiting-room rings respect "remove animations"; tests turn it on so
/// pumpAndSettle can finish.
void disableAnimations(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

/// The Material button showing [label] (FilledButton.icon and friends are
/// subclasses, so find.widgetWithText can't see them).
Finder button(String label) =>
    find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first;

bool enabled(WidgetTester tester, String label) => tester.widget<ButtonStyleButton>(button(label)).enabled;
