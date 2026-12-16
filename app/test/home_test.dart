import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:session_monitor/data/done_marks.dart';
import 'package:session_monitor/data/session.dart';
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

File marksFile() {
  final dir = Directory.systemTemp.createTempSync('monitor_test');
  addTearDown(() => dir.deleteSync(recursive: true));
  return File('${dir.path}/marks.json');
}

Future<void> pump(WidgetTester tester, {Size size = const Size(1120, 760), Brightness theme = Brightness.light, Updater? updater}) async {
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
      home: HomePage(sessions: Stream.value(sessions), marks: DoneMarks(marksFile()), updater: updater ?? Updater()),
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
