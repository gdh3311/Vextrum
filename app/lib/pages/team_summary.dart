import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api.dart';
import '../i18n.dart';
import '../lab_icons.dart';
import '../widgets.dart';
import 'team_guide.dart';

const _good = Color(0xFF34C77B);
const _bad = Color(0xFFF0616D);
const _even = Color(0xFFE0A93B);

/// 카드 바로 아래에 늘 보이는 팀 요약: 역할마다 몇 마리가 맡는지와 꼭 확인할 문제.
class TeamOverview extends ConsumerWidget {
  final Json analysis;
  const TeamOverview(this.analysis, {super.key});

  static (Color, String) statusLook(String status, ColorScheme cs) => switch (status) {
        'missing' => (_bad, '없음'),
        'short' => (_even, '없음'),
        'thin' => (_even, '부족'),
        'many' => (cs.primary, '중복'),
        'none' => (cs.onSurfaceVariant, '없음'),
        _ => (_good, '충분'),
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final tiles = ((analysis['summary'] ?? const []) as List).cast<Json>();
    if (tiles.isEmpty) return const SizedBox();
    final warnings = (analysis['warnings'] as List).cast<Json>();
    final serious = warnings.where((w) => w['severity'] != 'low').toList();
    final rest = warnings.length - serious.take(3).length;
    final counter = ((analysis['counterplay'] ?? const []) as List).cast<Json>();
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Text('팀 요약', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(width: 10),
            Expanded(
              child: Text('역할마다 맡은 포켓몬 수 · 위에 올리면 누가 맡는지 보입니다',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final t in tiles) _Tile(t)]),
          if (serious.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('꼭 확인할 문제', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
            const SizedBox(height: 6),
            for (final w in serious.take(3))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: LabIcon(LabGlyph.alert, size: 16, color: w['severity'] == 'high' ? _bad : _even),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(TextSpan(children: [
                      TextSpan(
                          text: w['type'] != null
                              ? (w['text'] as String).replaceFirst('${w['type']} 타입', '${typeKo[w['type']] ?? w['type']} 타입')
                              : w['text'] as String,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      const TextSpan(text: '  '),
                      TextSpan(text: w['detail'] as String, style: TextStyle(color: cs.onSurfaceVariant)),
                    ]), style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                ]),
              ),
          ],
          if (rest > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                onPressed: () => ref.read(teamTabProvider.notifier).state = 'analysis',
                child: Text(tr('그 밖의 문제 {}건 더 보기 (약점 · 상성 분석)').replaceFirst('{}', '$rest')),
              ),
            ),
          if (counter.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(children: [
              Text('대응 수단', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
              const SizedBox(width: 8),
              Expanded(
                child: Text('메타의 자주 쓰이는 전략에 맞설 포켓몬 · 숫자는 메타 상위 30마리 중 그 전략을 쓰는 수',
                    style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ]),
            const SizedBox(height: 6),
            for (final c in counter) _CounterRow(c),
          ],
        ]),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final Json t;
  const _Tile(this.t);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (color, word) = TeamOverview.statusLook(t['status'] as String, cs);
    final count = t['count'] as int;
    final kinds = (t['kinds'] as List).cast<String>();
    final who = (t['who'] as List).cast<String>();
    final tip = [
      if (who.isNotEmpty) who.join(', ') else tr('맡은 포켓몬 없음'),
      if (kinds.length > 1) kinds.join(' · '),
      if ((t['note'] as String).isNotEmpty) t['note'] as String,
    ].join('\n');
    final alert = t['status'] == 'missing' || t['status'] == 'short' || t['status'] == 'thin';
    return Tooltip(
      message: tip,
      child: Container(
        width: 128,
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: alert ? color.withOpacity(.10) : cs.surfaceContainerHighest.withOpacity(.5),
          border: Border.all(color: alert ? color.withOpacity(.55) : cs.outlineVariant.withOpacity(.6)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t['label'] as String,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Text(tr('{}마리').replaceFirst('{}', '$count'),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            if (kinds.length > 1) ...[
              const SizedBox(width: 4),
              Text(tr('{}종').replaceFirst('{}', '${kinds.length}'),
                  style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
            ],
            const Spacer(),
            Text(word, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
          ]),
        ]),
      ),
    );
  }
}

class _CounterRow extends StatelessWidget {
  final Json c;
  const _CounterRow(this.c);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final status = c['status'] as String;
    final (color, word) = switch (status) {
      'none' => (_bad, '대응 없음'),
      'thin' => (_even, '부족'),
      'quiet' => (cs.onSurfaceVariant, '드묾'),
      _ => (_good, '충분'),
    };
    final answers = (c['answers'] as List).cast<Json>();
    final metaWho = (c['metaWho'] as List).cast<String>();
    final meta = c['meta'] as int;
    final tip = [
      c['about'] as String,
      if (metaWho.isNotEmpty) '${tr('메타에서 쓰는 포켓몬')}: ${metaWho.join(', ')}${meta > metaWho.length ? ' …' : ''}',
    ].join('\n');
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Tooltip(
        message: tip,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 72,
            padding: const EdgeInsets.symmetric(vertical: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withOpacity(.12),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: color.withOpacity(.5)),
            ),
            child: Text(word, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 112,
            child: Text(c['label'] as String,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          Expanded(
            child: Text(
              answers.isEmpty
                  ? tr('맞설 포켓몬 없음')
                  : answers.map((a) => '${a['who']} (${(a['how'] as List).map((h) => tr(h as String)).join(', ')})').join(' · '),
              style: TextStyle(fontSize: 12.5, color: answers.isEmpty ? color : cs.onSurfaceVariant),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Text(meta > 0 ? tr('메타 {}마리').replaceFirst('{}', '$meta') : tr('메타 거의 없음'),
              style: TextStyle(fontSize: 11.5, color: meta >= 5 && status == 'none' ? _bad : cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}
