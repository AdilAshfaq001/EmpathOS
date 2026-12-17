import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';


/// The camera behind the photo screen, so tests can use a fake one.
abstract class ShotCamera {
  /// Opens (or reopens) the camera. Throws [CameraException] if it can't.
  Future<void> open();

  /// Whether the person has allowed the camera; never asks.
  Future<bool> allowed();
  bool get canFlip;
  Future<void> flip();
  Future<Uint8List> take();
  Widget preview();
  Future<void> close();
}

class DeviceCamera implements ShotCamera {
  List<CameraDescription> _all = const [];
  CameraLensDirection _side = CameraLensDirection.back;
  CameraController? _c;

  @override
  bool get canFlip =>
      _all.any((c) => c.lensDirection == CameraLensDirection.front) &&
      _all.any((c) => c.lensDirection == CameraLensDirection.back);

  @override
  Future<void> open() async {
    await close();
    if (_all.isEmpty) _all = await availableCameras();
    if (_all.isEmpty) throw CameraException('NoCamera', 'This phone has no camera.');
    final lens = _all.firstWhere((c) => c.lensDirection == _side, orElse: () => _all.first);
    // 1080p is more than an entry keeps (preparePhoto shrinks it), and opens fast.
    final c = CameraController(lens, ResolutionPreset.veryHigh, enableAudio: false);
    _c = c;
    await c.initialize();
  }

  @override
  Future<bool> allowed() => Permission.camera.isGranted;

  @override
  Future<void> flip() {
    _side = _side == CameraLensDirection.back ? CameraLensDirection.front : CameraLensDirection.back;
    return open();
  }

  @override
  Future<Uint8List> take() async {
    final shot = await _c!.takePicture();
    final bytes = await shot.readAsBytes();
    try {
      await File(shot.path).delete(); // journal photos don't stay behind in the cache
    } on FileSystemException catch (e) {
      debugPrint('camera file not deleted: $e');
    }
    return bytes;
  }

  @override
  Widget preview() => CameraPreview(_c!);

  @override
  Future<void> close() async {
    final c = _c;
    _c = null;
    await c?.dispose();
  }
}

/// Taking a photo for a journal entry. The cross leaves without one; after a
/// shot, "Retake" or "Use photo". Pops with the picture, or null.
class JournalCameraScreen extends StatefulWidget {
  const JournalCameraScreen({super.key, this.camera});

  final ShotCamera? camera;

  @override
  State<JournalCameraScreen> createState() => _JournalCameraScreenState();
}

class _JournalCameraScreenState extends State<JournalCameraScreen> with WidgetsBindingObserver {
  late final ShotCamera _camera = widget.camera ?? DeviceCamera();
  bool _ready = false;
  bool _busy = false;
  bool _denied = false;
  bool _away = false;
  String? _problem;
  Uint8List? _shot;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _run(_camera.open);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera.close();
    super.dispose();
  }

  /// Let go of the camera in the background, and open it again after. The
  /// permission question also takes the app away for a moment: opening again after
  /// a "Don't allow" would ask, or fail, over and over.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _away = true;
      if (_ready) {
        setState(() => _ready = false);
        _camera.close();
      }
    } else if (state == AppLifecycleState.resumed && _away) {
      _away = false;
      _back();
    }
  }

  Future<void> _back() async {
    if (_denied && !await _camera.allowed()) return; // they may have allowed it in the settings
    if (mounted && !_ready && !_busy && _shot == null) await _run(_camera.open);
  }

  Future<void> _run(Future<void> Function() step) async {
    setState(() {
      _busy = true;
      _ready = false;
      _problem = null;
      _denied = false;
    });
    try {
      await step();
      if (!mounted) {
        await _camera.close(); // the person left while it was opening
        return;
      }
      setState(() => _ready = true);
    } on CameraException catch (e) {
      debugPrint('camera: ${e.code} ${e.description}');
      if (!mounted) return;
      setState(() {
        _denied = e.code.startsWith('CameraAccess');
        _problem = _denied
            ? 'EmpathOS needs the camera to take a photo. Allow it in your phone settings.'
            : "The camera couldn't be opened. Close other apps that use it and try again.";
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _take() async {
    setState(() => _busy = true);
    try {
      final shot = await _camera.take();
      if (mounted) setState(() => _shot = shot);
    } on Exception catch (e) {
      debugPrint('photo not taken: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("The photo couldn't be taken. Try again.")));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _retake() {
    setState(() => _shot = null);
    if (!_ready) _run(_camera.open); // the app was in the background meanwhile
  }

  @override
  Widget build(BuildContext context) {
    final shot = _shot;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              bottom: 124,
              child: Center(
                child: shot != null
                    ? Image.memory(shot, fit: BoxFit.contain, semanticLabel: 'The photo you took')
                    : _problem != null
                        ? _Problem(
                            _problem!,
                            action: _denied ? 'Open settings' : 'Try again',
                            onAction: _denied ? openAppSettings : () => _run(_camera.open),
                          )
                        : _ready
                            ? _camera.preview()
                            : const CircularProgressIndicator(color: Colors.white),
              ),
            ),
            Positioned(
              left: 12,
              top: 12,
              child: _Round(Icons.close, 'Close without a photo', () => Navigator.of(context).pop()),
            ),
            Positioned(left: 0, right: 0, bottom: 0, height: 124, child: shot == null ? _shutter() : _keep(shot)),
          ],
        ),
      ),
    );
  }

  Widget _shutter() => Row(
        children: [
          const Expanded(child: SizedBox()),
          Semantics(
            button: true,
            label: 'Take photo',
            child: GestureDetector(
              key: const Key('shutter'),
              onTap: _ready && !_busy ? _take : null,
              child: Container(
                width: 76,
                height: 76,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
                child: DecoratedBox(
                  decoration: BoxDecoration(shape: BoxShape.circle, color: _ready && !_busy ? Colors.white : Colors.white38),
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: _camera.canFlip && _problem == null
                  ? _Round(Icons.cameraswitch_outlined, 'Switch camera', _ready && !_busy ? () => _run(_camera.flip) : null)
                  : const SizedBox(),
            ),
          ),
        ],
      );

  Widget _keep(Uint8List shot) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _retake,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Colors.transparent,
                  side: const BorderSide(color: Colors.white54),
                ),
                child: const Text('Retake'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(onPressed: () => Navigator.of(context).pop(shot), child: const Text('Use photo')),
            ),
          ],
        ),
      );
}

class _Round extends StatelessWidget {
  const _Round(this.icon, this.label, this.onTap);

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: onTap,
        tooltip: label,
        iconSize: 26,
        style: IconButton.styleFrom(
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white38,
          backgroundColor: Colors.black45,
          fixedSize: const Size(48, 48),
        ),
        icon: Icon(icon),
      );
}

class _Problem extends StatelessWidget {
  const _Problem(this.text, {required this.action, required this.onAction});

  final String text;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography_outlined, color: Colors.white70, size: 44),
            const SizedBox(height: 14),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.4)),
            const SizedBox(height: 14),
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFCBC2F2)),
              child: Text(action),
            ),
          ],
        ),
      );
}
