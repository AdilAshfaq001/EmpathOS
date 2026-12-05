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

/// A Verified therapist's public profile (therapists/{tid}, section 3.12).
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
    this.clinicAddress = '',
    this.sessionMinutes = 50,
    this.modes = const {'online'},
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
  final String clinicAddress;
  final int sessionMinutes;
  final Set<String> modes; // modes in the weekly schedule: online, in_person, both

  factory Therapist.fromMap(String id, Map<String, dynamic> d) {
    final p = (d['profile'] as Map?)?.cast<String, dynamic>() ?? const {};
    final sched = (d['schedule'] as Map?)?.cast<String, dynamic>() ?? const {};
    final modes = <String>{};
    for (final ranges in ((sched['weekly'] as Map?) ?? const {}).values) {
      for (final r in (ranges is List ? ranges : const [])) {
        final m = r is Map ? r['mode'] : null;
        if (m is String) modes.add(m);
      }
    }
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
      clinicAddress: _str(p['clinicAddress']),
      sessionMinutes: _int(sched['sessionMinutes']) ?? 50,
      modes: modes.isEmpty ? const {'online'} : modes,
    );
  }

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

  bool get offersOnline => modes.contains('online') || modes.contains('both');
  bool get offersInPerson => modes.contains('in_person') || modes.contains('both');

  String get modesText {
    if (offersOnline && offersInPerson) return 'Video or in person';
    return offersInPerson ? 'In person' : 'Video';
  }

  String get place => [clinicAddress, city].where((s) => s.isNotEmpty).join(', ');

  /// Every word of the query appears somewhere in the profile.
  bool matches(String query) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.isEmpty) return true;
    final hay = [fullName, title, professionLabel, about, city, ...specialties, ...languages].join(' ').toLowerCase();
    return words.every(hay.contains);
  }

  /// Tags a client can filter by (the chips on the discovery screen).
  List<String> get tags => [...specialties, ...languages];
}

/// A bookable time (therapists/{tid}/availability/{slotId}). Slots are
/// public, so they only say whether they're taken, never by whom.
class Slot {
  const Slot({required this.id, required this.start, required this.end, this.mode = 'online', this.booked = false});

  final String id;
  final DateTime start;
  final DateTime end;
  final String mode; // online | in_person | both
  final bool booked;

  static Slot? fromMap(String id, Map<String, dynamic> d) {
    final start = asDate(d['start']), end = asDate(d['end']);
    if (start == null || end == null) return null;
    return Slot(
      id: id,
      start: start,
      end: end,
      mode: _str(d['mode']).isEmpty ? 'online' : _str(d['mode']),
      // `bookedBy` is how slots looked before they stopped naming the client.
      booked: d['booked'] == true || d['bookedBy'] != null,
    );
  }

  bool get online => mode == 'online' || mode == 'both';
  bool get inPerson => mode == 'in_person' || mode == 'both';
}

/// Appointment statuses (section 3.12); the backend sets them.
abstract final class ApptStatus {
  static const pending = 'Pending';
  static const confirmed = 'Confirmed';
  static const rejected = 'Rejected';
  static const ready = 'Ready';
  static const inProgress = 'In progress';
  static const completed = 'Completed';
  static const noShow = 'No-show';
  static const cancelled = 'Cancelled';

  static const upcoming = {pending, confirmed, ready, inProgress};
  static const changeable = {pending, confirmed, ready};
  static const joinable = {confirmed, ready, inProgress};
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
    required this.mode,
    required this.status,
    this.note = '',
    this.rating,
    this.rejectMessage = '',
    this.cancelledBy = '',
    this.cancelReason = '',
    this.noShowBy = '',
    this.rescheduledFrom,
  });

  final String id;
  final String userId;
  final String therapistId;
  final String therapistName;
  final String slotId;
  final DateTime start;
  final DateTime end;
  final String mode; // online | in_person
  final String status;
  final String note;
  final int? rating;
  final String rejectMessage;
  final String cancelledBy; // user | therapist | system
  final String cancelReason;
  final String noShowBy; // user | therapist | both
  final DateTime? rescheduledFrom;

  static Appointment? fromMap(String id, Map<String, dynamic> d) {
    final start = asDate(d['start']), end = asDate(d['end']);
    if (start == null || end == null) return null;
    return Appointment(
      id: id,
      userId: _str(d['userId']),
      therapistId: _str(d['therapistId']),
      therapistName: _str(d['therapistName']).isEmpty ? 'Your therapist' : _str(d['therapistName']),
      slotId: _str(d['slotId']),
      start: start,
      end: end,
      mode: _str(d['mode']).isEmpty ? 'online' : _str(d['mode']),
      status: _str(d['status']),
      note: _str(d['note']),
      rating: _int(d['rating']),
      rejectMessage: _str(d['rejectMessage']),
      cancelledBy: _str(d['cancelledBy']),
      cancelReason: _str(d['cancelReason']),
      noShowBy: _str(d['noShowBy']),
      rescheduledFrom: asDate(d['rescheduledFrom']),
    );
  }

  bool get online => mode == 'online';
  bool get isUpcoming => ApptStatus.upcoming.contains(status);

  /// Reschedule and cancel are allowed until the start time (FR10.6, FR10.7).
  bool canChange(DateTime now) => ApptStatus.changeable.contains(status) && now.isBefore(start);

  bool get canRate => status == ApptStatus.completed && rating == null;
}

enum JoinKind { none, notConfirmed, tooEarly, open, rejoin }

/// Whether the client can join the video call now (section 3.15 step 2).
class JoinState {
  const JoinState(this.kind, [this.opensAt]);

  final JoinKind kind;
  final DateTime? opensAt;

  bool get canJoin => kind == JoinKind.open || kind == JoinKind.rejoin;
  bool get shown => kind != JoinKind.none;
}

JoinState joinStateFor(Appointment a, DateTime now, {int windowMin = 10}) {
  if (!a.online) return const JoinState(JoinKind.none);
  if (a.status == ApptStatus.inProgress) return const JoinState(JoinKind.rejoin);
  if (a.status == ApptStatus.pending) return const JoinState(JoinKind.notConfirmed);
  if (a.status == ApptStatus.confirmed || a.status == ApptStatus.ready) {
    final opens = a.start.subtract(Duration(minutes: windowMin));
    return now.isBefore(opens) ? JoinState(JoinKind.tooEarly, opens) : JoinState(JoinKind.open, opens);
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
