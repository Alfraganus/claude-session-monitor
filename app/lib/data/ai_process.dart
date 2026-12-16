import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai_settings.dart';

/// `session_ai` buyrug'ini ishga tushiradi, [input] ni stdin'ga yozadi va chiqargan qatorlarini beradi.
typedef AiRunner = Stream<String> Function(List<String> args, String? input);

/// Foydalanuvchiga ko'rsatsa bo'ladigan xato.
class AiError implements Exception {
  const AiError(this.message);
  final String message;

  @override
  String toString() => message;
}

/// `ai/` papkasidagi Python qismi. U Claude'ni `claude -p` orqali chaqiradi.
class AiProcess {
  AiProcess(this.settings, {AiRunner? run}) : _run = run ?? _start, available = run != null || _command != null;

  final AiSettings settings;
  final AiRunner _run;

  /// AI qismi ilova bilan birga o'rnatilganmi.
  final bool available;

  /// Foydalanuvchi uni yoqqanmi.
  bool get enabled => available && settings.value != null;

  /// O'rnatilgan ilovada `session_ai.exe` yonida turadi. Ishlab chiqishda `ai` papkasidagi Python ishlatiladi:
  /// `--dart-define=AI_DIR=...`. pythonw konsol oynasini ochmaydi.
  static final List<String>? _command = () {
    const dir = String.fromEnvironment('AI_DIR');
    if (dir.isNotEmpty) return ['$dir\\.venv\\Scripts\\pythonw.exe', '-m', 'session_ai'];
    final exe = '${File(Platform.resolvedExecutable).parent.path}\\session_ai\\session_ai.exe';
    return File(exe).existsSync() ? [exe] : null;
  }();

  /// Buyruq natijasi. Yo'l-yo'lakay qadamlarni [onStep] ga beradi, xato bo'lsa [AiError] chiqaradi.
  ///
  /// Jarayon tugashini kutmaydi: u natijadan keyin LangSmith'ga yozuv yuborayotgan bo'lishi mumkin.
  Future<Map<String, dynamic>> call(List<String> args, {void Function(String step)? onStep, String? input}) {
    final result = Completer<Map<String, dynamic>>();
    void fail(Object e) {
      if (e is! AiError) stderr.writeln('session_ai ${args.first}: $e');
      if (result.isCompleted) return;
      result.completeError(switch (e) {
        AiError() => e,
        ProcessException() => const AiError("AI qismi ishga tushmadi. Ilovani qayta o'rnatib ko'ring."),
        _ => const AiError("AI qismi kutilmagan javob qaytardi. Qayta urinib ko'ring."),
      });
    }

    _run(['--source', (settings.value ?? AiSource.claude).name, ...args], input).listen(
      (line) {
        try {
          switch (jsonDecode(line)) {
            case {'step': final String step}:
              onStep?.call(step);
            case {'error': final String error}:
              fail(AiError(error));
            case {'ok': final Map<String, dynamic> ok}:
              if (!result.isCompleted) result.complete(ok);
            default:
              fail(FormatException('kutilmagan qator', line));
          }
        } on FormatException catch (e) {
          fail(e);
        }
      },
      onError: fail,
      onDone: () {
        if (!result.isCompleted) fail(const FormatException('natija kelmadi'));
      },
    );
    return result.future;
  }

  static Stream<String> _start(List<String> args, String? input) async* {
    final [exe, ...prefix] = _command!;
    final process = await Process.start(exe, [...prefix, ...args]);
    if (input != null) process.stdin.writeln(input);
    unawaited(process.stdin.close().catchError((_) {})); // jarayon erta tugagan bo'lishi mumkin
    process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(stderr.write);
    yield* process.stdout.transform(utf8.decoder).transform(const LineSplitter());
  }
}
