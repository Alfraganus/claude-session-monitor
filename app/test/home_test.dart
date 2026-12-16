import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:session_monitor/data/ai_process.dart';
import 'package:session_monitor/data/ai_settings.dart';
import 'package:session_monitor/data/asker.dart';
import 'package:session_monitor/data/done_marks.dart';
import 'package:session_monitor/data/session.dart';
import 'package:session_monitor/data/summarizer.dart';
import 'package:session_monitor/data/updater.dart';
import 'package:session_monitor/ui/home.dart';
import 'package:session_monitor/ui/theme.dart';

Session session(
  String id,
  String title,
  SessionState state, {
  String task = "Hisobot sahifasiga yangi filtr qo'shib ber",
  bool automated = false,
  String? reason,
  String? activity,
  List<PlanStep>? plan,
}) {
  final at = DateTime.now().subtract(const Duration(minutes: 12)).millisecondsSinceEpoch;
  return Session(
    id: id,
    title: title,
    file: '$id.jsonl',
    cwd: r'C:\ishlar\dokon',
    state: state,
    open: true,
    automated: automated,
    since: at,
    prompts: [Prompt(task, at)],
    reason: reason,
    activity: activity,
    plan: plan,
    link: 'claude://claude.ai/epitaxy/local_$id',
  );
}

final sessions = [
  session('b', "To'lov sahifasi", SessionState.busy, activity: 'Buyruq: Testlarni yurgizish', plan: const [
    PlanStep("Kodni o'rganish", StepStatus.completed),
    PlanStep("Xatoni tuzatish", StepStatus.inProgress),
    PlanStep('Testlarni yurgizish', StepStatus.pending),
  ]),
  session('w', 'Yetkazib berish narxi', SessionState.waiting, reason: 'Commit qilaymi?'),
  session('f', 'Logotip', SessionState.answered, task: 'Logotipni yangi rangda chizib ber iltimos'),
  session('a', 'Tarjima skripti', SessionState.answered, automated: true),
];

/// Python qismi qaytaradigan javob.
Map<String, Object?> review(Session s, {required bool finished}) => {
  'since': s.since,
  'summary': {'asked': 'Narxni hisoblash', 'done': ['`Formula` yozildi'], 'left': <String>[]},
  'verdict': {'finished': finished, 'reason': 'Natija tekshirilgan', 'problems': <String>[]},
  'awaiting': finished,
  'confirmed': null,
};

/// Yoqilgan ([source] null bo'lsa, hali yoqilmagan) AI. [run] berilmasa, AI o'rnatilmagan hisoblanadi.
AiProcess fakeAi({AiSource? source = AiSource.claude, Stream<String> Function(List<String> args)? run}) {
  final settings = AiSettings(marksFile());
  if (source != null) settings.save(source);
  return AiProcess(settings, run: run == null ? null : (args, _) => run(args.skip(2).toList())); // --source NOM
}

Summarizer fakeSummarizer({Stream<String> Function(List<String> args)? run}) => Summarizer(fakeAi(run: run));

File marksFile() {
  final dir = Directory.systemTemp.createTempSync('monitor_test');
  addTearDown(() => dir.deleteSync(recursive: true));
  return File('${dir.path}/marks.json');
}

