import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// installer\build_installer.ps1 beradi. Oddiy `flutter run` da bo'sh, unda yangilanish tekshirilmaydi.
const appVersion = String.fromEnvironment('APP_VERSION');

/// Oxirgi relizga biriktirilgan fayl. GitHub API emas: u bir manzildan soatiga 60 ta so'rov bilan
/// cheklangan va tez-tez 403 qaytaradi.
const _githubFeed = 'https://github.com/Alfraganus/claude-session-monitor/releases/latest/download/latest.json';

/// Yangilanishni mahalliy serverda sinash uchun, faqat yig'ish paytida beriladi.
const _testFeed = String.fromEnvironment('UPDATE_FEED');

/// Yuklab olingan va tekshirilgan, o'rnatishga tayyor versiya.
class Update {
  const Update(this.version, this.installer);
  final String version;
  final File installer;
}

/// GitHub Releases'dagi yangi versiyani fonda yuklab oladi.
/// Qiymati null bo'lmasa, yangilanish o'rnatishga tayyor.
class Updater extends ValueNotifier<Update?> {
  Updater() : super(null);

  Timer? _timer;
  bool _checking = false;

  /// Faqat installer bilan o'rnatilgan nusxa o'zini yangilaydi.
  void start() {
    final uninstaller = File('${File(Platform.resolvedExecutable).parent.path}\\unins000.exe');
    if (appVersion.isEmpty || !uninstaller.existsSync()) return;
    check();
    _timer = Timer.periodic(const Duration(hours: 6), (_) => check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> check() async {
    if (_checking) return;
    _checking = true;
    final client = HttpClient()
      ..userAgent = 'session-monitor'
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final feed = _testFeed.isEmpty ? _githubFeed : _testFeed;
      final release = parseRelease(
        jsonDecode(utf8.decode(await _get(client, Uri.parse(feed)))),
        allowAnyHost: _testFeed.isNotEmpty,
      );
      if (release == null || !isNewer(release.version, value?.version ?? appVersion)) return;
      final bytes = await _get(client, release.url);
      if (sha256.convert(bytes).toString() != release.sha256) {
        throw const FormatException('installer sha256 mos kelmadi');
      }
      value = Update(release.version, await _save(release.version, bytes));
    } catch (e) {
      stderr.writeln('Yangilanish tekshirilmadi: $e'); // internet yo'q bo'lishi mumkin, keyingi safar
    } finally {
      client.close(force: true);
      _checking = false;
    }
  }

  /// O'rnatuvchini ishga tushiradi. Shundan keyin ilova darhol yopilishi kerak.
  static Future<void> install(Update update, {required bool relaunch}) => Process.start(update.installer.path, [
    '/VERYSILENT',
    '/SUPPRESSMSGBOXES',
    '/NORESTART',
    '/FORCECLOSEAPPLICATIONS',
    if (relaunch) '/RELAUNCH=1',
  ], mode: ProcessStartMode.detached);

  Future<List<int>> _get(HttpClient client, Uri url) async {
    final response = await (await client.getUrl(url)).close();
    if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}', uri: url);
    final bytes = BytesBuilder(copy: false);
    await response.timeout(const Duration(seconds: 60)).forEach(bytes.add);
    return bytes.takeBytes();
  }

  Future<File> _save(String version, List<int> bytes) async {
    final dir = Directory('${Directory.systemTemp.path}\\session_monitor_update');
    // Oldingi yangilanishdan qolgan fayllar
    if (dir.existsSync()) await dir.delete(recursive: true);
    await dir.create();
    final file = File('${dir.path}\\setup-$version.exe');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }
}

typedef Release = ({String version, Uri url, String sha256});

/// latest.json dan (tuzilishi GitHub API javobi kabi) installerni topadi. Nazorat yig'indisi yo'q yoki manzili begona bo'lsa, null.
@visibleForTesting
Release? parseRelease(Object? json, {bool allowAnyHost = false}) {
  if (json is! Map || json['assets'] is! List) return null;
  final version = RegExp(r'^v?(\d+\.\d+\.\d+)$').firstMatch('${json['tag_name']}')?[1];
  if (version == null) return null;
  for (final asset in (json['assets'] as List).whereType<Map>()) {
    if (!'${asset['name']}'.endsWith('-$version-x64.exe')) continue;
    final url = Uri.tryParse('${asset['browser_download_url']}');
    final hash = RegExp(r'^sha256:([0-9a-f]{64})$').firstMatch('${asset['digest']}')?[1];
    if (url == null || hash == null) return null;
    if (!allowAnyHost && (url.scheme != 'https' || url.host != 'github.com')) return null;
    return (version: version, url: url, sha256: hash);
  }
  return null;
}

@visibleForTesting
bool isNewer(String candidate, String current) {
  final a = candidate.split('.').map(int.parse).toList(), b = current.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}
