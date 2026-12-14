import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';

// Versions already asked for again, so a photo that can't be read isn't
// fetched on every rebuild.
final _refetched = <String>{};

/// The therapist's photo bytes, or null (none, still loading, or the profile is
/// hidden): the caller shows the initials then.
///
/// [version] is the profile's photoVersion when the caller has the profile
/// ([known] true): no version means no photo, and a newer one than the one
/// downloaded is fetched again. Callers that only have the therapist's id (a
/// session, the call) pass [known] false and show whatever photo there is.
Uint8List? watchTherapistPhoto(WidgetRef ref, String tid, {int? version, bool known = false}) {
  if (tid.isEmpty || (known && version == null)) return null;
  final state = ref.watch(therapistPhotoProvider(tid));
  final photo = state.valueOrNull;
  // Once loaded (not while loading): an older photo, or none, than the profile says.
  final stale = known && version != null && state.hasValue && !state.isLoading && (photo?.version ?? 0) < version;
  if (stale && _refetched.add('$tid@$version')) {
    WidgetsBinding.instance.addPostFrameCallback((_) => ref.invalidate(therapistPhotoProvider(tid)));
  }
  return photo?.bytes;
}

/// A round photo of the therapist, or their initials when there is none.
class TherapistAvatar extends ConsumerWidget {
  /// For a session or call, where only the therapist's id is known.
  const TherapistAvatar(this.therapistId, this.name, {super.key, this.size = 48}) : version = null, known = false;

  /// For a profile: follows its photoVersion.
  TherapistAvatar.of(Therapist t, {super.key, this.size = 48})
    : therapistId = t.id,
      name = t.fullName,
      version = t.photoVersion,
      known = true;

  final String therapistId;
  final String name;
  final double size;
  final int? version;
  final bool known;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = watchTherapistPhoto(ref, therapistId, version: version, known: known);
    if (bytes == null) return InitialsAvatar(name, size: size);
    return ExcludeSemantics(
      child: ClipOval(
        child: PhotoImage(bytes, width: size, height: size),
      ),
    );
  }
}

/// A photo from memory, decoded at the size it is shown.
class PhotoImage extends StatelessWidget {
  const PhotoImage(this.bytes, {super.key, this.width, required this.height});

  final Uint8List bytes;
  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.memory(
      bytes,
      key: const ValueKey('therapist-photo'),
      width: width,
      height: height,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      cacheHeight: (height * dpr).round(),
    );
  }
}
