import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'session.dart';
import 'transcript.dart';
import 'win32.dart';

/// Claude Code sessiyalarini diskdan o'qiydi. Hech narsa yozmaydi.
///   `~/.claude/sessions/PID.json`     - ochiq jarayonlar va ularning holati
///   `~/.claude/projects/*/ID.jsonl`   - suhbat yozuvi
///   `Claude/claude-code-sessions`     - desktop ilovadagi nom, arxiv belgisi va havola id'si
class Store {
  Store({Map<String, String>? environment}) : _env = environment ?? Platform.environment;

  final Map<String, String> _env;
  final _files = <String, _Log>{};
  final _desktop = <String, (DateTime, Map<String, dynamic>)>{};
  var _desktopDirs = <String>[];
  var _desktopById = <String, Map<String, dynamic>>{};
  var _lastDiscover = DateTime(0);

  late final _days = int.tryParse(_env['MONITOR_DAYS'] ?? '') ?? 7;
  late final _claudeDir = _env['CLAUDE_CONFIG_DIR'] ?? '${_env['USERPROFILE']}\\.claude';

  DateTime get _since => DateTime.now().subtract(Duration(days: _days));

  List<Session> snapshot() {
    final live = _readProcesses();
    final fullScan =
        live.keys.any((id) => !_files.containsKey(id)) ||
        DateTime.now().difference(_lastDiscover) > const Duration(seconds: 5);
    if (fullScan) {
      _discover(live.keys.toSet());
      _lastDiscover = DateTime.now();
    }
    if (fullScan) _desktopById = _readDesktop();
    final since = _since.millisecondsSinceEpoch;
    final out = <Session>[];
    for (final MapEntry(key: id, value: log) in _files.entries) {
      try {
        // Yopiq sessiyaga yozilmaydi, uni har soniyada tekshirish shart emas
        if (fullScan || live.containsKey(id)) log.tail();
      } on FileSystemException {
        // fayl band yoki o'chirilgan, keyingi safar
      }
      final t = log.transcript;
      final proc = live[id];
      final meta = _desktopById[id];
      if (meta?['isArchived'] == true || t.prompts.isEmpty) continue;
      if (proc == null && t.lastAt < since) continue;
      final automated = meta == null && (t.entrypoint?.startsWith('sdk') ?? false);
      var (state, reason) = t.stateOf(
        live: proc != null,
        status: _string(proc?['status']),
        waitingFor: _string(proc?['waitingFor']),
      );
      if (automated && proc == null && state == SessionState.waiting) {
        // Skript sessiyasi tugagan: savoliga javob beradigan odam yo'q
        (state, reason) = (t.error == null ? SessionState.answered : SessionState.unfinished, null);
      }
      final busy = state == SessionState.busy;
      final desktopId = _string(meta?['sessionId']);
      out.add(
        Session(
          id: id,
          title: clip(
            _string(meta?['title']) ?? _string(proc?['name']) ?? t.title ?? t.prompts.first.text.replaceAll('\n', ' '),
            90,
          ),
          cwd: _string(proc?['cwd']) ?? t.cwd ?? '',
          state: state,
          reason: reason,
          open: proc != null,
          automated: automated,
          since: busy ? t.prompts.last.at : t.lastAt,
          activity: busy ? t.activity : null,
          plan: t.planFresh ? t.plan : null,
          result: busy ? null : t.recap ?? t.reply,
          prompts: t.prompts,
          link: desktopId == null ? null : 'claude://claude.ai/epitaxy/$desktopId',
          file: log.path,
        ),
      );
    }
    return out..sort((a, b) => b.since.compareTo(a.since));
  }

  void _discover(Set<String> liveIds) {
    for (final dir in _list('$_claudeDir\\projects')) {
      for (final path in _list(dir)) {
        if (!path.endsWith('.jsonl')) continue;
        final name = baseName(path);
        final id = name.substring(0, name.length - 6);
        if (_files.containsKey(id)) continue;
        if (liveIds.contains(id) || FileStat.statSync(path).modified.isAfter(_since)) _files[id] = _Log(path);
      }
    }
    final roots = [
      if (_env['APPDATA'] case final roaming?) '$roaming\\Claude',
      if (_env['LOCALAPPDATA'] case final local?) ..._list('$local\\Claude-Data'),
    ];
    _desktopDirs = [for (final r in roots) ..._list('$r\\claude-code-sessions').expand(_list)];
  }

