import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../data/api.dart';
import '../../data/appointments_repo.dart';
import '../../data/models.dart';

/// Where a video session stands, from the client's side (section 3.15).
enum CallPhase {
  connecting,

  /// In the room; the therapist isn't (yet, or any more).
  waiting,
  inCall,

  /// The therapist ended the session (the room was closed).
  ended,

  /// LiveKit removed this participant (or they joined from another device).
  removed,

  /// The client pressed Leave. They can rejoin until the therapist ends it.
  left,
  failed,
}

/// One video session. The call screen only talks to this, so widget tests
/// can use a fake instead of WebRTC.
abstract class CallSession extends ChangeNotifier {
  CallPhase get phase;
  String get otherName;

  /// Failure or removal message.
  String? get message;

  /// The therapist was in the room and dropped out ("left the call").
  bool get otherLeft;
  bool get reconnecting;

  /// The connection has been poor for a while: offer audio only.
  bool get weakConnection;
  bool get audioOnly;
  bool get micOn;
  bool get cameraOn;
  bool get frontCamera;
  bool get otherVideoOn;

  /// When both people were first in the room (for the timer).
  DateTime? get startedAt;

  Future<void> start({required bool mic, required bool camera});
  Future<void> setMic(bool on);
  Future<void> setCamera(bool on);
  Future<void> flipCamera();
  Future<void> setAudioOnly(bool on);
  Future<void> leave();

  /// The appointment turned Completed (a second signal besides the room closing).
  void endedElsewhere();

  Widget? buildRemoteVideo();
  Widget? buildLocalVideo();
}

typedef CallSessionFactory = CallSession Function(String appointmentId);

/// A LiveKit room joined with a token from POST /appointments/{id}/join.
class LiveKitCallSession extends CallSession {
  LiveKitCallSession(this.appointmentId, this._repo);

  final String appointmentId;
  final AppointmentsRepository _repo;

  Room? _room;
  EventsListener<RoomEvent>? _events;
  JoinInfo? _info;
  Timer? _presence;
  Timer? _weakTimer;

  CallPhase _phase = CallPhase.connecting;
  String _otherName = 'Your therapist';
  String? _message;
  bool _otherLeft = false;
  bool _reconnecting = false;
  bool _weak = false;
  bool _audioOnly = false;
  bool _mic = true;
  bool _camera = true;
  bool _cameraBeforeAudioOnly = true;
  bool _front = true;
  bool _rejoining = false;
  bool _disposed = false;
  DateTime? _startedAt;

  static const _video = VideoParametersPresets.h540_169;

  @override
  CallPhase get phase => _phase;
  @override
  String get otherName => _otherName;
  @override
  String? get message => _message;
  @override
  bool get otherLeft => _otherLeft;
  @override
  bool get reconnecting => _reconnecting;
  @override
  bool get weakConnection => _weak;
  @override
  bool get audioOnly => _audioOnly;
  @override
  bool get micOn => _mic;
  @override
  bool get cameraOn => _camera;
  @override
  bool get frontCamera => _front;
  @override
  DateTime? get startedAt => _startedAt;

  bool get _final =>
      _phase == CallPhase.ended || _phase == CallPhase.removed || _phase == CallPhase.left || _phase == CallPhase.failed;

  RemoteParticipant? get _other {
    final id = _info?.otherIdentity;
    return id == null ? null : _room?.remoteParticipants[id];
  }

  @override
  bool get otherVideoOn => _otherVideoTrack() != null;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  Future<void> start({required bool mic, required bool camera}) async {
    _mic = mic;
    _camera = camera;
    try {
      _info = await _repo.join(appointmentId);
    } on ApiError catch (e) {
      _finish(CallPhase.failed, e.message);
      return;
    }
    if (_disposed || _final) return;
    _otherName = _info!.otherName;
    await _connect();
  }

