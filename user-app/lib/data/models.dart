import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../features/journal/rich/rich_doc.dart';

/// Firestore Timestamps, DateTimes and ISO strings (from the API) as local time.
DateTime? asDate(Object? v) {
  if (v is Timestamp) return v.toDate();
  if (v is DateTime) return v.toLocal();
  if (v is String) return DateTime.tryParse(v)?.toLocal();
  return null;
}

List<String> _strings(Object? v) => v is List ? v.whereType<String>().toList() : const [];

int? _int(Object? v) => v is num ? v.toInt() : null;

String _str(Object? v) => v is String ? v.trim() : '';

/// The share of booked sessions a therapist kept in the last 90 days
/// (booking policy, section 8). The backend works it out.
class Reliability {
  const Reliability({this.sessions = 0, this.broken = 0, this.score, this.band = 'new'});

  final int sessions;
  final double broken;
  final double? score; // null until there are enough sessions
  final String band; // new | green | orange | red | suspend

  static Reliability fromMap(Object? v) {
    if (v is! Map) return const Reliability();
    return Reliability(
      sessions: _int(v['sessions']) ?? 0,
      broken: (v['broken'] as num?)?.toDouble() ?? 0,
      score: (v['score'] as num?)?.toDouble(),
      band: _str(v['band']).isEmpty ? 'new' : _str(v['band']),
    );
  }

  /// Whole percent, rounded down so 97.9 never reads as 98.
  int? get percent => score?.floor();
}

/// The average and how many 1-star to 5-star reviews there are.
class ReviewSummary {
  const ReviewSummary({this.stars = const [0, 0, 0, 0, 0], this.average});

  final List<int> stars;
  final double? average;

  int get count => stars.fold(0, (a, b) => a + b);

  static ReviewSummary fromMap(Object? v) {
    final stars = v is Map && v['stars'] is List
        ? [for (final n in v['stars'] as List) n is num ? n.toInt() : 0]
        : const <int>[];
    if (stars.length != 5) return const ReviewSummary();
    return ReviewSummary(stars: stars, average: ((v as Map)['average'] as num?)?.toDouble());
  }
}

/// One public review: stars, words and the month. Never who wrote it.
class Review {
  const Review({required this.id, required this.stars, this.text = '', this.month});

  final String id;
  final int stars;
  final String text;
  final DateTime? month;

  factory Review.fromMap(String id, Map<String, dynamic> d) => Review(
        id: id,
        stars: (_int(d['stars']) ?? 0).clamp(0, 5),
        text: _str(d['text']),
        month: DateTime.tryParse('${_str(d['month'])}-01'),
      );
}

/// The version of the booking rules clients and therapists agree to
/// (api/app/booking_rules.py).
const bookingRulesVersion = 2;

/// A Verified therapist's public profile (therapists/{tid}, section 3.12).
/// A therapist's profile photo (therapists/{tid}/public/photo): a JPEG of at
/// most 512 px, readable whenever the profile is public.
class TherapistPhoto {
  const TherapistPhoto(this.version, this.bytes);

  final int version;
  final Uint8List bytes;
}

class Therapist {
  const Therapist({
    required this.id,
    required this.fullName,
    required this.profession,
    this.badge = '',
    this.title = '',
    this.yearsExperience,
    this.about = '',
    this.specialties = const [],
    this.languages = const [],
    this.sessionFee,
    this.city = '',
    this.gender = '',
    this.sessionMinutes = 50,
    this.agreedToRules = false,
    this.pausedUntil,
    this.reliability = const Reliability(),
    this.reviews = const ReviewSummary(),
    this.photoVersion,
  });

  final String id;
  final String fullName;
  final String profession; // psychiatrist | clinical_psychologist
  final String badge;
  final String title;
  final int? yearsExperience;
  final String about;
  final List<String> specialties;
  final List<String> languages;
  final int? sessionFee;
  final String city;
  final String gender; // female | male | unspecified, '' before it was asked
  final int sessionMinutes;
  final bool agreedToRules;
  final DateTime? pausedUntil; // no new bookings until then (year 9999: for good)
  final Reliability reliability;
  final ReviewSummary reviews;

