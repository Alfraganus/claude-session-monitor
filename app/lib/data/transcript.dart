import 'dart:convert';

import 'session.dart';

const _maxPrompts = 50;

/// Bitta sessiyaning suhbat yozuvidan (jsonl) yig'ilgan holat.
class Transcript {
  final prompts = <Prompt>[];
  final pending = <String, String?>{}; // javobi kelmagan tool'lar: id -> foydalanuvchiga savol
  String? title, cwd, entrypoint, activity, recap, ask, error, reply;
  String? closingQuestion; // javob savol bilan tugagan bo'lsa, o'sha savol
  int lastAt = 0;
  List<PlanStep>? plan;
  bool planFresh = false;
  bool interrupted = false;

  void apply(Map<String, dynamic> d) {
    final type = d['type'];
    if (type == 'custom-title') {
      title = clip(_str(d['customTitle']), 120);
      return;
    }
    if (d['isSidechain'] == true) return;
    final at = DateTime.tryParse(_str(d['timestamp']))?.millisecondsSinceEpoch ?? 0;

    if (type == 'attachment') {
      // Sessiya ishlab turganda yuborilgan xabar
      final a = d['attachment'];
      if (a is Map && a['type'] == 'queued_command' && a['commandMode'] == 'prompt' && _human(a) && a['isMeta'] != true) {
        _addPrompt(_textOf(a['prompt']), at);
      }
      return;
    }
    if (type != 'user' && type != 'assistant') return;

    if (at > lastAt) lastAt = at;
    cwd = d['cwd'] as String? ?? cwd;
    entrypoint = d['entrypoint'] as String? ?? entrypoint;
    final message = d['message'];
    final content = message is Map ? message['content'] : null;
    type == 'user' ? _applyUser(d, content, at) : _applyAssistant(d, content);
  }

  void _applyUser(Map<String, dynamic> d, Object? content, int at) {
    final results = _blocks(content).where((b) => b['type'] == 'tool_result').toList();
    for (final r in results) {
      pending.remove(r['tool_use_id']);
    }
    if (results.isNotEmpty || !_human(d) || d['isMeta'] == true || d['isCompactSummary'] == true) return;
    final raw = _textOf(content);
    if (raw.startsWith('[Request interrupted')) {
      pending.clear();
      interrupted = true;
    }
    _addPrompt(raw, at);
  }

  void _applyAssistant(Map<String, dynamic> d, Object? content) {
    if (content is! List) return;
    error = d['isApiErrorMessage'] == true ? clip(_textOf(content), 200) : null;
    for (final b in _blocks(content)) {
      if (b['type'] == 'text') {
        final text = plainText(_str(b['text']));
        if (text.isNotEmpty) {
          reply = clip(text, 1500);
          closingQuestion = questionAtEnd(text);
        }
      }
      if (b['type'] != 'tool_use') continue;
      final name = _str(b['name']);
      final input = b['input'] is Map ? b['input'] as Map : const {};
      if (name.endsWith('__update_plan')) {
        _applyPlan(input);
      } else if (name == 'TodoWrite') {
        _applyPlan({'items': input['todos']});
      } else if (name.endsWith('__wrap_up')) {
        recap = _optional(input['recap']);
        ask = _optional(input['ask']);
        plan = plan?.map((s) => s.withStatus(StepStatus.completed)).toList();
      } else {
        closingQuestion = null; // savoldan keyin ishni davom ettirgan
        activity = describeTool(name, input);
        pending[_str(b['id'])] = _questionOf(name, input);
      }
    }
  }

  void _applyPlan(Map input) {
    final items = input['items'];
    if (items is List) {
      plan = [
        for (final i in items.whereType<Map>())
          PlanStep(clip(_str(i['content']), 200), switch (i['status']) {
            'completed' => StepStatus.completed,
            'in_progress' => StepStatus.inProgress,
            _ => StepStatus.pending,
          }),
      ];
    }
    final p = plan;
    if (p == null) return;
    void set(int i, StepStatus s) {
      if (i >= 0 && i < p.length) p[i] = p[i].withStatus(s);
    }

    if (input['advance'] == true) {
      set(p.indexWhere((s) => s.status == StepStatus.inProgress), StepStatus.completed);
      set(p.indexWhere((s) => s.status == StepStatus.pending), StepStatus.inProgress);
    }
    final done = input['done'];
    if (done is List) {
      for (final n in done.whereType<num>()) {
        set(n.toInt() - 1, StepStatus.completed);
      }
    }
    final start = input['start'];
    if (start is num) set(start.toInt() - 1, StepStatus.inProgress);
    planFresh = true;
  }

