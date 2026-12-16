import 'dart:io';

import 'package:flutter/material.dart';

import '../data/ai_process.dart';
import '../data/ai_settings.dart';
import 'theme.dart';

/// AI'ni yoqish, hisobni almashtirish yoki o'chirish oynasi. Yopilganda AI yoqilgan bo'lsa true.
Future<bool> showAiSetup(BuildContext context, AiProcess ai) async {
  await showDialog<void>(context: context, builder: (_) => _AiSetup(ai));
  return ai.enabled;
}

class _AiSetup extends StatefulWidget {
  const _AiSetup(this.ai);
  final AiProcess ai;

  @override
  State<_AiSetup> createState() => _AiSetupState();
}

class _AiSetupState extends State<_AiSetup> {
  final _key = TextEditingController();
  late AiSource _source = widget.ai.settings.value ?? AiSource.claude;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  /// [source] null bo'lsa, AI o'chiriladi: kalit va suhbatlar indeksi ham o'chadi.
  Future<void> _apply(AiSource? source) async {
    final key = _key.text.trim();
    final hadKey = widget.ai.settings.value == AiSource.api;
    if (source == AiSource.api && key.isEmpty && !hadKey) {
      setState(() => _error = 'API kalitni kiriting.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (source == null) await widget.ai.call(['reset']);
      if (source == AiSource.api && key.isNotEmpty) await widget.ai.call(['key'], input: key);
      widget.ai.settings.save(source);
      if (mounted) Navigator.pop(context);
    } on AiError catch (e) {
      _fail(e.message);
    } on FileSystemException {
      _fail("Sozlamani saqlab bo'lmadi. Foydalanuvchi papkangizga yozish mumkinligini tekshiring.");
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final enabled = widget.ai.enabled;
    final muted = TextStyle(fontSize: 13.5, height: 1.45, color: p.muted);
    return Dialog(
      backgroundColor: p.panel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                enabled ? 'AI sozlamalari' : 'AI yordamchini yoqish',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                "Sessiyalarga xulosa yozadi va eski suhbatlar bo'yicha savolga javob beradi. "
                "Faqat siz so'raganda ishlaydi. Shunda kerakli suhbatlar matni Claude'ga, ya'ni Anthropic kompaniyasiga yuboriladi.",
                style: TextStyle(fontSize: 14.5, height: 1.5),
              ),
              const SizedBox(height: 18),
              _Choice(
                title: "Claude Code'dagi hisobim",
                note: 'Shu kompyuterdagi Claude Code orqali. Sarf obunangiz limitidan ketadi.',
                selected: _source == AiSource.claude,
                onTap: _busy ? null : () => setState(() => _source = AiSource.claude),
              ),
              const SizedBox(height: 8),
              _Choice(
                title: 'Anthropic API kaliti',
                note: "Claude Code kerak emas. Sarf uchun API hisobingizdan pul yechiladi.",
                selected: _source == AiSource.api,
                onTap: _busy ? null : () => setState(() => _source = AiSource.api),
              ),
              if (_source == AiSource.api) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _key,
                  enabled: !_busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => _apply(_source),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: widget.ai.settings.value == AiSource.api ? 'Kalit saqlangan, almashtirish uchun yozing' : 'sk-ant-...',
                    hintStyle: TextStyle(color: p.muted),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 6),
                Text("Kalit Windows'ning himoyalangan parollar omborida saqlanadi.", style: muted),
              ],
              if (_error != null) ...[
                const SizedBox(height: 14),
                Text(_error!, style: TextStyle(fontSize: 14, height: 1.45, color: p.waiting, fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: 22),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : () => _apply(_source),
                    child: Text(
                      _busy
                          ? 'Tekshirilyapti'
                          : enabled
                          ? 'Saqlash'
                          : 'Yoqish',
                    ),
                  ),
                  OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Bekor qilish')),
                  if (enabled) TextButton(onPressed: _busy ? null : () => _apply(null), child: const Text("AI'ni o'chirish")),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.title, required this.note, required this.selected, required this.onTap});
  final String title, note;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: selected ? p.accent : p.line, width: selected ? 1.5 : 1),
    );
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: p.panel,
        shape: shape,
        child: InkWell(
          onTap: onTap,
          hoverColor: p.hover,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  size: 20,
                  color: selected ? p.accent : p.muted,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(note, style: TextStyle(fontSize: 13.5, height: 1.4, color: p.muted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