  /// Moves on each time the therapist changes their photo; null: no photo.
  final int? photoVersion;

  factory Therapist.fromMap(String id, Map<String, dynamic> d) {
    final p = (d['profile'] as Map?)?.cast<String, dynamic>() ?? const {};
    final sched = (d['schedule'] as Map?)?.cast<String, dynamic>() ?? const {};
    final rules = (d['bookingRules'] as Map?) ?? const {};
    return Therapist(
      id: id,
      fullName: _str(p['fullName']),
      profession: _str(d['profession']),
      badge: _str(d['badge']),
      title: _str(p['title']),
      yearsExperience: _int(p['yearsExperience']),
      about: _str(p['about']),
      specialties: _strings(p['specialties']),
      languages: _strings(p['languages']),
      sessionFee: _int(p['sessionFee']),
      city: _str(p['city']),
      gender: _str(p['gender']),
      sessionMinutes: _int(sched['sessionMinutes']) ?? 50,
      agreedToRules: rules['version'] == bookingRulesVersion,
      pausedUntil: asDate(d['bookingsPausedUntil']),
      reliability: Reliability.fromMap(d['reliability']),
      reviews: ReviewSummary.fromMap(d['reviews']),
      photoVersion: _int(d['photoVersion']),
    );
  }

  /// Whether a new request can be sent. The backend checks the same things.
  bool takesBookings(DateTime now) =>
      (sessionFee ?? 0) > 0 && agreedToRules && !(pausedUntil?.isAfter(now) ?? false);

  String get professionLabel => switch (profession) {
        'psychiatrist' => 'Psychiatrist',
        'clinical_psychologist' => 'Clinical psychologist',
        _ => title.isNotEmpty ? title : 'Therapist',
      };

  /// "License verified with PMDC" / "Degree verified with HEC". Never says
  /// EmpathOS verified them (section 3.12).
  String get badgeText {
    if (badge.isNotEmpty) return badge;
    return profession == 'psychiatrist' ? 'License verified with PMDC' : 'Degree verified with HEC';
  }

  /// Every word of the query appears somewhere in the profile.
  bool matches(String query) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.isEmpty) return true;
    final hay = [fullName, title, professionLabel, about, city, ...specialties, ...languages].join(' ').toLowerCase();
    return words.every(hay.contains);
  }
}

/// A therapist with an open time close to a session that fell through.
class FreeAround {
  const FreeAround({
    required this.therapistId,
    required this.name,
    required this.title,
    required this.fee,
    required this.slotId,
    required this.start,
  });

  final String therapistId;
  final String name;
  final String title;
  final int fee;
  final String slotId;
  final DateTime start;

  static FreeAround? fromJson(Map<String, dynamic> j) {
    final start = asDate(j['start']);
    if (start == null) return null;
    return FreeAround(
      therapistId: _str(j['therapistId']),
      name: _str(j['name']),
      title: _str(j['title']),
      fee: _int(j['fee']) ?? 0,
      slotId: _str(j['slotId']),
      start: start,
    );
  }
}

/// A bookable time (therapists/{tid}/availability/{slotId}). Slots are
/// public, so they only say whether they're taken, never by whom.
class Slot {
  const Slot({required this.id, required this.start, required this.end, this.booked = false});

  final String id;
  final DateTime start;
  final DateTime end;
  final bool booked;

  static Slot? fromMap(String id, Map<String, dynamic> d) {
    final start = asDate(d['start']), end = asDate(d['end']);
    if (start == null || end == null) return null;
    return Slot(id: id, start: start, end: end, booked: d['booked'] == true);
  }

