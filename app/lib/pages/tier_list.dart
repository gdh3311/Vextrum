import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../i18n.dart';
import '../settings.dart' show apiContextProvider;
import '../widgets.dart';

final tierListProvider = FutureProvider<Json>((ref) async {
  ref.watch(apiContextProvider);
  ref.watch(battleDataVersionProvider);
  final fmt = ref.watch(formatProvider);
  return (await dio.get('/api/tiers', queryParameters: {'format': fmt})).data as Json;
});

const tierColor = {
  'S': Color(0xFFFF5D73),
  'A': Color(0xFFFF9F43),
  'B': Color(0xFFF5C84C),
  'C': Color(0xFF5FD3A6),
  'D': Color(0xFF7FA8FF),
};

/// S~D 티어표. 사용 순위와 상위 랭커 파티 채용 비율을 합친 점수로 나눈다.
class TierBoard extends ConsumerWidget {
  const TierBoard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    return AsyncView<Json>(ref.watch(tierListProvider), (r) {
      final tiers = (r['tiers'] as List).cast<Json>();
      final basis = r['basis'] == 'rank+ranker'
          ? tr('사용 순위 60% + {} 상위 100위 파티 {}개 중 채용 비율 40%')
              .replaceFirst('{}', '${r['rankerSeason']}')
              .replaceFirst('{}', '${r['rankerTeams']}')
          : tr('사용 순위 기준 (이 형식은 랭커 파티 자료가 없습니다)');
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(basis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        if (r['basis'] == 'rank+ranker')
          Text('* 표시는 그 시즌에 없던 포켓몬이라 비슷한 순위의 평균 비율로 어림했습니다',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(height: 12),
        for (final t in tiers) _TierRow(t),
      ]);
    });
  }
}

class _TierRow extends StatelessWidget {
  const _TierRow(this.t);
  final Json t;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final name = t['tier'] as String;
    final color = tierColor[name] ?? cs.primary;
    final mons = (t['mons'] as List).cast<Json>();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(.35)),
        color: color.withOpacity(.05),
      ),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            width: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withOpacity(.85),
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(11)),
            ),
            child: Text(name, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: Colors.black87)),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(spacing: 6, runSpacing: 6, children: [for (final m in mons) _TierMon(m)]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _TierMon extends StatelessWidget {
  const _TierMon(this.m);
  final Json m;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final delta = m['delta'] as int?;
    final ranker = m['ranker'] as num?;
    final tip = [
      '${m['ko'] ?? m['name']}${m['mega'] != null ? ' → ${m['mega']}' : ''}',
      tr('사용 {}위').replaceFirst('{}', '${m['rank']}'),
      if (ranker != null)
        tr('랭커 파티 {}% ({}개)').replaceFirst('{}', '$ranker').replaceFirst('{}', '${m['rankerTeams']}')
      else
        tr('랭커 자료 없음 (이번 시즌 새로 참가)'),
      if (delta != null && delta != 0) tr('지난 시즌보다 {}').replaceFirst('{}', delta > 0 ? '▲$delta' : '▼${-delta}'),
      tr(m['style'] as String),
    ].join('\n');
    return Tooltip(
      message: tip,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => context.push('/pokemon/${m['id']}'),
        child: Container(
          width: 84,
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: cs.surfaceContainerHighest.withOpacity(.45),
          ),
          child: Column(children: [
            Sprite(m['sprite'] as String, size: 48),
            Text('${m['ko'] ?? m['name']}',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('#${m['rank']}', style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
              if (delta != null && delta != 0) ...[
                const SizedBox(width: 3),
                Text(delta > 0 ? '▲$delta' : '▼${-delta}',
                    style: TextStyle(
                        fontSize: 10.5, color: delta > 0 ? const Color(0xFF34C77B) : const Color(0xFFF0616D))),
              ],
              if (m['estimated'] == true)
                Text(' *', style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
            ]),
          ]),
        ),
      ),
    );
  }
}
