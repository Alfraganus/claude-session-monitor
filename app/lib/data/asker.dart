import 'package:flutter/foundation.dart';

import 'ai_process.dart';
import 'transcript.dart';

/// Javob olingan sessiya.
class Source {
  const Source({required this.id, required this.title, required this.cwd, required this.at});

  factory Source.fromJson(Map<String, dynamic> json) => Source(
    id: json['session'] as String,
    title: clip(json['title'] as String, 90),
    cwd: json['cwd'] as String,
    at: json['at'] as int,
  );

  final String id, title, cwd;
  final int at;
}

sealed class AskState {
  const AskState(this.question);
  final String question;
}

class Asking extends AskState {
  const Asking(super.question, [this.step]);

  /// Python qismidagi qadam nomi: sync, plan, search, answer.
  final String? step;
}

class Asked extends AskState {
  const Asked(super.question, this.answer, this.sources);
  final String answer;
  final List<Source> sources;
}

class AskFailed extends AskState {
  const AskFailed(super.question, this.message);
  final String message;
}

/// Hamma eski sessiyalar bo'yicha savol-javob. Oxirgi savol va javobini eslab turadi.
class Asker extends ValueNotifier<AskState?> {
  Asker(this._ai) : super(null);

  final AiProcess _ai;
  var _latest = 0;

  Future<void> ask(String question) async {
    // Javobi tayyor yoki kelayotgan savol qayta so'ralmaydi
    if (value?.question == question && value is! AskFailed) return;
    final id = ++_latest;
    void show(AskState state) {
      if (id == _latest) value = state; // keyinroq berilgan savol ustun
    }

    show(Asking(question));
    try {
      final json = await _ai.call(['ask', '--', question], onStep: (step) => show(Asking(question, step)));
      show(
        Asked(question, plainText(json['answer'] as String), [
          for (final s in json['sources'] as List) Source.fromJson(s as Map<String, dynamic>),
        ]),
      );
    } on AiError catch (e) {
      show(AskFailed(question, e.message));
    }
  }
}
