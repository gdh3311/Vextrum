import 'package:flutter/material.dart' hide Text, Tooltip;

import '../api.dart';
import '../i18n.dart';
import '../widgets.dart';

const _styleColor = {
  '물리 어태커': Color(0xFFFF8A65),
  '특수 어태커': Color(0xFF7FA8FF),
  '양면 어태커': Color(0xFFC59BFF),
  '서포터': Color(0xFF5FD3A6),
  '탱커': Color(0xFFE0B354),
};

Color _statColor(num v) => v >= 120
    ? const Color(0xFF34C7A5)
    : v >= 90
        ? const Color(0xFF7BCB5A)
        : v >= 60
            ? const Color(0xFFE5B84B)
            : const Color(0xFFE5735B);

/// 메타 행을 펼쳤을 때 맨 위: 어떤 형인지, 종족값, 특성·메가, 배울 수 있는 기술.
class PokemonProfile extends StatelessWidget {
  final Json d;
  final Json profile;
  final double columnWidth;
  final int columns;
  const PokemonProfile(this.d, this.profile, {super.key, required this.columnWidth, required this.columns});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant, fontWeight: FontWeight.w500);
    final style = profile['style'] as String;
    final color = _styleColor[style] ?? cs.primary;
    final split = (profile['split'] as Map).cast<String, num>();
    final base = (profile['base'] as Map).cast<String, num>();
    final megas = ((d['megas'] as List?) ?? const []).cast<Json>();
    final abilities = ((d['abilities'] as List?) ?? const []).cast<Json>();
    final learnset = ((d['learnset'] as List?) ?? const []).cast<Json>();

    final kind = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('어떤 형인가', style: label),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
            color: color.withOpacity(.16),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withOpacity(.5))),
        child: Text(style, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: color)),
      ),
      const SizedBox(height: 6),
      Text(profile['note'] as String, style: const TextStyle(fontSize: 13)),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final t in (profile['tags'] as List).cast<String>())
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withOpacity(.6), borderRadius: BorderRadius.circular(20)),
            child: Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
      ]),
      const SizedBox(height: 12),
      // 물리·특수·보조 비율 막대
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          height: 8,
          child: Row(children: [
            for (final (k, c) in [
              ('physical', const Color(0xFFFF8A65)),
              ('special', const Color(0xFF7FA8FF)),
              ('status', const Color(0xFF5FD3A6)),
            ])
              if ((split[k] ?? 0) > 0) Expanded(flex: split[k]!.round(), child: ColoredBox(color: c)),
          ]),
        ),
      ),
      const SizedBox(height: 5),
      Text(
          tr('물리 {} · 특수 {} · 보조 {}')
              .replaceFirst('{}', '${split['physical']}%')
              .replaceFirst('{}', '${split['special']}%')
              .replaceFirst('{}', '${split['status']}%'),
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      Text(profile['basis'] as String, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
    ]);

    final stats = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(tr('종족값 (합계 {})').replaceFirst('{}', '${profile['baseTotal']}'), style: label),
      const SizedBox(height: 8),
      for (final k in statKeys)
        Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Row(children: [
            SizedBox(width: 42, child: Text(statKo[k]!, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant))),
            SizedBox(
              width: 32,
              child: Text('${base[k]}',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: ((base[k] ?? 0) / 200).clamp(0, 1).toDouble(),
                  minHeight: 7,
                  color: _statColor(base[k] ?? 0),
                  backgroundColor: cs.surfaceContainerHighest.withOpacity(.5),
                ),
              ),
            ),
          ]),
        ),
      Text(
          tr('Lv.50 능력치 {}').replaceFirst('{}',
              statKeys.map((k) => '${(d['stats'] as Map)[k]}').join('/')),
          style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
    ]);

    final traits = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('특성', style: label),
      const SizedBox(height: 6),
      for (final a in abilities)
        Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Text('${a['ko'] ?? a['name']}${a['ko'] != null ? '  ·  ${a['name']}' : ''}',
              style: const TextStyle(fontSize: 13)),
        ),
      if (megas.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text('메가진화', style: label),
        const SizedBox(height: 6),
        for (final m in megas)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Sprite(m['sprite'] as String, size: 34),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${m['ko'] ?? m['name']}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Row(children: [
                    TypeRow(m['types'] as List, dense: true),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                          ((m['abilities'] as List?) ?? const [])
                              .cast<Json>()
                              .map((a) => a['ko'] ?? a['name'])
                              .join(', '),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ),
                  ]),
                ]),
              ),
            ]),
          ),
      ],
    ]);

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 24, runSpacing: 18, children: [
        SizedBox(width: columnWidth, child: kind),
        SizedBox(width: columnWidth, child: stats),
        SizedBox(width: columnWidth, child: traits),
      ]),
      if (learnset.isNotEmpty) ...[
        const SizedBox(height: 16),
        LearnsetBox(learnset),
      ],
    ]);
  }
}

