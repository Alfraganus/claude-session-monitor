import 'dart:io';

import 'package:flutter/foundation.dart';

import 'ai_process.dart';
import 'session.dart';
import 'transcript.dart';

class Summary {
  const Summary({required this.asked, required this.done, required this.left});

  factory Summary.fromJson(Map<String, dynamic> json) => Summary(
    asked: plainText(json['asked'] as String),
    done: _points(json['done']),
    left: _points(json['left']),
  );

  static List<String> _points(Object? v) => [for (final s in v as List) plainText(s as String)];

  final String asked;
  final List<String> done, left;
}

sealed class SummaryState {}

class SummaryLoading extends SummaryState {
  SummaryLoading([this.checking = false]);

  /// Xulosa yozilgan, endi suhbat bilan solishtirilyapti.
  final bool checking;
}

class SummaryFailed extends SummaryState {
  SummaryFailed(this.message);
  final String message;
}

class SummaryReady extends SummaryState {
  SummaryReady(this.summary, {required this.finished, required this.reason, required this.since, this.awaiting = false, this.confirmed});

  factory SummaryReady.fromJson(Map<String, dynamic> json) {
    final verdict = json['verdict'] as Map<String, dynamic>;
    return SummaryReady(
      Summary.fromJson(json['summary'] as Map<String, dynamic>),
      finished: verdict['finished'] as bool,
      reason: plainText(verdict['reason'] as String),
      since: json['since'] as int,
      awaiting: json['awaiting'] as bool,
      confirmed: json['confirmed'] as bool?,
    );
  }

  final Summary summary;

  /// AI fikri: so'ralgan ish tugaganmi va nega.
  final bool finished;
  final String reason;

  /// Xulosa suhbatning qaysi holatiga yozilgan.
  final int since;

  /// Graf "tugadimi" savoliga foydalanuvchi javobini kutyapti.
  final bool awaiting;
  final bool? confirmed;

  SummaryReady answered(bool confirmed) =>
      SummaryReady(summary, finished: finished, reason: reason, since: since, confirmed: confirmed);

  /// Xulosadan keyin suhbat davom etganmi.
  bool isStale(Session s) => s.since != since;
}

/// Sessiyalarga AI xulosa yozdiradi.
///
/// Faqat foydalanuvchi tugmani bosganda ishlaydi, chunki har bir xulosa Claude limitidan yechiladi.
/// Natijalarni Python qismi saqlaydi, [load] ularni ilova ochilganda qaytaradi.
class Summarizer extends ChangeNotifier {
  Summarizer(this._ai);

  final AiProcess _ai;
  final _states = <String, SummaryState>{};

  bool get available => _ai.available;

  SummaryState? of(Session s) => _states[s.id];

  Future<void> load() async {
    if (!_ai.enabled) return;
    try {
      final saved = await _ai.call(['list']);
      for (final MapEntry(:key, :value) in saved.entries) {
        _states.putIfAbsent(key, () => SummaryReady.fromJson(value as Map<String, dynamic>));
      }
      notifyListeners();
    } on AiError catch (e) {
      stderr.writeln("Oldingi xulosalar o'qilmadi: $e");
    }
  }

  Future<void> summarize(Session s) async {
    final file = s.file;
    if (file == null || of(s) is SummaryLoading) return;
    _set(s, SummaryLoading());
    try {
      final result = await _ai.call(
        ['check', s.id, file, '--since', '${s.since}'],
        onStep: (step) => _set(s, SummaryLoading(step == 'check')),
      );
      _set(s, SummaryReady.fromJson(result));
    } on AiError catch (e) {
      _set(s, SummaryFailed(e.message));
    }
  }

  /// Foydalanuvchi fikrini grafga qaytaradi: savolga javobi yoki AI "tugamagan" degan ishni yakunlagani.
  /// AI hukmining aniqligi shu javoblar bilan o'lchanadi. Xulosa eskirgan bo'lsa, hech narsa qilmaydi.
  Future<void> answer(Session s, {required bool finished}) async {
    final state = of(s);
    if (state is! SummaryReady || state.confirmed == finished || state.isStale(s)) return;
    _set(s, state.answered(finished));
    try {
      await _ai.call(['answer', s.id, finished ? 'yes' : 'no']);
    } on AiError catch (e) {
      stderr.writeln('Javob saqlanmadi: $e'); // ilova qayta ochilganda savol yana chiqadi
    }
  }

  void _set(Session s, SummaryState state) {
    _states[s.id] = state;
    notifyListeners();
  }
}