  /// Times inside an offer or a reschedule: [{slotId, start, end}].
  static List<Slot> listFrom(Object? v) => [
        if (v is List)
          for (final s in v)
            if (s is Map) ?fromMap(_str(s['slotId']), s.cast<String, dynamic>()),
      ];
}

/// Appointment statuses; the backend sets them.
abstract final class ApptStatus {
  static const pending = 'Pending'; // waiting for the therapist
  static const offered = 'Offered'; // the therapist suggested other times
  static const accepted = 'Accepted'; // waiting for payment
  static const confirmed = 'Confirmed'; // paid: the session is booked
  static const ready = 'Ready';
  static const inProgress = 'In progress';
  static const completed = 'Completed';
  static const noShow = 'No-show';
  static const cancelled = 'Cancelled';
  static const rejected = 'Rejected';

  static const booked = {confirmed, ready};
  static const upcoming = {pending, offered, accepted, confirmed, ready, inProgress};
}

/// The one open reschedule of a booked session.
class Change {
  const Change({
    required this.byClient,
    required this.offered,
    required this.slots,
    this.note = '',
    this.replyBy,
    this.percent,
  });

  final bool byClient;

  /// The therapist has put times on the table, so the client decides.
  final bool offered;
  final List<Slot> slots; // the time the client asked for, or the times on offer
  final String note;
  final DateTime? replyBy; // the therapist's deadline for the client's request
  final int? percent; // the refund rate locked when the client asked

  static Change? fromMap(Object? v) {
    if (v is! Map) return null;
    return Change(
      byClient: v['by'] == 'user',
      offered: v['state'] == 'offered',
      slots: Slot.listFrom(v['slots']),
      note: _str(v['note']),
      replyBy: asDate(v['replyBy']),
      percent: _int(v['percent']),
    );
  }
}

/// Where the payment went once the booking ended.
class Money {
  const Money({this.paid = 0, this.refund = 0, this.refundBy});

  final int paid;
  final int refund;
  final DateTime? refundBy;

  static Money? fromMap(Object? v) => v is! Map
      ? null
      : Money(paid: _int(v['paid']) ?? 0, refund: _int(v['refund']) ?? 0, refundBy: asDate(v['refundBy']));
}

/// The session ended before its planned end: the client agreed in the call,
/// had left the call, or the therapist walked out and the client stayed (then
/// the missed time is refunded).
class EarlyEnd {
  const EarlyEnd({required this.state, required this.minutes, this.refund = 0});

  final String state; // agreed | client_left | walked_out (older: settled, not_agreed)
  final int minutes;
  final int refund; // what the client gets back after a walk-out

  bool get refunded => (state == 'walked_out' || state == 'not_agreed') && refund > 0;

  static EarlyEnd? fromMap(Object? v) => v is! Map
      ? null
      : EarlyEnd(state: _str(v['state']), minutes: _int(v['minutes']) ?? 0, refund: _int(v['refund']) ?? 0);
}

/// The therapist asked, during the call, to end the session early. The client
/// answers in the call before [until]; no answer counts as "no".
class EndRequest {
  const EndRequest({required this.state, this.until});

  final String state; // asked | declined | agreed
  final DateTime? until;

  bool open(DateTime now) => state == 'asked' && (until?.isAfter(now) ?? false);

  static EndRequest? fromMap(Object? v) =>
      v is! Map ? null : EndRequest(state: _str(v['state']), until: asDate(v['until']));
}

class Appointment {
  const Appointment({
    required this.id,
    required this.userId,
    required this.therapistId,
    required this.therapistName,
    required this.slotId,
    required this.start,
    required this.end,
    required this.status,
    this.fee = 0,
    this.note = '',
    this.replyBy,
    this.payBy,
    this.bookedAt,
    this.offer = const [],
    this.offerNote = '',
    this.change,
    this.lockedPercent,
    this.lockedUntil,
    this.previousStart,
    this.movedBy = '',
    this.money,
    this.rating,
    this.rejectMessage = '',
    this.moveRejectMessage = '',
    this.closedReason = '',
    this.cancelledBy = '',
    this.cancelReason = '',
    this.noShowBy = '',
    this.earlyEnd,
    this.endRequest,
    this.joinAnytime = false,
  });

