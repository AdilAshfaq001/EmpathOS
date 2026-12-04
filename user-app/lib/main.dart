import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'firebase_options.dart';

/// Starts Firebase and the app. The device end-to-end tests call this too
/// (with [overrides], for example to play a recording instead of the microphone).
Future<void> bootstrap({List<Override> overrides = const []}) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  }
  runApp(ProviderScope(overrides: overrides, child: const EmpathosApp()));
}

Future<void> main() => bootstrap();
