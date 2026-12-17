
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/material.dart' show MaterialPageRoute;
import 'package:image_picker/image_picker.dart';

import '../features/journal/journal_camera_screen.dart';

/// Picking photos for an entry: the phone's gallery, or our own camera screen
/// (it has a cross to leave without a photo; the phone's camera app doesn't). Tests use a
/// fake. The phone shrinks large photos as they're picked; preparePhoto()
/// finishes the job.
abstract class PhotoPicker {
  /// Up to [limit] photos from the gallery (empty if the client cancels).
  Future<List<Uint8List>> fromGallery(int limit);

  /// One photo from the camera (null if the client cancels).
  Future<Uint8List?> fromCamera(BuildContext context);
}

class ImagePickerPhotoPicker implements PhotoPicker {
  final _picker = ImagePicker();

  static const _side = 2000.0;
  static const _quality = 90;

  @override
  Future<List<Uint8List>> fromGallery(int limit) async {
    if (limit <= 0) return const [];
    final List<XFile> files;
    if (limit == 1) {
      final f = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: _side,
        maxHeight: _side,
        imageQuality: _quality,
      );
      files = f == null ? const [] : [f];
    } else {
      files = await _picker.pickMultiImage(limit: limit, maxWidth: _side, maxHeight: _side, imageQuality: _quality);
    }
    final out = <Uint8List>[];
    for (final f in files.take(limit)) {
      try {
        out.add(await f.readAsBytes());
      } on Exception catch (e) {
        debugPrint('photo could not be read: $e');
      }
    }
    return out;
  }

  @override
  Future<Uint8List?> fromCamera(BuildContext context) => Navigator.of(context, rootNavigator: true)
      .push<Uint8List>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const JournalCameraScreen()));
}