  final String id;
  final String userId;
  final String therapistId;
  final String therapistName;
  final String slotId;
  final DateTime start;
  final DateTime end;
  final String status;
  final int fee; // fixed when the request was sent
  final String note;
  final DateTime? replyBy;
  final DateTime? payBy;
  final DateTime? bookedAt; // when it was paid, or requested while it isn't
  final List<Slot> offer; // other times offered instead of the requested one
  final String offerNote;
  final Change? change;
  final int? lockedPercent; // after the therapist couldn't move it: this rate until [lockedUntil]
  final DateTime? lockedUntil;
  final DateTime? previousStart;
  final String movedBy; // user | therapist
  final Money? money;
  final int? rating;
  final String rejectMessage;

  /// Why the therapist declined the client's reschedule request (the booking stays).
  final String moveRejectMessage;
  final String closedReason;
  final String cancelledBy; // user | therapist | system
  final String cancelReason;
  final String noShowBy; // user | therapist | both | unknown
  final EarlyEnd? earlyEnd;
  final EndRequest? endRequest;

  /// A demo booking: it can be joined whenever the client likes (the backend agrees).
  final bool joinAnytime;

  static Appointment? fromMap(String id, Map<String, dynamic> d) {
    final start = asDate(d['start']), end = asDate(d['end']);
    if (start == null || end == null) return null;
    final offer = d['offer'], lock = d['lockedRefund'];
    return Appointment(
      id: id,
      userId: _str(d['userId']),
      therapistId: _str(d['therapistId']),
      therapistName: _str(d['therapistName']).isEmpty ? 'Your therapist' : _str(d['therapistName']),
      slotId: _str(d['slotId']),
      start: start,
      end: end,
      status: _str(d['status']),
      fee: _int(d['fee']) ?? 0,
      note: _str(d['note']),
      replyBy: asDate(d['replyBy']),
      payBy: asDate(d['payBy']),
      bookedAt: asDate(d['paidAt']) ?? asDate(d['createdAt']),
      offer: offer is Map ? Slot.listFrom(offer['slots']) : const [],
      offerNote: offer is Map ? _str(offer['note']) : '',
      change: Change.fromMap(d['change']),
      lockedPercent: lock is Map ? _int(lock['percent']) : null,
      lockedUntil: lock is Map ? asDate(lock['until']) : null,
      previousStart: asDate(d['previousStart']),
      movedBy: _str(d['movedBy']),
      money: Money.fromMap(d['money']),
      rating: _int(d['rating']),
      rejectMessage: _str(d['rejectMessage']),
      moveRejectMessage: _str(d['moveRejectMessage']),
      closedReason: _str(d['closedReason']),
      cancelledBy: _str(d['cancelledBy']),
      cancelReason: _str(d['cancelReason']),
      noShowBy: _str(d['noShowBy']),
      earlyEnd: EarlyEnd.fromMap(d['earlyEnd']),
      endRequest: EndRequest.fromMap(d['endRequest']),
      joinAnytime: d['joinAnytime'] == true,
    );
  }

  int get minutes => end.difference(start).inMinutes;
  bool get isUpcoming => ApptStatus.upcoming.contains(status);

  /// Paid for, and not started yet.
  bool isBooked(DateTime now) => ApptStatus.booked.contains(status) && now.isBefore(start);

  /// After the therapist couldn't reschedule, the client can still cancel at
  /// the rate from when they asked (policy section 5).
  bool hasLockedRate(DateTime now) => lockedPercent != null && (lockedUntil?.isAfter(now) ?? false);

