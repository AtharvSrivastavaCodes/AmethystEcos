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

  /// Human-readable file size, for example `2.4 MB`.
  static String fileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final double kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
    final double mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
    final double gb = mb / 1024;
    return '${gb.toStringAsFixed(2)} GB';
  }
}
