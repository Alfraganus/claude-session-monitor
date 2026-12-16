import 'package:flutter/material.dart';

import '../data/session.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

/// Bo'limlar. Izohi bor bo'lim bo'sh bo'lsa ham ko'rinadi, izohi yo'g'i yashirinadi.
const _groups = [
  (SessionState.waiting, 'Sizni kutyapti', 'Javob kutayotgan sessiya yo\'q'),
  (SessionState.busy, 'Jarayonda', 'Hozir ishlayotgan sessiya yo\'q'),
  (SessionState.unfinished, 'Chala qolgan', null),
  (SessionState.answered, 'Javob tayyor', null),
  (SessionState.done, 'Yakunlanganlar', 'Ish tugagach, sessiyani ochib "Yakunlandi" tugmasini bosing'),
];

class SessionList extends StatelessWidget {
  const SessionList({
    super.key,
    required this.sessions,
    required this.query,
    required this.selectedId,
    required this.onSelect,
    required this.automatedCount,
    required this.showAutomated,
    required this.onToggleAutomated,
  });

  final List<Session> sessions;
  final String query;
  final String? selectedId;
  final ValueChanged<Session> onSelect;
  final int automatedCount;
  final bool showAutomated;
  final VoidCallback onToggleAutomated;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return CustomScrollView(
      slivers: [
        if (sessions.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 24, 12, 16),
              child: Text(
                query.isEmpty
                    ? "Oxirgi kunlarda sessiya bo'lmagan. Claude Code'da ish boshlasangiz, shu yerda ko'rinadi."
                    : "Mos sessiya topilmadi. Topshiriqdagi boshqa so'z bilan qidirib ko'ring.",
                style: TextStyle(color: p.muted, height: 1.45),
              ),
            ),
          ),
        if (sessions.isNotEmpty)
          for (final (state, name, empty) in _groups) ..._group(p, state, name, query.isEmpty ? empty : null),
        if (automatedCount > 0)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 16),
              child: Tooltip(
                message: 'Skriptlar "claude -p" yoki SDK orqali ishga tushirgan sessiyalar',
                child: TextButton.icon(
                  onPressed: onToggleAutomated,
                  style: TextButton.styleFrom(
                    foregroundColor: p.muted,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: Icon(showAutomated ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
                  label: Text(
                    showAutomated
                        ? 'Avtomatik sessiyalarni yashirish ($automatedCount)'
                        : "Avtomatik sessiyalarni ko'rsatish ($automatedCount)",
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _group(Palette p, SessionState state, String name, String? empty) {
    final items = sessions.where((s) => s.state == state).toList();
    if (items.isEmpty && empty == null) return const [];
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
          child: Text.rich(
            TextSpan(
              text: name,
              children: [
                TextSpan(
                  text: '  ${items.length}',
                  style: TextStyle(color: p.muted, fontWeight: FontWeight.w400),
                ),
              ],
            ),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.forState(state)),
          ),
        ),
      ),
      if (items.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            child: Text(empty!, style: TextStyle(fontSize: 13.5, color: p.muted)),
          ),
        ),
      SliverList.builder(
        itemCount: items.length,
        itemBuilder: (_, i) => _Row(
          key: ValueKey(items[i].id),
          session: items[i],
          query: query,
          selected: items[i].id == selectedId,
          onTap: () => onSelect(items[i]),
        ),
      ),
    ];
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.session, required this.query, required this.selected, required this.onTap});

  final Session session;
  final String query;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final s = session;
    final status = switch (s.state) {
      SessionState.waiting => s.reason,
      SessionState.busy => s.currentStep?.text ?? s.activity,
      _ => null,
    };
    final time = s.state == SessionState.busy ? running(s.since) : ago(s.since);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? p.panel : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          // Shaffof rang bo'lmasin: Flutter uni hover paytida to'liq qora qilib chizadi
          hoverColor: selected ? p.panel : p.hover,
          child: Semantics(
            selected: selected,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                crossAxisAlignment: status == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                children: [
                  StateGlyph(s),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          highlighted(s.title, query, p.mark),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          [s.project, time].where((x) => x.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: p.muted),
                        ),
                        if (status != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Text(
                              status,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13.5, height: 1.35, color: p.forState(s.state)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