  Future<void> _connect() async {
    final info = _info!;
    final room = Room(
      roomOptions: RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultCameraCaptureOptions: CameraCaptureOptions(
          cameraPosition: _front ? CameraPosition.front : CameraPosition.back,
          params: _video,
        ),
      ),
    );
    _room = room;
    _events = room.createListener()
      ..on<ParticipantConnectedEvent>((_) => _sync())
      ..on<ParticipantDisconnectedEvent>((_) => _sync())
      ..on<TrackSubscribedEvent>(_subscribed)
      ..on<TrackUnsubscribedEvent>((_) => _changed())
      ..on<TrackMutedEvent>((_) => _changed())
      ..on<TrackUnmutedEvent>((_) => _changed())
      ..on<LocalTrackPublishedEvent>((_) => _changed())
      ..on<LocalTrackUnpublishedEvent>((_) => _changed())
      ..on<RoomReconnectingEvent>((_) {
        _reconnecting = true;
        _changed();
      })
      ..on<RoomReconnectedEvent>((_) {
        _reconnecting = false;
        _sync();
      })
      ..on<ParticipantConnectionQualityUpdatedEvent>(_quality)
      ..on<RoomDisconnectedEvent>(_disconnected);
    try {
      await room.connect(info.url, info.token);
    } catch (_) {
      _finish(CallPhase.failed, "Couldn't connect to the call. Check your connection and try again.");
      return;
    }
    if (_disposed || _final) {
      // The screen closed, or the person left, while this was connecting.
      await _teardown();
      return;
    }
    try {
      await room.localParticipant?.setMicrophoneEnabled(_mic);
    } catch (_) {
      _mic = false;
    }
    if (_camera) {
      try {
        await room.localParticipant?.setCameraEnabled(true);
      } catch (_) {
        _camera = false;
      }
    }
    unawaited(WakelockPlus.enable().catchError((_) {}));
    _presence?.cancel();
    _presence = Timer.periodic(const Duration(seconds: 20), (_) => _syncPresence());
    _syncPresence();
    _sync();
  }

  /// Attendance comes from LiveKit, read by the backend (never from the app).
  void _syncPresence() {
    unawaited(_repo.syncPresence(appointmentId).then((_) {}, onError: (_) {}));
  }

  void _sync() {
    if (_final) return;
    if (_other != null) {
      _startedAt ??= DateTime.now();
      _otherLeft = false;
      _phase = CallPhase.inCall;
    } else {
      _otherLeft = _otherLeft || _phase == CallPhase.inCall;
      _phase = CallPhase.waiting;
    }
    _changed();
  }

  void _subscribed(TrackSubscribedEvent e) {
    if (_audioOnly && e.track is VideoTrack) unawaited(e.publication.disable());
    _changed();
  }

  void _quality(ParticipantConnectionQualityUpdatedEvent e) {
    if (e.participant is! LocalParticipant) return;
    final bad = e.connectionQuality == ConnectionQuality.poor || e.connectionQuality == ConnectionQuality.lost;
    if (bad) {
      _weakTimer ??= Timer(const Duration(seconds: 10), () {
        _weak = true;
        _changed();
      });
    } else {
      _weakTimer?.cancel();
      _weakTimer = null;
      if (_weak) {
        _weak = false;
        _changed();
      }
    }
  }

  void _disconnected(RoomDisconnectedEvent e) {
    if (_final) return;
    switch (e.reason) {
      case DisconnectReason.roomDeleted:
        _finish(CallPhase.ended);
      case DisconnectReason.participantRemoved:
        _finish(CallPhase.removed, 'You were removed from this call.');
      case DisconnectReason.duplicateIdentity:
        _finish(CallPhase.removed, 'You joined this session from another device, so it ended here.');
      case DisconnectReason.clientInitiated:
        _finish(CallPhase.left);
      default:
        unawaited(_rejoin()); // LiveKit gave up reconnecting: get a fresh token and try again
    }
  }

  /// Rejoining is allowed until the therapist ends the session (section 3.15).
  Future<void> _rejoin() async {
    if (_rejoining || _final) return;
    _rejoining = true;
    _reconnecting = true;
    _changed();
    await _teardown();
    try {
      _info = await _repo.join(appointmentId);
      if (!_final) await _connect();
    } on ApiError catch (e) {
      if (e.isConflict && e.message.toLowerCase().contains('ended')) {
        _finish(CallPhase.ended);
      } else {
        _finish(CallPhase.failed, e.message);
      }
    } finally {
      _rejoining = false;
      _reconnecting = false;
      _changed();
    }
  }

  void _finish(CallPhase phase, [String? message]) {
    if (_final) return;
    _phase = phase;
    _message = message;
    _reconnecting = false;
    _changed();
    unawaited(_teardown());
  }

  Future<void> _teardown() async {
    _presence?.cancel();
    _presence = null;
    _weakTimer?.cancel();
    _weakTimer = null;
    final events = _events, room = _room;
    _events = null;
    _room = null;
    await events?.dispose();
    if (room != null) {
      try {
        await room.disconnect();
      } catch (_) {}
      await room.dispose();
    }
    unawaited(WakelockPlus.disable().catchError((_) {}));
  }

  @override
  Future<void> setMic(bool on) async {
    _mic = on;
    _changed();
    await _room?.localParticipant?.setMicrophoneEnabled(on);
  }

  @override
  Future<void> setCamera(bool on) async {
    _camera = on;
    _changed();
    await _room?.localParticipant?.setCameraEnabled(
      on,
      cameraCaptureOptions: CameraCaptureOptions(
        cameraPosition: _front ? CameraPosition.front : CameraPosition.back,
        params: _video,
      ),
    );
    _changed();
  }

  LocalVideoTrack? _localVideoTrack() {
    for (final p in _room?.localParticipant?.videoTrackPublications ?? const <LocalTrackPublication<LocalVideoTrack>>[]) {
      if (p.source == TrackSource.camera && p.track != null) return p.track;
    }
    return null;
  }

  VideoTrack? _otherVideoTrack() {
    if (_audioOnly) return null;
    for (final p in _other?.videoTrackPublications ?? const <RemoteTrackPublication<RemoteVideoTrack>>[]) {
      if (p.source == TrackSource.camera && p.track != null && !p.muted) return p.track;
    }
    return null;
  }

  @override
  Future<void> flipCamera() async {
    final track = _localVideoTrack();
    if (track == null) return;
    _front = !_front;
    await track.setCameraPosition(_front ? CameraPosition.front : CameraPosition.back);
    _changed();
  }

  /// Weak network: stop sending and receiving video, keep talking (section 3.15).
  @override
  Future<void> setAudioOnly(bool on) async {
    if (on == _audioOnly) return;
    _audioOnly = on;
    for (final p in _other?.videoTrackPublications ?? const <RemoteTrackPublication<RemoteVideoTrack>>[]) {
      unawaited(on ? p.disable() : p.enable());
    }
    if (on) {
      _cameraBeforeAudioOnly = _camera;
      if (_camera) await setCamera(false);
    } else if (_cameraBeforeAudioOnly) {
      await setCamera(true);
    }
    _changed();
  }

  @override
  Future<void> leave() async {
    if (_final) return;
    _phase = CallPhase.left;
    _changed();
    await _teardown();
  }

  @override
  void endedElsewhere() => _finish(CallPhase.ended);

  @override
  Widget? buildRemoteVideo() {
    final t = _otherVideoTrack();
    return t == null ? null : VideoTrackRenderer(t, fit: VideoViewFit.cover);
  }

  @override
  Widget? buildLocalVideo() {
    final t = _localVideoTrack();
    if (t == null || !_camera) return null;
    return VideoTrackRenderer(
      t,
      fit: VideoViewFit.contain, // the whole picture, as it is sent
      mirrorMode: _front ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_teardown());
    super.dispose();
  }
}