  /// The client has something to decide or pay.
  bool needsClient(DateTime now) =>
      status == ApptStatus.offered ||
      status == ApptStatus.accepted ||
      (isBooked(now) && ((change?.offered ?? false) || hasLockedRate(now)));

  bool get canRate => status == ApptStatus.completed && rating == null;
}

/// How the refund changes over time ("Why this amount?").
class RefundStep {
  const RefundStep({required this.until, required this.percent, required this.refund});

  final DateTime until;
  final int percent;
  final int refund;
}

/// What cancelling or rescheduling would do right now (GET /appointments/{id}/options).
/// The app never works these out itself.
class ChangeOptions {
  const ChangeOptions({
    this.canCancel = false,
    this.canReschedule = false,
    this.rescheduleBlocked = '',
    this.refund = 0,
    this.percent = 0,
    this.why = '',
    this.timeline = const [],
  });

  final bool canCancel;
  final bool canReschedule;
  final String rescheduleBlocked;
  final int refund;
  final int percent;
  final String why; // over_24h | 24h_to_2h | under_2h | grace | locked | capped | therapist_asked
  final List<RefundStep> timeline;

  factory ChangeOptions.fromJson(Map<String, dynamic> j) => ChangeOptions(
        canCancel: j['canCancel'] == true,
        canReschedule: j['canReschedule'] == true,
        rescheduleBlocked: _str(j['rescheduleBlocked']),
        refund: _int(j['refund']) ?? 0,
        percent: _int(j['percent']) ?? 0,
        why: _str(j['why']),
        timeline: [
          if (j['timeline'] is List)
            for (final s in j['timeline'] as List)
              if (s is Map && asDate(s['until']) != null)
                RefundStep(until: asDate(s['until'])!, percent: _int(s['percent']) ?? 0, refund: _int(s['refund']) ?? 0),
        ],
      );
}

enum JoinKind { none, tooEarly, open, rejoin }

/// Whether the client can join the video call now (section 3.15 step 2).
class JoinState {
  const JoinState(this.kind, [this.opensAt]);

  final JoinKind kind;
  final DateTime? opensAt;

  bool get canJoin => kind == JoinKind.open || kind == JoinKind.rejoin;
  bool get shown => kind != JoinKind.none;
}

JoinState joinStateFor(Appointment a, DateTime now, {int windowMin = 10}) {
  if (a.status == ApptStatus.inProgress) return const JoinState(JoinKind.rejoin);
  if (ApptStatus.booked.contains(a.status)) {
    final opens = a.start.subtract(Duration(minutes: windowMin));
    return now.isBefore(opens) && !a.joinAnytime ? JoinState(JoinKind.tooEarly, opens) : JoinState(JoinKind.open, opens);
  }
  return const JoinState(JoinKind.none);
}

/// What the backend returns from POST /appointments/{id}/join.
class JoinInfo {
  const JoinInfo({
    required this.url,
    required this.token,
    required this.identity,
    required this.otherIdentity,
    required this.otherName,
    required this.status,
  });

  final String url;
  final String token;
  final String identity;
  final String otherIdentity;
  final String otherName;
  final String status;

  factory JoinInfo.fromJson(Map<String, dynamic> j) => JoinInfo(
        url: _str(j['url']),
        token: _str(j['token']),
        identity: _str(j['identity']),
        otherIdentity: _str(j['otherIdentity']),
        otherName: _str(j['otherName']).isEmpty ? 'Your therapist' : _str(j['otherName']),
        status: _str(j['status']),
      );
}

/// An in-app notification (notifications/{id}); the backend writes them.
class AppNotification {
  const AppNotification({required this.id, required this.type, this.payload = const {}, this.createdAt, this.readAt});

  final String id;
  final String type;
  final Map<String, dynamic> payload;
  final DateTime? createdAt;
  final DateTime? readAt;

