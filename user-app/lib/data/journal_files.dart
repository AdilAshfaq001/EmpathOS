import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// One exported file.
class ExportFile {
  const ExportFile(this.name, this.bytes);

  final String name;
  final Uint8List bytes;
}

/// Where an export goes (Journal spec, "Export"): one folder saved to the
/// phone, or the files handed to the share sheet. Tests use a fake.
abstract class JournalFiles {
  /// Asks where on the phone to save (Android's folder picker), makes a
  /// folder called [folder] there with [files] in it, and returns where, for
  /// people ("Download/EmpathOS Journal 2026-12-05"). Null when they cancel.
  Future<String?> saveFolder(String folder, List<ExportFile> files);

  /// Opens the share sheet with [files] (as [folder] where the app allows).
  Future<void> share(String folder, List<ExportFile> files);
}

class DeviceJournalFiles implements JournalFiles {
  static const _channel = MethodChannel('empathos/files');

  @override
  Future<String?> saveFolder(String folder, List<ExportFile> files) async {
    final tree = await _channel.invokeMethod<String>('pickFolder');
    if (tree == null) return null;
    final made = (await _channel.invokeMapMethod<String, String>('makeFolder', {'tree': tree, 'folder': folder}))!;
    for (final f in files) {
      await _channel.invokeMethod<void>('writeFile', {
        'dir': made['uri'],
        'name': f.name,
        'bytes': f.bytes,
        'mime': 'application/pdf',
      });
    }
    return made['path'];
  }

  @override
  Future<void> share(String folder, List<ExportFile> files) async {
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}/export/$folder');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final xs = <XFile>[];
    for (final f in files) {
      final file = File('${dir.path}/${f.name}');
      await file.writeAsBytes(f.bytes, flush: true);
      xs.add(XFile(file.path, mimeType: 'application/pdf', name: f.name));
    }
    await SharePlus.instance.share(ShareParams(files: xs, subject: folder, title: folder));
  }
}
