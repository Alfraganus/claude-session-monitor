import 'package:flutter/material.dart';

import '../data/asker.dart';
import '../data/session.dart';
import 'format.dart';
import 'theme.dart';

/// Savol, javob va javob olingan sessiyalar.
class AskPanel extends StatelessWidget {
  const AskPanel({
    super.key,
    required this.state,
    required this.isListed,
    required this.onSource,
    required this.onRetry,
    required this.onBack,
  });

  final AskState state;

  /// Sessiya ilovadagi ro'yxatda bormi. Eskirog'i faqat buyruq bilan ochiladi.
  final bool Function(Source) isListed;
  final ValueChanged<Source> onSource;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    const body = TextStyle(fontSize: 16, height: 1.55);
    return SelectionArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton.icon(
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  label: const Text('Sessiyalar'),
                ),
                const SizedBox(height: 8),
                Text(
                  state.question,
                  style: const TextStyle(fontSize: 22, height: 1.3, fontWeight: FontWeight.w700, letterSpacing: -.2),
                ),
                const SizedBox(height: 18),
                ...switch (state) {
                  Asking(:final step) => [
                    Row(
                      children: [
                        const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
                        const SizedBox(width: 12),
                        Expanded(child: Text(_stepName(step), style: body.copyWith(color: p.muted))),
                      ],
                    ),
                  ],
                  AskFailed(:final message) => [
                    Text(message, style: body),
                    const SizedBox(height: 14),
                    OutlinedButton(onPressed: onRetry, child: const Text('Qayta urinish')),
                  ],
                  Asked(:final answer, :final sources) => [
                    Text(answer, style: body),
                    if (sources.isNotEmpty) ...[
                      const SizedBox(height: 26),
                      const Text('Qayerdan olindi', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      for (final s in sources) _SourceRow(s, listed: isListed(s), onTap: () => onSource(s)),
                    ],
                    const SizedBox(height: 14),
                    Text("AI yozgan, xato bo'lishi mumkin.", style: TextStyle(fontSize: 13.5, color: p.muted)),
                  ],
                },
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _stepName(String? step) => switch (step) {
    'plan' => "Qidiriladigan so'zlar tanlanyapti",
    'search' => 'Eski suhbatlardan qidirilyapti',
    'answer' => 'Javob yozilyapti',
    _ => "Suhbatlar o'qilyapti, birinchi marta biroz uzoqroq",
  };
}

class _SourceRow extends StatelessWidget {
  const _SourceRow(this.source, {required this.listed, required this.onTap});
  final Source source;
  final bool listed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Tooltip(
        message: listed ? 'Sessiyani ko\'rish' : "Davom ettirish buyrug'ini nusxalash",
        child: Material(
          color: p.canvas,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onTap,
            hoverColor: p.hover,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(source.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(
                          '${baseName(source.cwd)} · ${clock(source.at)}',
                          style: TextStyle(fontSize: 13, color: p.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(listed ? Icons.chevron_right_rounded : Icons.copy_rounded, size: 18, color: p.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