  factory AppNotification.fromMap(String id, Map<String, dynamic> d) => AppNotification(
        id: id,
        type: _str(d['type']),
        payload: (d['payload'] as Map?)?.cast<String, dynamic>() ?? const {},
        createdAt: asDate(d['createdAt']),
        readAt: asDate(d['readAt']),
      );

  bool get unread => readAt == null;
  String? get appointmentId => payload['appointmentId'] as String?;
}

/// The signed-in person, with the role claim the backend set.
class AppUser {
  const AppUser({required this.uid, required this.email, required this.role, this.displayName = ''});

  final String uid;
  final String email;
  final String role; // user | therapist | admin | '' (setup not finished)
  final String displayName;

  bool get isClient => role == 'user';
}

// ---------------------------------------------------------------- journal
/// Topics Gemini found in an entry (section 3.9): stressors and life events,
/// made from one version of the text. The backend writes them.
class JournalTopics {
  const JournalTopics({this.stressors = const [], this.events = const [], this.version = 1});

  final List<String> stressors;
  final List<String> events;
  final int version;

  static JournalTopics? fromMap(Object? v) {
    if (v is! Map) return null;
    return JournalTopics(
      stressors: _strings(v['stressors']),
      events: _strings(v['events']),
      version: _int(v['version']) ?? 1,
    );
  }

  List<String> get all => [...stressors, ...events];
  bool get isEmpty => stressors.isEmpty && events.isEmpty;
}

/// A photo on a journal entry: a small thumbnail kept on the entry (for the
/// list), the photo itself in users/{uid}/journals/{jid}/photos/{id}.
class JournalPhotoRef {
  const JournalPhotoRef({required this.id, this.thumb, this.width = 0, this.height = 0});

  final String id;
  final Uint8List? thumb;
  final int width;
  final int height;

  static JournalPhotoRef? fromMap(Object? v) {
    if (v is! Map || v['id'] is! String) return null;
    final t = v['thumb'];
    return JournalPhotoRef(
      id: v['id'] as String,
      thumb: t is Blob ? t.bytes : (t is Uint8List ? t : null),
      width: _int(v['w']) ?? 0,
      height: _int(v['h']) ?? 0,
    );
  }

  Map<String, dynamic> toMap() => {'id': id, 'thumb': thumb == null ? null : Blob(thumb!), 'w': width, 'h': height};
}

/// A journal entry (users/{uid}/journals/{jid}, Journal spec). The id is made on
/// the phone, so an entry saved offline uploads once however often it's retried.
class JournalEntry {
  const JournalEntry({
    required this.id,
    required this.text,
    required this.createdAt,
    this.title = '',
    this.body,
    this.editedAt,
    this.version = 1,
    this.analysisStatus = '',
    this.topics,
    this.pendingUpload = false,
    this.source = 'text',
    this.bookmarked = false,
    this.photos = const [],
  });

  final String id;
  final String title;

  /// Plain text, with list markers: for search, word counts and topics.
  final String text;

  /// The formatted text (null for an entry with no formatting).
  final RichDoc? body;
  final DateTime createdAt;
  final DateTime? editedAt;
  final int version;
  final String analysisStatus; // pending | done | failed | skipped | '' (never analysed)
  final JournalTopics? topics;

  /// 'text' (written) or 'voice' (spoken, then checked by the client).
  final String source;
  bool get spoken => source == 'voice';

  final bool bookmarked;

  /// Up to [maxPhotos], in the order they were added.
  final List<JournalPhotoRef> photos;
  bool get hasPhotos => photos.isNotEmpty;

  /// Saved on this phone, not yet on the server (written offline).
  final bool pendingUpload;

  static const maxTitle = 120;
  static const maxText = 20000;
  static const maxPhotos = 5;

