import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

/// Camera and microphone permission (the app asks just before a call).
class MediaAccess {
  const MediaAccess({required this.camera, required this.microphone});
  final bool camera;
  final bool microphone;
}

abstract class MediaGateway {
  Future<MediaAccess> request();

  /// Only the microphone (speaking a journal entry).
  Future<bool> requestMicrophone();
  Future<void> openSettings();
}

class PermissionHandlerGateway implements MediaGateway {
  @override
  Future<MediaAccess> request() async {
    final r = await [Permission.camera, Permission.microphone].request();
    return MediaAccess(
      camera: r[Permission.camera]?.isGranted ?? false,
      microphone: r[Permission.microphone]?.isGranted ?? false,
    );
  }

  @override
  Future<bool> requestMicrophone() async => (await Permission.microphone.request()).isGranted;

  @override
  Future<void> openSettings() => openAppSettings();
}

/// The pre-call check (section 3.15 step 3): a camera preview and a
/// microphone level meter, before anything is sent anywhere.
abstract class MediaPreview extends ChangeNotifier {
  Future<void> setCamera(bool on);
  Future<void> setMicrophone(bool on);

  /// Microphone level, 0 to 1.
  double get level;
  Widget? buildVideo();

  /// Releases the camera and microphone (before joining, or when leaving).
  Future<void> stop();
}

class LiveKitMediaPreview extends MediaPreview {
  LocalVideoTrack? _video;
  LocalAudioTrack? _audio;
  AudioVisualizer? _visualizer;
  EventsListener<AudioVisualizerEvent>? _levels;
  double _level = 0;

  // What the switches ask for. A track that finishes starting after its
  // switch was turned off (or the screen closed) is released straight away.
  bool _wantVideo = false;
  bool _wantAudio = false;
  bool _startingVideo = false;
  bool _startingAudio = false;
  bool _disposed = false;

  @override
  double get level => _level;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  Future<void> setCamera(bool on) async {
    _wantVideo = on && !_disposed;
    if (_wantVideo && _video == null && !_startingVideo) {
      _startingVideo = true;
      try {
        final v = await LocalVideoTrack.createCameraTrack(
          const CameraCaptureOptions(cameraPosition: CameraPosition.front),
        );
        await v.start();
        if (_wantVideo) {
          _video = v;
        } else {
          await v.stop();
          await v.dispose();
        }
      } finally {
        _startingVideo = false;
      }
    } else if (!_wantVideo && _video != null) {
      final v = _video!;
      _video = null;
      await v.stop();
      await v.dispose();
    }
    _changed();
  }

  @override
  Future<void> setMicrophone(bool on) async {
    _wantAudio = on && !_disposed;
    if (_wantAudio && _audio == null && !_startingAudio) {
      _startingAudio = true;
      try {
        final a = await LocalAudioTrack.create(const AudioCaptureOptions());
        await a.start();
        if (_wantAudio) {
          _audio = a;
          final viz = createVisualizer(a, options: const AudioVisualizerOptions(barCount: 5, centeredBands: false));
          _visualizer = viz;
          _levels = viz.createListener()..on<AudioVisualizerEvent>(_onLevels);
          await viz.start();
        } else {
          await a.stop();
          await a.dispose();
        }
      } finally {
        _startingAudio = false;
      }
    } else if (!_wantAudio && _audio != null) {
      await _stopAudio();
    }
    _changed();
  }

  void _onLevels(AudioVisualizerEvent e) {
    final values = e.event.whereType<num>().map((n) => n.toDouble());
    _level = values.isEmpty ? 0 : values.reduce(math.max).clamp(0.0, 1.0);
    _changed();
  }

  Future<void> _stopAudio() async {
    final a = _audio, viz = _visualizer, levels = _levels;
    _audio = null;
    _visualizer = null;
    _levels = null;
    _level = 0;
    await levels?.dispose();
    if (viz != null) {
      await viz.stop();
      await viz.dispose();
    }
    if (a != null) {
      await a.stop();
      await a.dispose();
    }
  }

  @override
  Widget? buildVideo() {
    final v = _video;
    if (v == null) return null;
    return VideoTrackRenderer(v, fit: VideoViewFit.contain, mirrorMode: VideoViewMirrorMode.mirror);
  }

  @override
  Future<void> stop() async {
    await setCamera(false);
    await setMicrophone(false);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
