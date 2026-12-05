
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A photo picked for an entry, ready to save: a JPEG of at most [maxSide]
/// pixels and [maxBytes] (one Firestore document each, since the free Firebase
/// plan has no file storage), plus a small thumbnail kept on the entry itself
/// so the journal list never loads whole photos.
class PreparedPhoto {
  const PreparedPhoto({required this.id, required this.bytes, required this.thumb, required this.width, required this.height});

  final String id;
  final Uint8List bytes;
  final Uint8List thumb;
  final int width;
  final int height;
}

const maxSide = 1600;
const maxBytes = 850 * 1024;
const thumbSide = 220;

/// Shrinks and re-encodes [raw] (any format the phone gives) off the main
/// thread. Throws [FormatException] if it isn't a picture.
Future<PreparedPhoto> preparePhoto(String id, Uint8List raw) async {
  final r = await compute(_prepare, raw);
  return PreparedPhoto(id: id, bytes: r.$1, thumb: r.$2, width: r.$3, height: r.$4);
}

(Uint8List, Uint8List, int, int) _prepare(Uint8List raw) {
  var image = img.decodeImage(raw);
  if (image == null) throw const FormatException('Not a picture');
  image = img.bakeOrientation(image); // camera photos store their rotation separately
  if (image.width > maxSide || image.height > maxSide) {
    image = image.width >= image.height
        ? img.copyResize(image, width: maxSide, interpolation: img.Interpolation.average)
        : img.copyResize(image, height: maxSide, interpolation: img.Interpolation.average);
  }
  var quality = 80;
  var bytes = img.encodeJpg(image, quality: quality);
  while (bytes.length > maxBytes && quality > 40) {
    quality -= 12;
    bytes = img.encodeJpg(image, quality: quality);
  }
  if (bytes.length > maxBytes) {
    image = img.copyResize(image, width: (image.width * 0.7).round());
    bytes = img.encodeJpg(image, quality: 60);
  }
  final small = image.width >= image.height
      ? img.copyResize(image, height: thumbSide, interpolation: img.Interpolation.average)
      : img.copyResize(image, width: thumbSide, interpolation: img.Interpolation.average);
  final thumb = img.encodeJpg(small, quality: 70);
  return (bytes, thumb, image.width, image.height);
}
