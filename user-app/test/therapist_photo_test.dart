import 'dart:typed_data';

import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/features/call/call_screen.dart';
import 'package:empathos_app/features/therapists/therapist_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/fakes.dart';

/// The therapist's photo: shown wherever the client sees the therapist, with
/// the initials when there is none.
void main() {
  final png = Uint8List.fromList(img.encodePng(img.Image(width: 8, height: 8)));

  Therapist withPhoto(int? version) => Therapist(
        id: 't1',
        fullName: 'Dr. Ayesha Khan',
        profession: 'psychiatrist',
        badge: 'License verified with PMDC',
        sessionFee: 3000,
        agreedToRules: true,
        photoVersion: version,
      );

  final photo = find.byKey(const ValueKey('therapist-photo'));
  Finder initials(String s) => find.text(s);

  TestApp app({int? version = 1, List<Appointment> appointments = const []}) {
    final a = TestApp(therapists: [withPhoto(version), sara], appointments: appointments);
    a.therapistsRepo.photos['t1'] = TherapistPhoto(1, png);
    return a;
  }

  testWidgets('Find a therapist: the photo on the tile, initials for who has none', (tester) async {
    final a = app();
    await a.open(tester, '/therapists');
    expect(photo, findsOneWidget);
    expect(initials('AK'), findsNothing);
    expect(initials('SM'), findsOneWidget);
    // Sara has no photo: nothing is downloaded for her.
    expect(a.therapistsRepo.photoReads, 1);
  });

  testWidgets('a removed photo shows the initials, without asking for it', (tester) async {
    final a = app(version: null);
    await a.open(tester, '/therapists');
    expect(photo, findsNothing);
    expect(initials('AK'), findsOneWidget);
    expect(a.therapistsRepo.photoReads, 0);
  });

  testWidgets('the profile shows the photo; it is downloaded once', (tester) async {
    final a = app();
    await a.open(tester, '/therapists');
    a.router(tester).go('/therapists/t1');
    await tester.pumpAndSettle();
    expect(photo, findsOneWidget);
    expect(a.therapistsRepo.photoReads, 1);
  });

  testWidgets('a newer photo than the one downloaded is fetched again', (tester) async {
    final a = app(version: 2); // the repo still holds version 1 at first
    await a.open(tester, '/therapists');
    expect(a.therapistsRepo.photoReads, 2);
  });

  testWidgets('My sessions and the session page show the photo', (tester) async {
    final a = app(appointments: [appt('a1', start: testNow.add(const Duration(days: 1)))]);
    await a.open(tester, '/appointments');
    expect(photo, findsOneWidget);
    a.router(tester).go('/appointments/a1');
    await tester.pumpAndSettle();
    expect(photo, findsWidgets);
  });

  testWidgets('the waiting room shows the photo', (tester) async {
    disableAnimations(tester);
    final a = app(appointments: [appt('a1', start: DateTime(2026, 12, 3, 16, 5), status: ApptStatus.ready)]);
    await a.open(tester, '/appointments/a1/call', extra: const CallStart());
    expect(find.text('Dr. Ayesha Khan will join shortly'), findsOneWidget);
    expect(find.descendant(of: find.byType(TherapistAvatar), matching: photo), findsOneWidget);
  });

  testWidgets('without a photo, sessions show the initials', (tester) async {
    final a = TestApp(appointments: [appt('a1', start: testNow.add(const Duration(days: 1)))]);
    await a.open(tester, '/appointments');
    expect(photo, findsNothing);
    expect(initials('AK'), findsOneWidget);
  });
}