/// 배울 수 있는 기술: 분류로 거르고 위력순으로. 처음에는 일부만 보이고 '모두 보기'로 펼친다.
class LearnsetBox extends StatefulWidget {
  final List<Json> moves;
  const LearnsetBox(this.moves, {super.key});
  @override
  State<LearnsetBox> createState() => _LearnsetBoxState();
}

class _LearnsetBoxState extends State<LearnsetBox> {
  static const preview = 18;
  String category = 'all';
  bool all = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final count = {
      for (final c in ['Physical', 'Special', 'Status']) c: widget.moves.where((m) => m['category'] == c).length,
    };
    final rows = widget.moves.where((m) => category == 'all' || m['category'] == category).toList()
      ..sort((a, b) {
        final order = ['Physical', 'Special', 'Status'];
        final c = order.indexOf(a['category'] as String).compareTo(order.indexOf(b['category'] as String));
        if (category == 'all' && c != 0) return c;
        return ((b['power'] ?? 0) as num).compareTo((a['power'] ?? 0) as num);
      });
    final shown = all ? rows : rows.take(preview).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(tr('배울 수 있는 기술 {}개').replaceFirst('{}', '${widget.moves.length}'),
            style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant, fontWeight: FontWeight.w500)),
        for (final (key, name) in [
          ('all', '전체'),
          ('Physical', '물리'),
          ('Special', '특수'),
          ('Status', '변화'),
        ])
          ChoiceChip(
            label: Text(key == 'all' ? tr(name) : '${tr(name)} ${count[key]}'),
            selected: category == key,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => setState(() => category = key),
          ),
      ]),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final m in shown) _MoveTag(m),
      ]),
      if (rows.length > preview)
        TextButton(
          onPressed: () => setState(() => all = !all),
          child: Text(all ? tr('접기') : tr('모두 보기 ({}개)').replaceFirst('{}', '${rows.length}')),
        ),
    ]);
  }
}

class _MoveTag extends StatelessWidget {
  final Json m;
  const _MoveTag(this.m);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final power = m['power'] as num?;
    final category = m['category'] as String?;
    final tip = [
      '${m['ko'] ?? m['name']} · ${m['name']}',
      if (power != null && power > 0) '${tr('위력')} $power',
      if (m['accuracy'] != null) '${tr('명중')} ${m['accuracy']}',
      if ((m['priority'] ?? 0) != 0) '${tr('우선도')} ${m['priority']}',
    ].join(' · ');
    return Tooltip(
      message: tip,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: cs.outlineVariant),
            color: cs.surfaceContainer.withOpacity(.6)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (m['type'] != null) ...[TypeDot(m['type'] as String), const SizedBox(width: 6)],
          Text('${m['ko'] ?? m['name']}', style: const TextStyle(fontSize: 12.5)),
          if (power != null && power > 0) ...[
            const SizedBox(width: 5),
            Text('$power',
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: category == 'Physical' ? const Color(0xFFFF8A65) : const Color(0xFF7FA8FF))),
          ],
        ]),
      ),
    );
  }
}
