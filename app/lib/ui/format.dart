String _two(int n) => '$n'.padLeft(2, '0');

int _minutesSince(int at) => (DateTime.now().millisecondsSinceEpoch - at) ~/ 60000;

String _duration(int minutes) {
  if (minutes < 60) return '$minutes daqiqa';
  if (minutes < 24 * 60) return '${minutes ~/ 60} soat';
  return '${minutes ~/ (24 * 60)} kun';
}

String ago(int at) => _minutesSince(at) < 1 ? 'hozirgina' : '${_duration(_minutesSince(at))} oldin';

String running(int since) => _minutesSince(since) < 1 ? 'hozir boshladi' : '${_duration(_minutesSince(since))}dan beri';

String clock(int at) {
  final d = DateTime.fromMillisecondsSinceEpoch(at), now = DateTime.now();
  final time = '${_two(d.hour)}:${_two(d.minute)}';
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  return switch (days) {
    0 => 'Bugun $time',
    1 => 'Kecha $time',
    _ => '${_two(d.day)}.${_two(d.month)} $time',
  };
}
