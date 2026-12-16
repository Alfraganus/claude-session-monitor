import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/session.dart';
import '../data/summarizer.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

/// Sessiyani Claude ilovasida ochadi, u yerda bo'lmasa terminal uchun buyruqni nusxalaydi.
Future<void> openSession(BuildContext context, Session s) async {
  final messenger = ScaffoldMessenger.of(context);
  if (s.link case final link?) {
    try {
      await Process.start('rundll32', ['url.dll,FileProtocolHandler', link]);
    } on ProcessException {
      _say(messenger, "Claude ilovasini ochib bo'lmadi. U o'rnatilganini tekshiring.");
    }
    return;
  }
  await copyResumeCommand(context, id: s.id, cwd: s.cwd);
}

/// Sessiyani terminalda davom ettiradigan buyruqni nusxalaydi.
Future<void> copyResumeCommand(BuildContext context, {required String id, required String cwd}) async {
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: "cd '${cwd.replaceAll("'", "''")}'; claude --resume $id"));
  _say(messenger, 'Buyruq nusxalandi. PowerShell oynasiga joylang.');
}

void _say(ScaffoldMessengerState messenger, String text) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));

class SessionDetail extends StatelessWidget {
  const SessionDetail({
    super.key,
    required this.session,
    required this.query,
    required this.summarizer,
    required this.onSummarize,
    required this.onDone,
    this.onBack,
    this.backLabel = 'Sessiyalar',
  });

  final Session session;
  final String query;
  final Summarizer summarizer;
  final VoidCallback onSummarize;

  /// Yakunlangan belgisini qo'yadi yoki olib tashlaydi.
  final ValueChanged<bool> onDone;

  /// Tor oynada ro'yxatga, savol manbasidan kelgan bo'lsa javobga qaytaradi.
  final VoidCallback? onBack;
  final String backLabel;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: summarizer, builder: (context, _) => _page(context, summarizer.of(session)));

  Widget _page(BuildContext context, SummaryState? summary) {
    final p = Palette.of(context);
    final s = session;
    final side = onBack == null ? 36.0 : 20.0;
    return SelectionArea(
      child: SingleChildScrollView(
        key: ValueKey(s.id), // boshqa sessiya tanlansa, tepadan boshlanadi
        padding: EdgeInsets.fromLTRB(side, onBack == null ? 32 : 12, side, 40),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (onBack != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TextButton.icon(
                      onPressed: onBack,
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: Text(backLabel),
                    ),
                  ),
                Text(
                  s.title,
                  style: const TextStyle(fontSize: 25, height: 1.25, fontWeight: FontWeight.w700, letterSpacing: -.3),
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    s.cwd,
                    s.state == SessionState.busy ? '${running(s.since)} ishlayapti' : ago(s.since),
                    if (!s.open) 'yopilgan',
                  ].where((x) => x.isNotEmpty).join('  ·  '),
                  style: TextStyle(color: p.muted, fontSize: 13.5),
                ),
                const SizedBox(height: 22),
                if (s.state == SessionState.waiting) ...[_Question(s), const SizedBox(height: 12)],
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    if (s.state != SessionState.waiting) _OpenButton(s),
                    if (s.state != SessionState.busy) _DoneButton(done: s.state == SessionState.done, onDone: onDone),
                    if (summarizer.available && summary == null) _SummaryButton('AI xulosa', onPressed: onSummarize),
                  ],
                ),
                if (summary != null) _Section('AI xulosa', child: _AiSummary(s, summary, onRetry: onSummarize, onDone: onDone)),
                if (s.state == SessionState.busy) _Section('Hozir', child: _Now(s)),
                if (s.plan != null && s.state != SessionState.answered && s.state != SessionState.done) _Section('Reja', child: _Plan(s.plan!)),
                if (s.result != null)
                  _Section(
                    s.state == SessionState.unfinished ? 'Oxirgi javobi' : 'Natija',
                    child: Text(s.result!, style: const TextStyle(fontSize: 15, height: 1.5)),
                  ),
                _Section('Siz bergan topshiriqlar', child: _Prompts(s.prompts, query)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OpenButton extends StatelessWidget {
  const _OpenButton(this.session);
  final Session session;

  @override
  Widget build(BuildContext context) => session.link != null
      ? FilledButton.icon(
          onPressed: () => openSession(context, session),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: const Text('Sessiyani ochish'),
        )
      : OutlinedButton.icon(
          onPressed: () => openSession(context, session),
          icon: const Icon(Icons.copy_rounded, size: 18),
          label: const Text("Davom ettirish buyrug'ini nusxalash"),
        );
}

class _DoneButton extends StatelessWidget {
  const _DoneButton({required this.done, required this.onDone});
  final bool done;
  final ValueChanged<bool> onDone;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () => onDone(!done),
    icon: Icon(done ? Icons.undo_rounded : Icons.check_rounded, size: 18),
    label: Text(done ? 'Hali tugamagan' : 'Yakunlandi'),
  );
}

class _Question extends StatelessWidget {
  const _Question(this.session);
  final Session session;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(color: p.waitingSoft, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            session.reason ?? 'Javobingizni kutyapti',
            style: const TextStyle(fontSize: 18, height: 1.4, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          if (session.link != null)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: p.waiting, foregroundColor: p.onStrong),
              onPressed: () => openSession(context, session),
              icon: const Icon(Icons.reply_rounded, size: 20),
              label: const Text('Javob berish'),
            )
          else
            _OpenButton(session),
        ],
      ),
    );
  }
}

