import '../../data/models.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';

/// What each backend notification type means for the client (api/app/booking.py
/// and appointments.py).
String notificationText(AppNotification n) {
  final p = n.payload;
  final when = (p['when'] as String?)?.trim() ?? '';
  final on = when.isEmpty ? '' : ' on $when';
  String name(String key, String fallback) {
    final v = (p[key] as String?)?.trim() ?? '';
    return v.isEmpty ? fallback : v;
  }

  final therapist = name('therapist', 'Your therapist');
  final message = (p['message'] as String?)?.trim() ?? '';
  final said = message.isEmpty ? '' : ' “$message”';
  final amount = (p['amount'] as num?)?.toInt() ?? 0;
  final refund = amount == 0 ? '' : ' ${fmtFee(amount)} is being refunded.';
  final percent = (p['percent'] as num?)?.toInt() ?? 0;
  final back = percent == 100 ? 'a full refund' : '$percent% back';
  final times = p['count'] == 1 ? 'another time' : 'other times';

  switch (n.type) {
    case 'booking_accepted':
      final payBy = (p['payBy'] as String?) ?? '';
      return '$therapist accepted your request$on. Pay${payBy.isEmpty ? '' : ' by $payBy'} to book it.';
    case 'booking_rejected':
      return "$therapist couldn't take your request$on. Nothing was charged.$said";
    case 'booking_offer':
      return "$therapist can't do ${when.isEmpty ? 'that time' : when}, but offered $times.$said";
    case 'appointment_expired':
      return "$therapist didn't reply in time, so your request$on was closed. Nothing was charged.";
    case 'payment_expired':
      return "Your session$on wasn't paid in time, so the time was released. Nothing was charged.";
    case 'offer_ended':
      return p['change'] == true
          ? 'The new times $therapist offered have passed. Your session stays$on.'
          : 'The times $therapist offered have passed, so your request was closed. Nothing was charged.';
    case 'offer_withdrawn':
      return '$therapist withdrew the times they offered. Nothing was charged.';
    case 'acceptance_withdrawn':
      return "$therapist can't take the session$on after all. Nothing was charged.";
    case 'move_accepted':
      return '$therapist accepted your new time. Your session is now$on.';
    case 'move_rejected':
      final why = p['timeout'] == true ? "didn't answer your reschedule request" : "couldn't reschedule your session";
      return '$therapist $why, so it stays$on. You can cancel for $back in the next 2 hours.$said';
    case 'move_offer':
      return "$therapist can't do the time you asked for, but offered $times.$said";
    case 'move_offer_withdrawn':
      return '$therapist withdrew the new times. Your session stays$on.'
          '${p['by'] == 'user' && percent > 0 ? ' You can cancel for $back in the next 2 hours.' : ''}';
    case 'therapist_move':
      return '$therapist needs to reschedule your session$on. Pick a new time or get a full refund.$said';
    case 'appointment_cancelled':
      final reason = (p['reason'] as String?)?.trim() ?? '';
      if (p['by'] != 'therapist') return 'Your session$on was cancelled.$refund';
      return '$therapist had to cancel your session$on.$refund${reason.isEmpty ? '' : ' “$reason”'}';
    case 'therapist_license':
      return "$therapist's registration is being renewed. Your session$on still goes ahead, and you can cancel or "
          'reschedule it as usual.';
    case 'appointment_reminder':
      final who = name('with', 'your therapist');
      if (p['kind'] != 'soon') return 'Reminder: your session with $who is$on.';
      return 'Your session with $who starts soon${when.isEmpty ? '' : ' ($when)'}. You can join from the session page.';
    case 'appointment_no_show':
      return switch (p['noShowBy']) {
        'user' => 'You missed your session$on.',
        'therapist' => "$therapist didn't join your session$on. We're sorry.$refund",
        'both' => 'Nobody joined the session$on.$refund',
        _ => "Something went wrong on our side during your session$on.$refund",
      };
    case 'session_ended' when p['early'] is num:
      final back = (p['refund'] as num?)?.toInt() ?? 0;
      return '${name('therapist', 'Your therapist')} left your session ${p['early']} min early.'
          '${back == 0 ? '' : ' ${fmtFee(back)} is being refunded for the time you missed.'}';
    case 'session_ended':
      return 'Your session with ${name('therapist', 'your therapist')} has ended. How did it go?';
    default:
      return "There's an update about your session.";
  }
}

Ic notificationIcon(String type) => switch (type) {
      'booking_accepted' || 'move_accepted' => Ic.check,
      'booking_offer' || 'move_offer' || 'therapist_move' => Ic.refresh,
      'booking_rejected' ||
      'appointment_cancelled' ||
      'appointment_expired' ||
      'payment_expired' ||
      'offer_ended' ||
      'offer_withdrawn' ||
      'acceptance_withdrawn' =>
        Ic.close,
      'appointment_reminder' => Ic.clock,
      'session_ended' => Ic.star,
      _ => Ic.bell,
    };

/// Where tapping a notification goes.
String? notificationTarget(AppNotification n) {
  final aid = n.appointmentId;
  if (aid == null) return null;
  return n.type == 'session_ended' ? '/appointments/$aid/rate' : '/appointments/$aid';
}
