import 'package:flutter_test/flutter_test.dart';
import 'package:session_monitor/data/session.dart';
import 'package:session_monitor/data/transcript.dart';

const ts = '2026-01-01T00:00:00.000Z';

Map<String, dynamic> user(Object content, [Map<String, dynamic> extra = const {}]) => {
  'type': 'user',
  'timestamp': ts,
  'message': {'content': content},
  ...extra,
};

Map<String, dynamic> tool(String id, String name, [Map<String, dynamic> input = const {}]) => {
  'type': 'assistant',
  'timestamp': ts,
  'message': {
    'content': [
      {'type': 'tool_use', 'id': id, 'name': name, 'input': input},
    ],
  },
};

Map<String, dynamic> result(String id) => user([
  {'type': 'tool_result', 'tool_use_id': id, 'content': 'ok'},
]);

Transcript run(List<Map<String, dynamic>> entries) {
  final t = Transcript();
  entries.forEach(t.apply);
  return t;
}

void main() {
  test("faqat odam yozgan xabar topshiriq bo'ladi", () {
    final t = run([
      user('birinchi ish'),
      user('ichki', {'isMeta': true}),
      user('<command-name>/clear</command-name>'),
      user('boshqa sessiyadan', {'origin': {'kind': 'peer'}}),
      user('[Request interrupted by user]'),
      user('yordamchi', {'isSidechain': true}),
      user([{'type': 'text', 'text': 'ikkinchi ish'}], {'origin': {'kind': 'human'}}),
    ]);
    expect(t.prompts.map((p) => p.text), ['birinchi ish', 'ikkinchi ish']);
  });

  test("band / ishi chala to'xtagan", () {
    final t = run([user('ish'), tool('a', 'Bash', {'description': 'Run tests'})]);
    expect(t.activity, 'Buyruq: Run tests');
    expect(t.stateOf(live: true, status: 'busy').$1, SessionState.busy);
    expect(t.stateOf(live: true, status: 'idle').$1, SessionState.unfinished);
    expect(t.stateOf().$1, SessionState.unfinished);
  });

  test('javobsiz savol kutish holatini beradi, javobdan keyin davom etadi', () {
    final t = run([
      user('ish'),
      tool('q', 'AskUserQuestion', {'questions': [{'question': 'Qaysi biri?'}]}),
    ]);
    expect(t.stateOf(live: true, status: 'busy'), (SessionState.waiting, 'Qaysi biri?'));
    t.apply(result('q'));
    expect(t.stateOf(live: true, status: 'busy').$1, SessionState.busy);
  });

  test('wrap_up savoli yangi topshiriqqacha turadi', () {
    final t = run([
      user('ish'),
      tool('w', 'mcp__ccd_turn__wrap_up', {'recap': 'Tayyor', 'ask': 'Commit qilaymi?'}),
    ]);
    expect(t.stateOf(live: true, status: 'idle'), (SessionState.waiting, 'Commit qilaymi?'));
    t.apply(user('ha'));
    expect(t.stateOf(live: true, status: 'idle').$1, SessionState.unfinished);
  });

  test('reja qadamlari', () {
    const plan = 'mcp__ccd_turn__update_plan';
    const s = StepStatus.values; // pending, inProgress, completed
    final t = run([
      user('ish'),
      tool('1', plan, {
        'items': [
          {'content': 's0', 'status': 'in_progress'},
          {'content': 's1', 'status': 'pending'},
          {'content': 's2', 'status': 'pending'},
        ],
      }),
      tool('2', plan, {'advance': true}),
    ]);
    expect(t.plan!.map((i) => i.status), [s[2], s[1], s[0]]);
    t.apply(tool('3', plan, {'done': [2], 'start': 3}));
    expect(t.plan!.map((i) => i.status), [s[2], s[2], s[1]]);
    t.apply(user('yangi ish'));
    expect(t.planFresh, isFalse);
  });

  test("javob berilgan ish tayyor, to'xtatilgani chala", () {
    final reply = {
      'type': 'assistant',
      'timestamp': ts,
      'message': {
        'content': [
          {'type': 'text', 'text': 'Tayyor'},
        ],
      },
    };
    expect(run([user('ish'), reply]).stateOf().$1, SessionState.answered);
    expect(run([user('ish'), reply, tool('a', 'Bash')]).stateOf().$1, SessionState.unfinished);
    expect(run([user('ish'), reply, user('[Request interrupted by user]')]).stateOf().$1, SessionState.unfinished);
    expect(run([user('ish'), reply, user('yangi ish')]).stateOf().$1, SessionState.unfinished);
  });

  test('savol bilan tugagan javob foydalanuvchini kutadi', () {
    Map<String, dynamic> reply(String text) => {
      'type': 'assistant',
      'timestamp': ts,
      'message': {
        'content': [
          {'type': 'text', 'text': text},
        ],
      },
    };
    final t = run([user('plan ber'), reply('Reja tayyor.\n\nManba: bank.uz. **1-bosqichni boshlaymi?**')]);
    expect(t.stateOf(), (SessionState.waiting, '1-bosqichni boshlaymi?'));
    t.apply(user('ha'));
    t.apply(reply("Nega bunday? Chunki kesh eskirgan edi. Tuzatildi."));
    expect(t.stateOf().$1, SessionState.answered);
  });

  test('qisqartirish emojini yarmidan kesmaydi', () {
    expect(clip('abc😀def', 5).runes.any((r) => r >= 0xD800 && r <= 0xDFFF), isFalse);
  });
}