class _SummaryButton extends StatelessWidget {
  const _SummaryButton(this.label, {required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
    label: Text(label),
  );
}

/// Xulosa yozilayotgani, natijasi yoki xatosi.
class _AiSummary extends StatelessWidget {
  const _AiSummary(this.session, this.state, {required this.onRetry, required this.onDone});
  final Session session;
  final SummaryState state;
  final VoidCallback onRetry;
  final ValueChanged<bool> onDone;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    const body = TextStyle(fontSize: 15, height: 1.5);
    final note = TextStyle(fontSize: 13.5, color: p.muted);
    if (state case SummaryLoading(:final checking)) {
      return Row(
        children: [
          const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 12),
          Expanded(child: Text(
              checking ? 'Xulosa suhbat bilan solishtirilyapti' : "Claude suhbatni o'qiyapti, odatda 10-40 soniya",
              style: body.copyWith(color: p.muted))),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: switch (state) {
        SummaryLoading() => const [],
        SummaryFailed(:final message) => [
          Text(message, style: body),
          const SizedBox(height: 12),
          _SummaryButton('Qayta urinish', onPressed: onRetry),
        ],
        final SummaryReady ready => [
          if (!ready.isStale(session)) ...[_Verdict(session, ready, onDone), const SizedBox(height: 16)],
          Text(ready.summary.asked, style: body),
          _Points('Bajarildi', ready.summary.done, Icons.check_rounded, p.accent),
          _Points('Qoldi', ready.summary.left, Icons.circle_outlined, p.muted),
          const SizedBox(height: 14),
          if (ready.isStale(session)) ...[
            Text('Xulosadan keyin suhbat davom etgan.', style: note),
            const SizedBox(height: 10),
            _SummaryButton('Yangi xulosa', onPressed: onRetry),
          ] else
            Text("AI yozgan, xato bo'lishi mumkin.", style: note),
        ],
      },
    );
  }
}

/// AI fikricha ish tugaganmi. Tugagan bo'lsa, foydalanuvchidan tasdiq so'raydi: belgini faqat u qo'yadi.
class _Verdict extends StatelessWidget {
  const _Verdict(this.session, this.ready, this.onDone);
  final Session session;
  final SummaryReady ready;
  final ValueChanged<bool> onDone;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final asks = ready.awaiting && session.state != SessionState.done && session.state != SessionState.busy;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: ready.finished ? p.accentSoft : p.canvas, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            ready.finished ? "Ish tugaganga o'xshaydi" : "Ish hali tugamaganga o'xshaydi",
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(ready.reason, style: const TextStyle(fontSize: 15, height: 1.45)),
          if (asks) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton(onPressed: () => onDone(true), child: const Text('Ha, yakunlandi')),
                OutlinedButton(onPressed: () => onDone(false), child: const Text("Yo'q, hali bor")),
              ],
            ),
          ] else if (ready.confirmed == false && session.state != SessionState.done) ...[
            const SizedBox(height: 8),
            Text("Siz hali tugamagan deb javob bergansiz.", style: TextStyle(fontSize: 13.5, color: p.muted)),
          ],
        ],
      ),
    );
  }
}

class _Points extends StatelessWidget {
  const _Points(this.title, this.points, this.icon, this.color);
  final String title;
  final List<String> points;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => points.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              for (final point in points)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(padding: const EdgeInsets.only(top: 3), child: Icon(icon, size: 16, color: color)),
                      const SizedBox(width: 10),
                      Expanded(child: Text(point, style: const TextStyle(fontSize: 15, height: 1.45))),
                    ],
                  ),
                ),
            ],
          ),
        );
}

class _Section extends StatelessWidget {
  const _Section(this.title, {required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 30),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        child,
      ],
    ),
  );
}

class _Now extends StatelessWidget {
  const _Now(this.session);
  final Session session;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      StateGlyph(session, size: 44),
      const SizedBox(width: 14),
      Expanded(
        child: Text(session.activity ?? "O'ylayapti", style: const TextStyle(fontSize: 15, height: 1.4)),
      ),
    ],
  );
}

class _Plan extends StatelessWidget {
  const _Plan(this.steps);
  final List<PlanStep> steps;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Column(
      children: [
        for (final s in steps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  switch (s.status) {
                    StepStatus.completed => Icons.check_circle_rounded,
                    StepStatus.inProgress => Icons.adjust_rounded,
                    StepStatus.pending => Icons.circle_outlined,
                  },
                  size: 20,
                  color: s.status == StepStatus.pending ? p.muted : p.accent,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    s.text,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      color: s.status == StepStatus.inProgress ? p.ink : p.muted,
                      fontWeight: s.status == StepStatus.inProgress ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Prompts extends StatelessWidget {
  const _Prompts(this.prompts, this.query);
  final List<Prompt> prompts;
  final String query;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Column(
      children: [
        for (final prompt in prompts.reversed)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            decoration: BoxDecoration(color: p.canvas, borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(clock(prompt.at), style: TextStyle(fontSize: 12.5, color: p.muted)),
                const SizedBox(height: 3),
                Text.rich(
                  highlighted(prompt.text, query, p.mark),
                  style: const TextStyle(fontSize: 14.5, height: 1.45),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