  Map<String, Map<String, dynamic>> _readDesktop() {
    final byId = <String, Map<String, dynamic>>{};
    for (final path in _desktopDirs.expand(_list)) {
      if (!RegExp(r'^local_.*\.json$').hasMatch(baseName(path))) continue;
      final modified = FileStat.statSync(path).modified;
      var entry = _desktop[path];
      if (entry == null || entry.$1 != modified) {
        final json = _readJson(path);
        if (json != null) {
          const keep = {'sessionId', 'cliSessionId', 'title', 'isArchived'};
          entry = _desktop[path] = (modified, json..removeWhere((k, _) => !keep.contains(k)));
        }
      }
      final id = _string(entry?.$2['cliSessionId']);
      if (id != null) byId[id] = entry!.$2;
    }
    return byId;
  }

  Map<String, Map<String, dynamic>> _readProcesses() {
    final live = <String, Map<String, dynamic>>{};
    for (final path in _list('$_claudeDir\\sessions')) {
      if (!RegExp(r'^\d+\.json$').hasMatch(baseName(path))) continue;
      final p = _readJson(path);
      final id = _string(p?['sessionId']);
      final pid = p?['pid'];
      if (id == null || pid is! int) continue;
      if (isProcessAlive(pid, startTime: int.tryParse('${p!['procStart']}'))) live[id] = p;
    }
    return live;
  }
}

/// Suhbat fayli: har safar faqat oxiriga qo'shilgan qismi o'qiladi.
class _Log {
  _Log(this.path);

  static const _chunk = 4 << 20;
  static final _decoder = utf8.decoder.fuse(json.decoder);

  final String path;
  Transcript transcript = Transcript();
  int _offset = 0;
  Uint8List _rest = Uint8List(0); // yarim yozilgan oxirgi qator

  void tail() {
    final size = FileStat.statSync(path).size;
    if (size < 0 || size == _offset) return;
    if (size < _offset) {
      _offset = 0;
      _rest = Uint8List(0);
      transcript = Transcript();
    }
    final file = File(path).openSync();
    try {
      file.setPositionSync(_offset);
      while (_offset < size) {
        final bytes = file.readSync(_chunk);
        if (bytes.isEmpty) break;
        _offset += bytes.length;
        _feed(bytes);
      }
    } finally {
      file.closeSync();
    }
  }

  void _feed(Uint8List bytes) {
    final data = _rest.isEmpty ? bytes : (BytesBuilder(copy: false)..add(_rest)..add(bytes)).takeBytes();
    var start = 0;
    for (int end; (end = data.indexOf(10, start)) >= 0; start = end + 1) {
      if (end == start) continue;
      try {
        final line = _decoder.convert(Uint8List.sublistView(data, start, end));
        if (line is Map<String, dynamic>) transcript.apply(line);
      } on FormatException {
        // buzilgan qator
      } on TypeError {
        // kutilmagan format
      }
    }
    _rest = Uint8List.fromList(Uint8List.sublistView(data, start));
  }
}

String? _string(Object? v) => v is String && v.isNotEmpty ? v : null;

List<String> _list(String dir) {
  try {
    return [for (final e in Directory(dir).listSync(followLinks: false)) e.path];
  } on FileSystemException {
    return const [];
  }
}

Map<String, dynamic>? _readJson(String path) {
  try {
    final v = jsonDecode(File(path).readAsStringSync());
    return v is Map<String, dynamic> ? v : null;
  } on Exception {
    return null; // yozilayotgan fayl
  }
}

/// Diskni alohida isolate'da kuzatadi, interfeys qotmaydi. Faqat o'zgarish bo'lsa xabar beradi.
Stream<List<Session>> watchSessions() {
  final port = ReceivePort();
  Isolate.spawn(_watch, port.sendPort);
  return port.cast<List<Session>>();
}

Future<void> _watch(SendPort out) async {
  final store = Store();
  int? last;
  while (true) {
    try {
      final sessions = store.snapshot();
      final signature = Object.hashAll(sessions.map((s) => s.signature));
      if (signature != last) {
        last = signature;
        out.send(sessions);
      }
    } catch (e, st) {
      stderr.writeln('$e\n$st'); // bitta xato kuzatuvni to'xtatmasin
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}
