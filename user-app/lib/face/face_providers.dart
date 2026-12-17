import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/consents_repo.dart';
import '../state/providers.dart';
import 'face_emotion_service.dart';

final faceEmotionServiceProvider = Provider<FaceEmotionService>((ref) => PlatformFaceEmotionService());

final faceConsentRepoProvider = Provider<FaceCheckConsent>((ref) => FaceCheckConsent(ref.watch(firestoreProvider)));

/// Whether the client agreed to the face check.
final faceConsentProvider = StreamProvider<bool>((ref) {
  final uid = ref.watch(clientUidProvider);
  if (uid == null) return Stream.value(false);
  return ref.watch(faceConsentRepoProvider).watch(uid);
});

enum CameraAccess { granted, denied, blocked }

/// The camera permission, asked only when the face check starts.
abstract class CameraPermission {
  Future<CameraAccess> request();
  Future<void> openSettings();
}

class PermissionHandlerCamera implements CameraPermission {
  @override
  Future<CameraAccess> request() async {
    final s = await Permission.camera.request();
    if (s.isGranted) return CameraAccess.granted;
    return s.isPermanentlyDenied || s.isRestricted ? CameraAccess.blocked : CameraAccess.denied;
  }

  @override
  Future<void> openSettings() => openAppSettings();
}

final cameraPermissionProvider = Provider<CameraPermission>((ref) => PermissionHandlerCamera());
