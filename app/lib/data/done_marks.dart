import 'dart:convert';
import 'dart:io';

import 'session.dart';

/// Foydalanuvchi "yakunlandi" deb belgilagan sessiyalar.
///
/// Belgi oxirgi topshiriq vaqtiga bog'lanadi: sessiyaga yangi topshiriq berilsa, u o'zi bekor bo'ladi.
/// Claude fayllariga tegmaslik uchun alohida faylda saqlanadi.
class DoneMarks {
  DoneMarks(this._file) {
    try {
      final json = jsonDecode(_file.readAsStringSync());
      if (json is Map) {
        for (final MapEntry(:key, :value) in json.entries) {
          if (key is String && value is int) _marks[key] = value;
        }
      }
    } on Exception {
      // fayl hali yo'q yoki buzilgan: belgilarsiz boshlaymiz
    }
  }

  factory DoneMarks.forUser() => DoneMarks(File('${Platform.environment['USERPROFILE']}\\.claude-session-monitor.json'));

  final File _file;
  final _marks = <String, int>{};

  bool contains(Session s) => _marks[s.id] == s.prompts.last.at;

  /// Diskka yozib bo'lmasa [FileSystemException] beradi va belgi o'zgarmaydi.
  void set(Session s, {required bool done}) {
    final next = {..._marks};
    done ? next[s.id] = s.prompts.last.at : next.remove(s.id);
    _file.writeAsStringSync(jsonEncode(next), flush: true);
    _marks
      ..clear()
      ..addAll(next);
  }

  /// Belgilangan sessiyani yakunlangan holatda qaytaradi. Ishlab turgan sessiya belgidan ustun.
  Session apply(Session s) => s.state != SessionState.busy && contains(s) ? s.asDone() : s;
}
