import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../data/ai_process.dart';
import '../data/asker.dart';
import '../data/done_marks.dart';
import '../data/session.dart';
import '../data/summarizer.dart';
import '../data/updater.dart';
import '../data/win32.dart';
import 'ai_setup.dart';
import 'ask_panel.dart';
import 'session_detail.dart';
import 'session_list.dart';
import 'theme.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.sessions,
    required this.marks,
    required this.updater,
    required this.summarizer,
    required this.asker,
    required this.ai,
  });

  final Stream<List<Session>> sessions;
  final DoneMarks marks;
  final Updater updater;
  final Summarizer summarizer;
  final Asker asker;
  final AiProcess ai;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WindowListener {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final StreamSubscription<List<Session>> _subscription;
  late final Timer _clock;

  List<Session> _raw = const []; // belgilar qo'llanmagan holati
  List<Session>? _all;
  String? _selectedId;
  bool _detailOpen = false; // tor oynada ro'yxat o'rniga tafsilot ko'rinadi
  bool _showAnswer = false; // o'ngda sessiya o'rniga AI javobi turadi
  bool _fromAnswer = false; // ochiq sessiyaga javob manbasidan o'tilgan
  bool _showAutomated = false;
  bool _pinned = false;
  bool _focused = true;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    widget.updater.addListener(_onUpdateReady);
    _subscription = widget.sessions.listen(_onSessions);
    _clock = Timer.periodic(const Duration(seconds: 20), (_) => setState(() {})); // "5 daqiqa oldin" yangilanadi
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    widget.updater.removeListener(_onUpdateReady);
    _subscription.cancel();
    _clock.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void onWindowFocus() => setState(() => _focused = true);

  @override
  void onWindowBlur() => setState(() => _focused = false);

  /// Yangilanish tayyor bo'lsa, oyna yopilganda o'rnatiladi. Shuning uchun yopilishni o'zimiz boshqaramiz.
  void _onUpdateReady() {
    windowManager.setPreventClose(true);
    setState(() {});
  }

  @override
  Future<void> onWindowClose() async {
    if (widget.updater.value case final update?) await _install(update, relaunch: false);
    quitNow();
  }

  Future<bool> _install(Update update, {required bool relaunch}) async {
    try {
      await Updater.install(update, relaunch: relaunch);
      return true;
    } on ProcessException {
      return false;
    }
  }

  Future<void> _updateNow() async {
    if (await _install(widget.updater.value!, relaunch: true)) {
      quitNow();
    } else if (mounted) {
      _say("Yangilanishni o'rnatib bo'lmadi. Ilovani qayta ochib ko'ring.");
    }
  }

  void _say(String text) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));

  void _onSessions(List<Session> raw) {
    final next = raw.map(widget.marks.apply).toList();
    _raw = raw;
    Set<String> waiting(List<Session> list) => {
      for (final s in list)
        if (s.state == SessionState.waiting && !s.automated) s.id,
    };
    final before = _all;
    if (before != null && !_focused && waiting(next).difference(waiting(before)).isNotEmpty) flashTaskbar();
    setState(() {
      _all = next;
      _selectedId ??= _visible.firstOrNull?.id; // holatlar o'zgarganda o'qilayotgan sessiya almashmasin
    });
  }

  void _setDone(Session s, bool done) {
    try {
      widget.marks.set(s, done: done);
    } on FileSystemException {
      _say("Belgini saqlab bo'lmadi. Foydalanuvchi papkangizga yozish mumkinligini tekshiring.");
      return;
    }
    setState(() => _all = _raw.map(widget.marks.apply).toList());
    widget.summarizer.answer(s, finished: done);
  }

  String get _query => _search.text.trim().toLowerCase();

  /// Ekrandagi tartibda.
  List<Session> get _visible {
    final matching = (_all ?? const <Session>[]).where((s) => (_showAutomated || !s.automated) && s.matches(_query));
    return [for (final state in SessionState.values) ...matching.where((s) => s.state == state)];
  }

  Session? _selected(List<Session> visible) =>
      (_fromAnswer ? _all! : visible).where((s) => s.id == _selectedId).firstOrNull ?? visible.firstOrNull;

  void _move(int delta) {
    final visible = _visible;
    final current = _selected(visible);
    if (current == null) return;
    final i = (visible.indexOf(current) + delta).clamp(0, visible.length - 1);
    setState(() {
      _selectedId = visible[i].id;
      _showAnswer = _fromAnswer = false;
    });
  }

  /// AI birinchi marta so'ralganda uni yoqishni taklif qiladi.
  Future<bool> _aiReady() async => widget.ai.enabled || await showAiSetup(context, widget.ai);

  Future<void> _summarize(Session s) async {
    if (await _aiReady()) await widget.summarizer.summarize(s);
  }

  Future<void> _ask() async {
    final question = _search.text.trim();
    if (!widget.ai.available || question.isEmpty || !await _aiReady() || !mounted) return;
    unawaited(widget.asker.ask(question));
    setState(() {
      _showAnswer = _detailOpen = true;
      _fromAnswer = false;
    });
  }

  void _closeAnswer() => setState(() => _showAnswer = _detailOpen = false);

  bool _isListed(Source source) => _all!.any((s) => s.id == source.id);

  void _openSource(Source source) {
    if (_isListed(source)) {
      setState(() {
        _selectedId = source.id;
        _showAnswer = false;
        _fromAnswer = _detailOpen = true;
      });
    } else {
      copyResumeCommand(context, id: source.id, cwd: source.cwd);
    }
  }

  Future<void> _togglePin() async {
    await windowManager.setAlwaysOnTop(!_pinned);
    setState(() => _pinned = !_pinned);
  }

  void _escape() => setState(() {
    if (_showAnswer || _fromAnswer) {
      _showAnswer = _fromAnswer = _detailOpen = false;
    } else if (_detailOpen) {
      _detailOpen = false;
    } else {
      _search.clear();
    }
  });

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.escape): _escape,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          // Oyna oldinda bo'lmaganda animatsiyalar to'xtaydi, protsessor band bo'lmaydi
          body: TickerMode(
            enabled: _focused,
            child: Column(
              children: [
                _TitleBar(
                  pinned: _pinned,
                  onPin: _togglePin,
                  update: widget.updater.value,
                  onUpdate: _updateNow,
                  onAiSettings: widget.ai.available ? () => showAiSetup(context, widget.ai) : null,
                ),
                Expanded(child: _all == null ? const _Loading() : LayoutBuilder(builder: _buildBody)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, BoxConstraints size) {
    final p = Palette.of(context);
    final visible = _visible;
    final selected = _selected(visible);
    final wide = size.maxWidth >= 780;

    final list = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Summary(_all!.where((s) => !s.automated)),
          _SearchField(
            controller: _search,
            focusNode: _searchFocus,
            hint: widget.ai.available ? 'Qidirish yoki savol berish' : 'Topshiriqdan qidirish',
            onChanged: () => setState(() {}),
            onSubmitted: _ask,
          ),
          if (widget.ai.available && _query.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton.icon(
                onPressed: _ask,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: const Text("Eski suhbatlardan so'rash"),
              ),
            ),
          const SizedBox(height: 4),
          Expanded(
            child: SessionList(
              sessions: visible,
              query: _query,
              selectedId: wide && !_showAnswer ? selected?.id : null,
              onSelect: (s) => setState(() {
                _selectedId = s.id;
                _detailOpen = true;
                _showAnswer = _fromAnswer = false;
              }),
              automatedCount: _all!.where((s) => s.automated && s.matches(_query)).length,
              showAutomated: _showAutomated,
              onToggleAutomated: () => setState(() => _showAutomated = !_showAutomated),
            ),
          ),
        ],
      ),
    );
    final detail = _showAnswer
        ? ValueListenableBuilder(
            valueListenable: widget.asker,
            builder: (context, state, _) => AskPanel(
              state: state!,
              isListed: _isListed,
              onSource: _openSource,
              onRetry: _ask,
              onBack: _closeAnswer,
            ),
          )
        : selected == null
        ? null
        : SessionDetail(
            session: selected,
            query: _query,
            summarizer: widget.summarizer,
            onSummarize: () => _summarize(selected),
            onDone: (done) => _setDone(selected, done),
            onBack: _fromAnswer
                ? () => setState(() {
                    _showAnswer = true;
                    _fromAnswer = false;
                  })
                : wide
                ? null
                : () => setState(() => _detailOpen = false),
            backLabel: _fromAnswer ? 'Javobga qaytish' : 'Sessiyalar',
          );

    if (!wide) {
      return _detailOpen && detail != null ? ColoredBox(color: p.panel, child: detail) : list;
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: (size.maxWidth * .36).clamp(320.0, 420.0), child: list),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(0, 4, 12, 12),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: p.panel, borderRadius: BorderRadius.circular(16)),
            child: detail,
          ),
        ),
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary(this.sessions);
  final Iterable<Session> sessions;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    int count(SessionState s) => sessions.where((x) => x.state == s).length;
    final waiting = count(SessionState.waiting), busy = count(SessionState.busy);
    final answered = count(SessionState.answered);
    final (title, subtitle) = switch ((waiting, busy)) {
      (0, 0) => (
        'Hammasi tinch',
        answered > 0 ? "$answered ta sessiyada javob tayyor" : "Hozir ishlayotgan sessiya yo'q",
      ),
      (0, _) => ('$busy ta sessiya jarayonda', 'Sizdan javob kutilmayapti'),
      (_, 0) => ('$waiting ta sessiya sizni kutyapti', "Hozir ishlayotgan sessiya yo'q"),
      _ => ('$waiting ta sessiya sizni kutyapti', 'Yana $busy tasi jarayonda'),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      child: Semantics(
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 21, height: 1.25, fontWeight: FontWeight.w700, letterSpacing: -.2),
            ),
            const SizedBox(height: 2),
            Text(subtitle, style: TextStyle(color: p.muted, fontSize: 14)),
          ],
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.onChanged,
    required this.onSubmitted,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final VoidCallback onChanged, onSubmitted;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c, width: w),
    );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      onChanged: (_) => onChanged(),
      onSubmitted: (_) => onSubmitted(),
      style: const TextStyle(fontSize: 14.5),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: p.panel,
        hoverColor: Colors.transparent,
        hintText: hint,
        hintStyle: TextStyle(color: p.muted),
        prefixIcon: Icon(Icons.search_rounded, size: 20, color: p.muted),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Tozalash',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () {
                  controller.clear();
                  onChanged();
                },
              ),
        contentPadding: const EdgeInsets.symmetric(vertical: 13),
        enabledBorder: border(p.line),
        focusedBorder: border(p.accent, 2),
      ),
    );
  }
}

