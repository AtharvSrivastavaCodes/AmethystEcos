/// Small, dependency-free formatting helpers used across the UI.
abstract final class Format {
  static String clock(DateTime time) {
    final String hour = time.hour.toString().padLeft(2, '0');
    final String minute = time.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  static String day(DateTime time) {
    const List<String> months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${time.day} ${months[time.month - 1]}';
  }

  /// Label for a chat timestamp: time for today, date before that.
  static String messageStamp(DateTime time) {
    final DateTime now = DateTime.now();
    final bool sameDay =
        now.year == time.year && now.month == time.month && now.day == time.day;
    return sameDay ? clock(time) : '${day(time)} · ${clock(time)}';
  }

  static String remaining(DateTime until) {
    final Duration left = until.difference(DateTime.now());
    if (left.isNegative) return 'expired';
    if (left.inHours >= 1) return '${left.inHours}h left';
    if (left.inMinutes >= 1) return '${left.inMinutes}m left';
    return 'under a minute';
  }

  static String memberCount(int count) =>
      count == 1 ? '1 member' : '$count members';
}
