import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Claude qaysi hisob orqali chaqiriladi.
enum AiSource {
  /// Kompyuterdagi Claude Code, obuna limitidan.
  claude,

  /// Anthropic API kaliti, API hisobidan.
  api,
}

/// AI yoqilganmi va qaysi hisobdan ishlaydi. Foydalanuvchi o'zi yoqmaguncha null.
/// API kalit bu yerda emas, Windows Credential Manager'da saqlanadi.
class AiSettings extends ValueNotifier<AiSource?> {
  AiSettings(this._file) : super(_read(_file));

  factory AiSettings.forUser() =>
      AiSettings(File('${Platform.environment['USERPROFILE']}\\.claude-session-monitor-ai.json'));

  final File _file;

  static AiSource? _read(File file) {
    try {
      final json = jsonDecode(file.readAsStringSync());
      return json is Map ? AiSource.values.asNameMap()[json['source']] : null;
    } on Exception {
      return null; // hali yoqilmagan
    }
  }

  /// Diskka yozib bo'lmasa [FileSystemException] beradi va sozlama o'zgarmaydi.
  void save(AiSource? source) {
    _file.writeAsStringSync(jsonEncode({'source': source?.name}), flush: true);
    value = source;
  }
}