  static JournalEntry fromMap(String id, Map<String, dynamic> d, {bool pendingUpload = false}) => JournalEntry(
        id: id,
        title: _str(d['title']),
        text: d['text'] is String ? d['text'] as String : '',
        body: RichDoc.decode(d['body']),
        createdAt: asDate(d['createdAt']) ?? DateTime.now(),
        editedAt: asDate(d['editedAt']),
        version: _int(d['version']) ?? 1,
        analysisStatus: _str(d['analysisStatus']),
        topics: JournalTopics.fromMap(d['topics']),
        pendingUpload: pendingUpload,
        source: d['source'] == 'voice' ? 'voice' : 'text',
        bookmarked: d['bookmarked'] == true,
        photos: [
          for (final p in (d['photos'] is List ? d['photos'] as List : const []))
            ?JournalPhotoRef.fromMap(p),
        ],
      );

  /// The formatted text, or the plain text as paragraphs and lists.
  RichDoc get doc => body ?? RichDoc.plain(text);

  /// The title, or the first words.
  String get displayTitle {
    if (title.isNotEmpty) return title;
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty && w != '•' && w != '–').toList();
    if (words.isEmpty) return hasPhotos ? 'Photos' : 'Untitled entry';
    return words.take(6).join(' ') + (words.length > 6 ? '…' : '');
  }

  String get excerpt => text
      .split('\n')
      .map((l) => l.substring(lineKind(l).$2).trim())
      .where((l) => l.isNotEmpty)
      .join(' ');

  int get words => countWords('$title\n$text');

  /// Topics made from the text as it is now.
  bool get topicsCurrent => topics != null && topics!.version == version;

  /// Topics made from an earlier version of the text (FR7.6).
  bool get topicsOutdated => topics != null && topics!.version < version;

  bool get findingTopics => analysisStatus == 'pending';

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    return q.isEmpty || title.toLowerCase().contains(q) || text.toLowerCase().contains(q);
  }
}

/// The journal lock (users/{uid}/private/journalLock): a 4–6 digit PIN, kept
/// only as a salted PBKDF2 hash. A lock that was reset by email has no hash
/// and `resetAt` set, so the app can say so once.
class JournalLock {
  const JournalLock({this.salt, this.hash, this.iterations = 0, this.digits = 0, this.resetAt});

  final String? salt;
  final String? hash;
  final int iterations;
  final int digits;
  final DateTime? resetAt;

  bool get on => hash != null && salt != null && iterations > 0;
  bool get wasReset => !on && resetAt != null;

  static JournalLock? fromMap(Map<String, dynamic>? d) {
    if (d == null) return null;
    return JournalLock(
      salt: d['salt'] is String ? d['salt'] as String : null,
      hash: d['hash'] is String ? d['hash'] as String : null,
      iterations: _int(d['iterations']) ?? 0,
      digits: _int(d['digits']) ?? 0,
      resetAt: asDate(d['resetAt']),
    );
  }
}

/// One item shared with one therapist (shares/{uid}_{tid}_{type}_{ref}, section
/// 3.13). Shares are never deleted: stopping sets revokedAt.
class JournalShare {
  const JournalShare({
    required this.id,
    required this.therapistId,
    required this.itemType,
    required this.itemRef,
    this.sharedAt,
    this.revokedAt,
  });

  final String id;
  final String therapistId;
  final String itemType;
  final String itemRef;
  final DateTime? sharedAt;
  final DateTime? revokedAt;

  static String idFor(String uid, String therapistId, String jid) => '${uid}_${therapistId}_journal_$jid';

  factory JournalShare.fromMap(String id, Map<String, dynamic> d) => JournalShare(
        id: id,
        therapistId: _str(d['therapistId']),
        itemType: _str(d['itemType']),
        itemRef: _str(d['itemRef']),
        sharedAt: asDate(d['sharedAt']),
        revokedAt: asDate(d['revokedAt']),
      );

  bool get active => revokedAt == null;
}

/// A therapist the client can share with: one who accepted them at least once.
class ShareTarget {
  const ShareTarget(this.id, this.name);

  final String id;
  final String name;

  @override
  bool operator ==(Object other) => other is ShareTarget && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}