  void _addPrompt(String raw, int at) {
    final text = _cleanPrompt(raw);
    if (text.isEmpty || RegExp(r'^<[a-z-]+[ >]').hasMatch(text) || text.startsWith('[Request interrupted')) return;
    prompts.add(Prompt(clip(text, 600), at));
    if (prompts.length > _maxPrompts) prompts.removeAt(0);
    interrupted = false;
    planFresh = false; // eski topshiriqning rejasi yangisiga tegishli emas
    recap = ask = error = activity = reply = closingQuestion = null;
  }

  /// [live] - sessiya jarayoni ochiqmi; [status] va [waitingFor] - shu jarayon yozuvidan.
  (SessionState, String?) stateOf({bool live = false, String? status, String? waitingFor}) {
    final question = pending.values.nonNulls.firstOrNull;
    if (question != null) return (SessionState.waiting, question);
    if (live && status == 'busy') return (SessionState.busy, null);
    if (live && status != null && status != 'idle') {
      return (SessionState.waiting, waitingFor ?? 'Javobingizni kutyapti');
    }
    if (error != null) return (SessionState.waiting, "Xato bilan to'xtadi: $error");
    if (ask != null) return (SessionState.waiting, ask);
    final answered = !interrupted && pending.isEmpty && (recap ?? reply) != null;
    if (answered && closingQuestion != null) return (SessionState.waiting, closingQuestion);
    return (answered ? SessionState.answered : SessionState.unfinished, null);
  }
}

String _str(Object? v) => v is String ? v : '';

String? _optional(Object? v) => v is String && v.trim().isNotEmpty ? clip(plainText(v), 600) : null;

bool _human(Map d) => d['origin'] is! Map || d['origin']['kind'] == 'human';

Iterable<Map> _blocks(Object? content) => content is List ? content.whereType<Map>() : const [];

String _textOf(Object? content) => content is String
    ? content
    : _blocks(content).where((b) => b['type'] == 'text').map((b) => _str(b['text'])).join('\n');

/// Qisqartiradi va buzuq surrogatlarni tozalaydi: Flutter ularni chizolmay xato beradi.
String clip(String s, int n) {
  final cut = s.length > n ? '${s.substring(0, n - 1).trimRight()}…' : s;
  return utf8.decode(utf8.encode(cut));
}

/// Markdown belgilarini olib tashlaydi.
String plainText(String s) => s
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'^```.*$', multiLine: true), '')
    .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
    .replaceAll(RegExp(r'^(\s*)[-*]\s+', multiLine: true), '• ')
    .replaceAll(RegExp(r'\*\*|`'), '')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

/// Matnning oxirgi gapi savol bo'lsa, o'sha gapni qaytaradi.
String? questionAtEnd(String text) {
  final line = text.trimRight().split('\n').last.trim();
  if (!line.endsWith('?')) return null;
  return clip(line.split(RegExp(r'(?<=[.!?])\s+')).last.replaceFirst(RegExp(r'^• '), ''), 300);
}

String _cleanPrompt(String raw) => raw
    .replaceAll(RegExp(r'<system-reminder>[\s\S]*?</system-reminder>'), '')
    .replaceAll(RegExp(r'</?pasted_content[^>]*>'), '')
    .replaceAllMapped(RegExp(r'@"([^"]+)"'), (m) => '@${baseName(m[1])}')
    .trim();

String describeTool(String name, Map input) {
  final file = baseName(input['file_path'] ?? input['notebook_path']);
  String arg(String key, [int max = 80]) => clip(_str(input[key]), max);
  return switch (name) {
    'Bash' || 'PowerShell' => 'Buyruq: ${arg(input['description'] is String ? 'description' : 'command', 140)}',
    'Read' => "O'qiyapti: $file",
    'Edit' || 'NotebookEdit' => "O'zgartiryapti: $file",
    'Write' => 'Yozyapti: $file',
    'Grep' || 'Glob' => 'Qidiryapti: ${arg('pattern')}',
    'WebSearch' => 'Internetdan qidiryapti: ${arg('query')}',
    'WebFetch' => "Sahifa o'qiyapti: ${arg('url')}",
    'Agent' || 'Task' => 'Yordamchi agent: ${arg('description')}',
    'Skill' => 'Skill: ${arg('skill')}',
    _ => name.replaceFirst(RegExp('^mcp__'), '').replaceAll('__', ' › ').replaceAll('_', ' '),
  };
}

/// Foydalanuvchi javobisiz davom etmaydigan tool'lar.
String? _questionOf(String name, Map input) {
  if (name == 'AskUserQuestion') {
    final first = _blocks(input['questions']).firstOrNull;
    return _optional(first?['question']) ?? 'Savol berdi';
  }
  if (name == 'ExitPlanMode') return 'Rejani tasdiqlashingizni kutyapti';
  if (name.endsWith('__start_session') && input['initiation'] == 'offer') {
    return '"${clip(_str(input['title']), 100)}" uchun yangi sessiya ochilsinmi?';
  }
  return null;
}