class _TitleBar extends StatelessWidget {
  const _TitleBar({
    required this.pinned,
    required this.onPin,
    required this.update,
    required this.onUpdate,
    required this.onAiSettings,
  });
  final bool pinned;
  final VoidCallback onPin;
  final Update? update;
  final VoidCallback onUpdate;
  final VoidCallback? onAiSettings;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          Expanded(
            child: DragToMoveArea(
              child: Container(
                padding: const EdgeInsets.only(left: 24),
                alignment: Alignment.centerLeft,
                child: Text(
                  appVersion.isEmpty ? windowTitle : '$windowTitle $appVersion',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: p.muted),
                ),
              ),
            ),
          ),
          if (update case final update?)
            Tooltip(
              message: "${update.version} versiya tayyor. Bosmasangiz, ilovani yopganingizda o'rnatiladi",
              child: TextButton.icon(
                onPressed: onUpdate,
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                icon: const Icon(Icons.download_done_rounded, size: 17),
                label: const Text('Yangilash'),
              ),
            ),
          if (onAiSettings != null)
            IconButton(
              tooltip: 'AI sozlamalari',
              iconSize: 17,
              visualDensity: VisualDensity.compact,
              color: p.muted,
              icon: const Icon(Icons.auto_awesome_outlined),
              onPressed: onAiSettings,
            ),
          IconButton(
            tooltip: pinned ? "Oyna doim ustda. Bosib o'chiring" : 'Oynani doim ustda ushlash',
            isSelected: pinned,
            iconSize: 17,
            visualDensity: VisualDensity.compact,
            color: pinned ? p.accent : p.muted,
            icon: const Icon(Icons.push_pin_outlined),
            selectedIcon: const Icon(Icons.push_pin_rounded),
            onPressed: onPin,
          ),
          const SizedBox(width: 4),
          SizedBox(
            width: 138,
            child: WindowCaption(brightness: Theme.of(context).brightness, backgroundColor: Colors.transparent),
          ),
        ],
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(dimension: 32, child: CircularProgressIndicator(strokeWidth: 3.5)),
        SizedBox(height: 18),
        Text("Sessiyalar o'qilmoqda", style: TextStyle(fontSize: 15)),
      ],
    ),
  );
}
