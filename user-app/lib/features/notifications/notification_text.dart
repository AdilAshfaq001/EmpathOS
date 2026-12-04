import 'package:flutter/material.dart';

import '../../data/models.dart';

/// What each backend notification type means for the client (api/app/appointments.py).
String notificationText(AppNotification n) {
  final p = n.payload;
  final when = (p['when'] as String?)?.trim() ?? '';
  final on = when.isEmpty ? '' : ' on $when';
  String name(String key, String fallback) {
    final v = (p[key] as String?)?.trim() ?? '';
    return v.isEmpty ? fallback : v;
  }

  switch (n.type) {
    case 'booking_accepted':
      return '${name('therapist', 'Your therapist')} confirmed your session$on.';
    case 'booking_rejected':
      final msg = (p['message'] as String?)?.trim() ?? '';
      return "Your request$on wasn't accepted.${msg.isEmpty ? '' : ' “$msg”'}";
    case 'appointment_cancelled':
      final reason = (p['reason'] as String?)?.trim() ?? '';
      if (p['by'] != 'therapist') return 'Your session$on was cancelled.';
      return 'Your therapist cancelled the session$on${reason.isEmpty ? '.' : ': “$reason”'}';
    case 'appointment_expired':
      return "Your request$on was cancelled because the therapist didn't reply in time.";
    case 'appointment_reminder':
      final who = name('with', 'your therapist');
      if (p['kind'] != 'soon') return 'Reminder: your session with $who is$on.';
      final at = when.isEmpty ? '' : ' ($when)';
      return p['mode'] == 'in_person'
          ? 'Your in-person session with $who starts soon$at.'
          : 'Your video session with $who starts soon$at. You can join from the appointment.';
    case 'appointment_no_show':
      return switch (p['noShowBy']) {
        'user' => 'Your session$on was marked as missed.',
        'therapist' => "Your therapist didn't join the session$on, so it was marked as missed.",
        _ => 'Nobody joined the session$on.',
      };
    case 'session_ended':
      return 'Your session with ${name('therapist', 'your therapist')} has ended. How did it go?';
    default:
      return "There's an update about your appointment.";
  }
}

IconData notificationIcon(String type) => switch (type) {
      'booking_accepted' => Icons.event_available_outlined,
      'booking_rejected' || 'appointment_cancelled' || 'appointment_expired' => Icons.event_busy_outlined,
      'appointment_reminder' => Icons.alarm_outlined,
      'session_ended' => Icons.check_circle_outline,
      _ => Icons.notifications_none,
    };

/// Where tapping a notification goes.
String? notificationTarget(AppNotification n) {
  final aid = n.appointmentId;
  if (aid == null) return null;
  return n.type == 'session_ended' ? '/appointments/$aid/rate' : '/appointments/$aid';
}
