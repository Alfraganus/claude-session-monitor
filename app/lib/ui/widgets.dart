import 'package:flutter/material.dart';

import '../data/session.dart';
import 'theme.dart';

/// Sessiya holatining belgisi. Ishlayotgan sessiyada halqa rejaning bajarilgan qismini ko'rsatadi.
class StateGlyph extends StatelessWidget {
  const StateGlyph(this.session, {super.key, this.size = 36});

  final Session session;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final s = session;
    if (s.state != SessionState.busy) {
      final (icon, fill, ink) = switch (s.state) {
        SessionState.waiting => (Icons.question_mark_rounded, p.waiting, p.onStrong),
        SessionState.answered => (Icons.chat_bubble_outline_rounded, p.accentSoft, p.accent),
        SessionState.done => (Icons.check_rounded, p.line, p.muted),
        _ => (Icons.pause_rounded, p.line, p.muted),
      };
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
        child: Icon(icon, size: size * .5, color: ink),
      );
    }
    final total = s.plan?.length ?? 0;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: total == 0
                  ? CircularProgressIndicator(strokeWidth: 3.5, color: p.accent, backgroundColor: p.accentSoft)
                  : TweenAnimationBuilder(
                      tween: Tween<double>(end: s.stepsDone / total),
                      duration: const Duration(milliseconds: 500),
                      curve: Curves.easeOutCubic,
                      builder: (_, v, _) => CircularProgressIndicator(
                        value: v,
                        strokeWidth: 3.5,
                        strokeCap: StrokeCap.round,
                        color: p.accent,
                        backgroundColor: p.accent.withValues(alpha: .2),
                      ),
                    ),
            ),
          ),
          if (total > 0)
            Text(
              '${s.stepsDone}/$total',
              style: TextStyle(fontSize: size * .29, fontWeight: FontWeight.w700, color: p.accent),
            ),
        ],
      ),
    );
  }
}

/// Qidiruvga mos kelgan joylarni belgilaydi.
TextSpan highlighted(String text, String query, Color mark) {
  final low = text.toLowerCase();
  if (query.isEmpty || low.length != text.length) return TextSpan(text: text);
  final spans = <TextSpan>[];
  var i = 0;
  for (int hit; (hit = low.indexOf(query, i)) >= 0; i = hit + query.length) {
    spans
      ..add(TextSpan(text: text.substring(i, hit)))
      ..add(TextSpan(text: text.substring(hit, hit + query.length), style: TextStyle(backgroundColor: mark)));
  }
  return TextSpan(children: [...spans, TextSpan(text: text.substring(i))]);
}
