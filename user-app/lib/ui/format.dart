import 'package:intl/intl.dart';

/// Dates and times in the device's time zone (the tablet is on Pakistan time).

final _day = DateFormat('EEE d MMM'); // Thu 3 Dec
final _longDay = DateFormat('EEEE d MMMM'); // Thursday 3 December
final _time = DateFormat('h:mm a'); // 5:00 PM
final _month = DateFormat('MMMM y'); // December 2026
final _money = NumberFormat('#,##0');

String fmtDay(DateTime d) => _day.format(d);
String fmtLongDay(DateTime d) => _longDay.format(d);
String fmtTime(DateTime d) => _time.format(d);
String fmtMonth(DateTime d) => _month.format(d);

/// "November"
String fmtMonthOnly(DateTime d) => DateFormat('MMMM').format(d);

/// "Tuesday, 1 December"
String fmtFullDay(DateTime d) => DateFormat('EEEE, d MMMM').format(d);

/// "Thu 3 Dec · 5:00 PM"
String fmtWhen(DateTime d) => '${fmtDay(d)} · ${fmtTime(d)}';

/// "5:00 to 5:50 PM", or "11:30 AM to 12:20 PM" across noon.
String fmtRange(DateTime start, DateTime end) {
  final s = fmtTime(start), e = fmtTime(end);
  final sameHalf = (start.hour < 12) == (end.hour < 12);
  return sameHalf ? '${s.substring(0, s.length - 3)} to $e' : '$s to $e';
}

bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// "Today" / "Tomorrow" / "Fri 4 Dec"
String fmtRelDay(DateTime d, DateTime now) =>
    switch (DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays) {
      0 => 'Today',
      1 => 'Tomorrow',
      _ => fmtDay(d),
    };

/// "Today, 5:00 PM" / "Tomorrow, 11:30 AM" / "Fri 4 Dec, 5:00 PM"
String fmtSoon(DateTime d, DateTime now) => '${fmtRelDay(d, now)}, ${fmtTime(d)}';

/// Inside a sentence: "today, 5:00 PM" / "tomorrow, 11:30 AM" / "Fri 4 Dec, 5:00 PM"
String fmtAt(DateTime d, DateTime now) {
  final s = fmtSoon(d, now);
  return s.startsWith('To') ? 't${s.substring(1)}' : s;
}

/// "23 min" / "2 hrs 5 min" / "3 days 7 hrs"
String fmtSpan(Duration d) {
  if (d.inMinutes < 1) return 'less than a minute';
  if (d.inMinutes < 60) return '${d.inMinutes} min';
  String hrs(int h) => h == 1 ? '1 hr' : '$h hrs';
  if (d.inHours < 48) {
    final m = d.inMinutes % 60;
    return m == 0 ? hrs(d.inHours) : '${hrs(d.inHours)} $m min';
  }
  final h = d.inHours % 24;
  return h == 0 ? '${d.inDays} days' : '${d.inDays} days ${hrs(h)}';
}

String fmtIn(Duration d) => 'in ${fmtSpan(d)}';

/// "2 min ago" / "3 hrs ago" / "Thu 3 Dec"
String fmtAgo(DateTime d, DateTime now) {
  final diff = now.difference(d);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${fmtSpan(Duration(hours: diff.inHours))} ago';
  return fmtDay(d);
}

/// "12:40" or "1:02:05"
String fmtElapsed(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

String fmtFee(int fee) => 'Rs ${_money.format(fee)}';

/// What to call a therapist in a short line: "Dr. Ayesha Khan" -> "Dr. Khan", "Sara Malik" -> "Sara".
String shortName(String name) {
  final words = name.trim().split(RegExp(r'\s+'));
  if (words.length < 2 || name == 'Your therapist') return name;
  return RegExp(r'^(dr|prof)\.?$', caseSensitive: false).hasMatch(words.first)
      ? '${words.first} ${words.last}'
      : words.first;
}

/// Initials for an avatar: "Dr. Ayesha Khan" -> "AK".
String initials(String name) {
  final words = name
      .replaceFirst(RegExp(r'^(dr|prof|mr|ms|mrs)\.?\s+', caseSensitive: false), '')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(w[0]))
      .toList();
  if (words.isEmpty) return name.isEmpty ? '?' : name[0].toUpperCase();
  final first = words.first[0], last = words.length > 1 ? words.last[0] : '';
  return (first + last).toUpperCase();
}