Future<void> pump(WidgetTester tester, {Size size = const Size(1120, 760), Brightness theme = Brightness.light, Updater? updater, Summarizer? summarizer, Asker? asker, AiProcess? ai}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('window_manager'),
    (call) async => call.method.startsWith('is') ? false : null,
  );
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(theme),
      home: HomePage(
        sessions: Stream.value(sessions),
        marks: DoneMarks(marksFile()),
        updater: updater ?? Updater(),
        summarizer: summarizer ?? Summarizer(ai ?? fakeAi()),
        asker: asker ?? Asker(ai ?? fakeAi()),
        ai: ai ?? fakeAi(run: summarizer == null && asker == null ? null : (_) => const Stream.empty()),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets("asosiy bo'limlar ko'rinadi, bo'sh \"Chala qolgan\" ko'rinmaydi", (tester) async {
    await pump(tester);
    expect(find.textContaining('Jarayonda'), findsOneWidget);
    expect(find.textContaining('Yakunlanganlar'), findsOneWidget);
    expect(find.textContaining('Chala qolgan'), findsNothing);
  });

  testWidgets('kutayotgan sessiya birinchi tanlanadi, avtomatik sessiya yashirin turadi', (tester) async {
    await pump(tester);
    expect(find.text('1 ta sessiya sizni kutyapti'), findsOneWidget);
    expect(find.text('Javob berish'), findsOneWidget);
    expect(find.text('Tarjima skripti'), findsNothing);

    await tester.tap(find.text("Avtomatik sessiyalarni ko'rsatish (1)"));
    await tester.pump();
    expect(find.text('Tarjima skripti'), findsOneWidget);
  });

  testWidgets("yakunlandi deb belgilasa bo'ladi va qaytarsa bo'ladi", (tester) async {
    await pump(tester);
    expect(find.textContaining('Javob tayyor'), findsOneWidget);
    await tester.tap(find.text('Logotip'));
    await tester.pump();
    await tester.tap(find.text('Yakunlandi'));
    await tester.pump();
    expect(find.textContaining('Javob tayyor'), findsNothing);
    await tester.tap(find.text('Hali tugamagan'));
    await tester.pump();
    expect(find.textContaining('Javob tayyor'), findsOneWidget);
  });

  test("belgi saqlanadi, yangi topshiriq kelsa bekor bo'ladi", () {
    final file = marksFile();
    final s = session('x', 'Ish', SessionState.answered);
    DoneMarks(file).set(s, done: true);
    final marks = DoneMarks(file);
    expect(marks.apply(s).state, SessionState.done);
    s.prompts.add(Prompt('yana bir ish', s.prompts.last.at + 1));
    expect(marks.apply(s).state, SessionState.answered);
  });

  for (final theme in Brightness.values) {
    testWidgets('sichqoncha ustida turib bosilgan qator foni qoraymaydi (${theme.name})', (tester) async {
      await pump(tester, theme: theme);
      final row = find.ancestor(of: find.text('Logotip'), matching: find.byType(InkWell)).first;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await mouse.down(tester.getCenter(row));
      await mouse.up();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final at = tester.getTopRight(row) + const Offset(-20, 10);
      final color = await tester.runAsync(() async {
        final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
        final image = await layer.toImage(Offset.zero & const Size(1120, 760));
        final bytes = (await image.toByteData())!;
        final i = (at.dy.toInt() * image.width + at.dx.toInt()) * 4;
        return Color.fromARGB(255, bytes.getUint8(i), bytes.getUint8(i + 1), bytes.getUint8(i + 2));
      });
      expect(color, (theme == Brightness.dark ? Palette.dark : Palette.light).panel);
    });
  }

  testWidgets("yangilash tugmasi faqat yangi versiya tayyor bo'lganda chiqadi, tor oynaga ham sig'adi", (tester) async {
    final updater = Updater();
    await pump(tester, size: const Size(380, 600), updater: updater);
    expect(find.text('Yangilash'), findsNothing);
    updater.value = Update('9.9.9', File('setup.exe'));
    await tester.pump();
    expect(find.text('Yangilash'), findsOneWidget);
  });

  testWidgets("AI qismi o'rnatilmagan bo'lsa, xulosa tugmasi chiqmaydi", (tester) async {
    await pump(tester);
    expect(find.text('AI xulosa'), findsNothing);
  });

  testWidgets("AI xulosa faqat so'ralganda yoziladi va boshqa sessiyaga o'tib qaytsa ham turadi", (tester) async {
    final runs = <StreamController<String>>[];
    final calls = <List<String>>[];
    final summarizer = fakeSummarizer(
      run: (args) {
        calls.add(args);
        if (args.first == 'answer') return const Stream.empty();
        runs.add(StreamController());
        return runs.last.stream;
      },
    );
    await pump(tester, summarizer: summarizer);
    expect(runs, isEmpty);
    await tester.tap(find.text('AI xulosa'));
    await tester.pump();
    expect(find.textContaining("Claude suhbatni o'qiyapti"), findsOneWidget);
    runs.single.add('{"step": "check"}');
    await tester.pump();
    expect(find.textContaining('solishtirilyapti'), findsOneWidget);

    await tester.tap(find.text('Logotip'));
    await tester.pump();
    expect(find.textContaining('solishtirilyapti'), findsNothing);
    runs.single.add(jsonEncode({'ok': review(sessions.firstWhere((s) => s.id == 'w'), finished: false)}));
    await tester.pump();
    await tester.tap(find.text('Yetkazib berish narxi'));
    await tester.pump();
    expect(find.text('Formula yozildi'), findsOneWidget);
    expect(find.text('Qoldi'), findsNothing);
    expect(find.text("Ish hali tugamaganga o'xshaydi"), findsOneWidget);
    expect(find.text('Ha, yakunlandi'), findsNothing);

    // AI "tugamagan" degan ishni foydalanuvchi yakunlasa, bu ham AI xatosi sifatida yoziladi
    await tester.tap(find.text('Yakunlandi'));
    await tester.pump();
    expect(calls.last, ['answer', 'w', 'yes']);
  });

  testWidgets("oldingi ishga tushirishdan qolgan savolga javob berilsa, belgi qo'yiladi va grafga yetadi", (tester) async {
    final calls = <List<String>>[];
    final logo = sessions.firstWhere((s) => s.id == 'f');
    final summarizer = fakeSummarizer(
      run: (args) {
        calls.add(args);
        return Stream.value(jsonEncode({'ok': args.first == 'list' ? {'f': review(logo, finished: true)} : <String, Object>{}}));
      },
    );
    unawaited(summarizer.load()); // natija pump paytida keladi
    await pump(tester, summarizer: summarizer);
    await tester.tap(find.text('Logotip'));
    await tester.pump();
    await tester.tap(find.text('Ha, yakunlandi'));
    await tester.pump();
    expect(calls.last, ['answer', 'f', 'yes']);
    expect(find.text('Ha, yakunlandi'), findsNothing);
    expect(find.text('Hali tugamagan'), findsOneWidget); // sessiya yakunlangan deb belgilandi
  });

  testWidgets("suhbat davom etgan bo'lsa, eski savol so'ralmaydi", (tester) async {
    final logo = sessions.firstWhere((s) => s.id == 'f');
    final summarizer = fakeSummarizer(
      run: (_) => Stream.value(jsonEncode({'ok': {'f': review(logo, finished: true)..['since'] = 1}})),
    );
    unawaited(summarizer.load()); // natija pump paytida keladi
    await pump(tester, summarizer: summarizer);
    await tester.tap(find.text('Logotip'));
    await tester.pump();
    expect(find.text('Ha, yakunlandi'), findsNothing);
    expect(find.text('Yangi xulosa'), findsOneWidget);
  });

  testWidgets("AI xulosa xatosi tushunarli chiqadi va qayta urinsa bo'ladi", (tester) async {
    var calls = 0;
    final summarizer = fakeSummarizer(
      run: (_) => ++calls == 1
          ? Stream.value('{"error": "Limit tugadi"}')
          : Stream.error(const ProcessException('pythonw.exe', [])),
    );
    await pump(tester, summarizer: summarizer);
    await tester.tap(find.text('AI xulosa'));
    await tester.pump();
    expect(find.text('Limit tugadi'), findsOneWidget);
    await tester.tap(find.text('Qayta urinish'));
    await tester.pump();
    expect(find.textContaining('AI qismi ishga tushmadi'), findsOneWidget);
  });

  testWidgets("savolga javob chiqadi, manbasidan sessiyaga o'tib, javobga qaytsa bo'ladi", (tester) async {
    final calls = <List<String>>[];
    final run = StreamController<String>();
    final asker = Asker(
      fakeAi(
        run: (args) {
          calls.add(args);
          return run.stream;
        },
      ),
    );
    String? copied;
    await pump(tester, asker: asker);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    expect(find.text("Eski suhbatlardan so'rash"), findsNothing);
    await tester.enterText(find.byType(TextField), 'logotip rangi qanaqa edi?');
    await tester.pump();
    expect(calls, isEmpty);
    await tester.tap(find.text("Eski suhbatlardan so'rash"));
    run.add('{"step": "search"}');
    await tester.pump();
    expect(calls, [
      ['ask', '--', 'logotip rangi qanaqa edi?'],
    ]);
    expect(find.textContaining('qidirilyapti'), findsOneWidget);

    Map<String, Object> source(String id, String title) => {'session': id, 'title': title, 'cwd': r'C:\ish', 'at': 1};
    run.add(
      jsonEncode({
        'ok': {'found': true, 'answer': 'Rangi `yashil` edi.', 'sources': [source('f', 'Logo'), source('eski', 'Eski ish')]},
      }),
    );
    await tester.pump();
    expect(find.text('Rangi yashil edi.'), findsOneWidget);

    await tester.tap(find.text('Eski ish')); // ro'yxatda yo'q
    await tester.pump();
    expect(copied, contains('claude --resume eski'));

    await tester.tap(find.text('Logo'));
    await tester.pump();
    expect(find.text('Yakunlandi'), findsOneWidget);
    await tester.tap(find.text('Javobga qaytish'));
    await tester.pump();
    expect(find.text('Rangi yashil edi.'), findsOneWidget);
    expect(calls, hasLength(1));
  });

  testWidgets("AI birinchi bosilganda yoqish so'raladi, hisob tanlangach ish o'zi davom etadi", (tester) async {
    final calls = <(List<String>, String?)>[];
    final file = marksFile();
    var rejectKey = true;
    final ai = AiProcess(
      AiSettings(file),
      run: (args, input) {
        calls.add((args, input));
        if (args.last != 'key') return const Stream.empty();
        return Stream.value(rejectKey ? '{"error": "Kalit qabul qilinmadi"}' : '{"ok": {}}');
      },
    );
    await pump(tester, ai: ai);
    await tester.tap(find.text('AI xulosa'));
    await tester.pumpAndSettle();
    expect(find.text('AI yordamchini yoqish'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.text('Bekor qilish'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(ai.enabled, isFalse);

    await tester.tap(find.text('AI xulosa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Anthropic API kaliti'));
    await tester.pump();
    await tester.tap(find.text('Yoqish'));
    await tester.pump();
    expect(find.text('API kalitni kiriting.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'maxfiy');
    await tester.tap(find.text('Yoqish'));
    await tester.pumpAndSettle();
    expect(find.text('Kalit qabul qilinmadi'), findsOneWidget);
    expect(ai.enabled, isFalse);

    rejectKey = false;
    await tester.tap(find.text('Yoqish'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // Kalit jarayonlar ro'yxatida ko'rinmasligi uchun argument emas, stdin orqali beriladi
    expect(calls.map((c) => c.$1.join(' ')).join(), isNot(contains('maxfiy')));
    expect(calls[1].$2, 'maxfiy');
    expect(file.readAsStringSync(), '{"source":"api"}');
    expect(calls.last.$1.take(4), ['--source', 'api', 'check', 'w']);
  });

  testWidgets("AI o'chirilsa, kalit va indeks ham o'chiriladi", (tester) async {
    final calls = <List<String>>[];
    final ai = fakeAi(
      run: (args) {
        calls.add(args);
        return Stream.value('{"ok": {}}');
      },
    );
    await pump(tester, ai: ai);
    await tester.tap(find.byTooltip('AI sozlamalari'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("AI'ni o'chirish"));
    await tester.pumpAndSettle();
    expect(calls, [
      ['reset'],
    ]);
    expect(ai.enabled, isFalse);
  });

  testWidgets("AI qismi bo'lmasa, qidiruv avvalgidek ishlaydi", (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'logotip');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text("Eski suhbatlardan so'rash"), findsNothing);
    expect(find.text('Logotip'), findsWidgets);
  });

  testWidgets('qidiruv topshiriq matnidan topadi', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'logotipni');
    await tester.pump();
    expect(find.text('Logotip'), findsWidgets);
    expect(find.text("To'lov sahifasi"), findsNothing);

    await tester.enterText(find.byType(TextField), 'bunaqasi yoq');
    await tester.pump();
    expect(find.textContaining('Mos sessiya topilmadi'), findsOneWidget);
  });

  testWidgets("pastga tugmasi keyingi sessiyaga o'tadi", (tester) async {
    await pump(tester, theme: Brightness.dark);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Buyruq: Testlarni yurgizish'), findsOneWidget);
  });

  testWidgets("tor oynada sessiya bosilsa ochiladi va orqaga qaytsa bo'ladi", (tester) async {
    await pump(tester, size: const Size(380, 600));
    expect(find.text('Javob berish'), findsNothing);
    await tester.tap(find.text('Yetkazib berish narxi'));
    await tester.pump();
    expect(find.text('Javob berish'), findsOneWidget);
    await tester.tap(find.text('Sessiyalar'));
    await tester.pump();
    expect(find.text('Javob berish'), findsNothing);
  });
}
