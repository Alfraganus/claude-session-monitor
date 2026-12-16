import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'data/done_marks.dart';
import 'data/store.dart';
import 'data/updater.dart';
import 'data/win32.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  const options = WindowOptions(
    size: Size(1120, 760),
    minimumSize: Size(380, 480),
    center: true,
    title: windowTitle,
    titleBarStyle: TitleBarStyle.hidden,
  );
  windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });
  runApp(const App());
}

class App extends StatefulWidget {
  const App({super.key});

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  final _sessions = watchSessions();
  final _marks = DoneMarks.forUser();
  final _updater = Updater()..start();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: windowTitle,
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    home: HomePage(sessions: _sessions, marks: _marks, updater: _updater),
  );
}
