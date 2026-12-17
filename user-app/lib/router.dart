import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'data/models.dart';
import 'features/appointments/appointment_detail_screen.dart';
import 'features/appointments/appointments_screen.dart';
import 'features/appointments/pay_screen.dart';
import 'features/auth/auth_screens.dart';
import 'features/call/call_screen.dart';
import 'features/call/precall_screen.dart';
import 'features/call/rating_screen.dart';
import 'features/home/home_screen.dart';
import 'features/journal/entry_editor_screen.dart';
import 'features/journal/journal_insights_screen.dart';
import 'features/journal/entry_read_screen.dart';
import 'features/journal/journal_list_screen.dart';
import 'features/journal/journal_search_screen.dart';
import 'features/journal/journal_widgets.dart';
import 'features/journal/pin_screen.dart';
import 'features/me/booking_rules_screen.dart';
import 'features/me/face_check_screen.dart';
import 'features/me/me_screen.dart';
import 'features/notifications/notifications_screen.dart';
import 'features/therapists/booking_screen.dart';
import 'features/therapists/discover_screen.dart';
import 'features/therapists/therapist_profile_screen.dart';
import 'state/providers.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

const _authRoutes = {'/welcome', '/sign-in', '/sign-up', '/forgot'};

/// Where to send someone, given their session (null = stay).
String? redirectFor(AsyncValue<AppUser?> session, String location) {
  if (session.isLoading && !session.hasValue) return location == '/splash' ? null : '/splash';
  final signedIn = session.valueOrNull?.isClient ?? false;
  final onAuth = _authRoutes.contains(location);
  if (!signedIn) return onAuth ? null : '/welcome';
  if (onAuth || location == '/splash') return '/';
  return null;
}

/// The bottom bar's screens switch in place instead of sliding in.
Page<void> _tab(GoRouterState s, Widget child) => NoTransitionPage<void>(key: s.pageKey, child: child);

final routerProvider = Provider<GoRouter>((ref) {
  final session = ValueNotifier<AsyncValue<AppUser?>>(const AsyncLoading());
  ref.listen(sessionProvider, (_, next) => session.value = next, fireImmediately: true);
  ref.onDispose(session.dispose);

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    refreshListenable: session,
    redirect: (context, state) => redirectFor(session.value, state.matchedLocation),
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
      GoRoute(path: '/sign-in', builder: (_, _) => const SignInScreen()),
      GoRoute(path: '/sign-up', builder: (_, _) => const SignUpScreen()),
      GoRoute(path: '/forgot', builder: (_, _) => const ForgotPasswordScreen()),
      GoRoute(
        path: '/',
        pageBuilder: (_, s) => _tab(s, const HomeScreen()),
        routes: [
          GoRoute(
            path: 'me',
            pageBuilder: (_, s) => _tab(s, const MeScreen()),
            routes: [
              GoRoute(path: 'booking', builder: (_, _) => const BookingRulesScreen()),
              GoRoute(path: 'face', builder: (_, _) => const FaceCheckScreen()),
            ],
          ),
          GoRoute(
            path: 'therapists',
            pageBuilder: (_, s) => _tab(s, const DiscoverScreen()),
            routes: [
              GoRoute(
                path: ':tid',
                builder: (_, s) => TherapistProfileScreen(therapistId: s.pathParameters['tid']!),
                routes: [
                  GoRoute(
                    path: 'book',
                    builder: (_, s) => BookingScreen(
                      therapistId: s.pathParameters['tid']!,
                      rescheduleId: s.uri.queryParameters['reschedule'],
                      slotId: s.uri.queryParameters['slot'],
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: 'appointments',
            pageBuilder: (_, s) => _tab(s, AppointmentsScreen(showPast: s.uri.queryParameters['tab'] == 'past')),
            routes: [
              GoRoute(
                path: ':aid',
                builder: (_, s) => AppointmentDetailScreen(appointmentId: s.pathParameters['aid']!),
                routes: [
                  GoRoute(
                    path: 'pay',
                    builder: (_, s) => PayScreen(appointmentId: s.pathParameters['aid']!),
                  ),
                  GoRoute(
                    path: 'precall',
                    builder: (_, s) => PreCallScreen(appointmentId: s.pathParameters['aid']!),
                  ),
                  GoRoute(
                    path: 'call',
                    builder: (_, s) => CallScreen(
                      appointmentId: s.pathParameters['aid']!,
                      start: s.extra is CallStart ? s.extra! as CallStart : const CallStart(),
                    ),
                  ),
                  GoRoute(
                    path: 'rate',
                    builder: (_, s) => RatingScreen(appointmentId: s.pathParameters['aid']!),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(path: 'notifications', builder: (_, _) => const NotificationsScreen()),
          GoRoute(
            path: 'journal',
            pageBuilder: (_, s) => _tab(s, const JournalListScreen()),
            routes: [
              GoRoute(path: 'new', builder: (_, _) => const EntryEditorScreen()),
              GoRoute(path: 'search', builder: (_, _) => const JournalSearchScreen()),
              GoRoute(
                path: 'insights',
                builder: (_, _) => const JournalInsightsScreen(),
                routes: [
                  GoRoute(
                    path: 'entries',
                    builder: (_, s) => JournalSearchScreen(
                      ids: (s.uri.queryParameters['ids'] ?? '').split(',').where((x) => x.isNotEmpty).toList(),
                    ),
                  ),
                ],
              ),
              GoRoute(
                path: 'lock/:mode',
                builder: (_, s) => JournalGate(
                  child: PinScreen(mode: PinMode.values.asNameMap()[s.pathParameters['mode']] ?? PinMode.set),
                ),
              ),
              GoRoute(
                path: ':jid',
                builder: (_, s) => EntryReadScreen(entryId: s.pathParameters['jid']!),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (_, s) => EntryEditorScreen(entryId: s.pathParameters['jid']!),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );

  // The journal PIN is asked every time the journal is opened (Journal spec,
  // "Lock Journal"): leaving it locks it again.
  void relock() {
    final path = router.routerDelegate.currentConfiguration.uri.path;
    if (!path.startsWith('/journal') && ref.read(journalUnlockedProvider)) {
      ref.read(journalUnlockedProvider.notifier).state = false;
    }
  }

  router.routerDelegate.addListener(relock);
  ref.onDispose(() => router.routerDelegate.removeListener(relock));
  return router;
});
