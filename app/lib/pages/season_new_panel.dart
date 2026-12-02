import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../i18n.dart';
import '../settings.dart' show apiContextProvider;
import '../widgets.dart';

/// 이번 레귤레이션에서 새로 나온 포켓몬·메가진화·도구와 예상 쓰임새 (/api/season-new)
final seasonNewProvider = FutureProvider<Json>((ref) async {
  ref.watch(apiContextProvider);
  ref.watch(battleDataVersionProvider);
  final fmt = ref.watch(formatProvider);
  return (await dio.get('/api/season-new', queryParameters: {'format': fmt})).data as Json;
});

const _styleColor = {
  '물리 어태커': Color(0xFFFF8A65),
  '특수 어태커': Color(0xFF7FA8FF),
  '양면 어태커': Color(0xFFC59BFF),
  '서포터': Color(0xFF5FD3A6),
  '탱커': Color(0xFFE0B354),
};

class SeasonNewPanel extends ConsumerStatefulWidget {
  const SeasonNewPanel({super.key});
  @override
  ConsumerState<SeasonNewPanel> createState() => _SeasonNewPanelState();
}

class _SeasonNewPanelState extends ConsumerState<SeasonNewPanel> {
  String tab = 'pokemon';
  bool allMons = false, allItems = false;

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(seasonNewProvider);
    final cs = Theme.of(context).colorScheme;
    return data.when(
      loading: () => const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
      error: (_, __) => TextButton(
          onPressed: () => ref.invalidate(seasonNewProvider), child: const Text('새로 나온 것 다시 불러오기')),
      data: (d) {
        final mons = (d['pokemon'] as List).cast<Json>();
        final megas = (d['megas'] as List).cast<Json>();
        final items = (d['items'] as List).cast<Json>();
        if (mons.isEmpty && megas.isEmpty && items.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final (key, label, n) in [
              ('pokemon', '새 포켓몬', mons.length),
              ('megas', '새 메가진화', megas.length),
              ('items', '새 도구', items.length),
            ])
              if (n > 0)
                ChoiceChip(
                  label: Text('${tr(label)} $n'),
                  selected: tab == key,
                  onSelected: (_) => setState(() => tab = key),
                ),
          ]),
          const SizedBox(height: 6),
          Text(
              tab == 'items'
                  ? '이미 쓰는 포켓몬이 있으면 채용률을, 없으면 효과에 맞는 상위 포켓몬을 보여 줍니다.'
                  : '랭킹에 채용 기록이 있으면 실제 채용 세트, 없으면 능력치·기술표로 만든 예상 세트입니다.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          const SizedBox(height: 10),
          if (tab == 'pokemon') ...[
            _Grid([for (final m in allMons ? mons : mons.take(8)) _MonCard(m)]),
            if (mons.length > 8)
              TextButton(
                  onPressed: () => setState(() => allMons = !allMons),
                  child: Text(allMons ? tr('접기') : tr('모두 보기 ({}개)').replaceFirst('{}', '${mons.length}'))),
          ] else if (tab == 'megas')
            _Grid([for (final m in megas) _MegaCard(m)])
          else ...[
            for (final i in allItems ? items : items.take(10)) _ItemRow(i),
            if (items.length > 10)
              TextButton(
                  onPressed: () => setState(() => allItems = !allItems),
                  child: Text(allItems ? tr('접기') : tr('모두 보기 ({}개)').replaceFirst('{}', '${items.length}'))),
          ],
        ]);
      },
    );
  }
}

class _Grid extends StatelessWidget {
  final List<Widget> children;
  const _Grid(this.children);
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth >= 900 ? 3 : (c.maxWidth >= 560 ? 2 : 1);
        final w = (c.maxWidth - (cols - 1) * 10) / cols;
        return Wrap(spacing: 10, runSpacing: 10, children: [for (final w0 in children) SizedBox(width: w, child: w0)]);
      });
}

Widget _styleChip(String style) {
  final color = _styleColor[style] ?? const Color(0xFF9FB3C8);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: color.withOpacity(.16), borderRadius: BorderRadius.circular(6)),
    child: Text(style, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
  );
}

class _Card extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  const _Card({required this.child, this.onTap});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainer.withOpacity(.6),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.all(12), child: child),
      ),
    );
  }
}

class _MonCard extends StatelessWidget {
  final Json m;
  const _MonCard(this.m);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final set = m['set'] as Json;
    final rank = m['rank'];
    final item = set['item'] as Json?;
    final ability = set['ability'] as Json?;
    return _Card(
      onTap: () => context.push(pokemonPath(m['id'] as String)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          SpriteBadge(m['sprite'] as String, size: 44, type: (m['types'] as List).firstOrNull as String?),
          const SizedBox(width: 9),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                    child: Text('${m['ko'] ?? m['name']}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800))),
                const SizedBox(width: 6),
                Text(rank == null ? tr('순위 없음') : tr('{}위').replaceFirst('{}', '$rank'),
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700, color: rank == null ? cs.onSurfaceVariant : cs.primary)),
              ]),
              const SizedBox(height: 3),
              TypeRow(m['types'] as List, dense: true),
            ]),
          ),
          _styleChip(m['style'] as String),
        ]),
        const SizedBox(height: 8),
        Text((m['tags'] as List).join(' · '), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        Wrap(spacing: 5, runSpacing: 5, children: [
          for (final mv in (set['moves'] as List).cast<Json>())
            MoveChip(mv['name'] as String, ko: mv['ko'] as String?, type: mv['type'] as String?),
        ]),
        const SizedBox(height: 7),
        Row(children: [
          if (item != null) ...[
            ItemIcon(item['name'] as String, size: 20),
            const SizedBox(width: 4),
            Flexible(child: Text('${item['ko']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5))),
            const SizedBox(width: 10),
          ],
          if (ability != null)
            Flexible(
                child: Text('${ability['ko']}',
                    overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant))),
        ]),
        const SizedBox(height: 5),
        Text(set['basis'] as String, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

class _MegaCard extends StatelessWidget {
  final Json m;
  const _MegaCard(this.m);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final stone = m['stone'] as Json;
    final ability = m['ability'] as Json;
    return _Card(
      onTap: () => context.push(pokemonPath(m['id'] as String)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          SpriteBadge(m['sprite'] as String, size: 44, type: (m['types'] as List).firstOrNull as String?),
          const SizedBox(width: 9),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${m['ko'] ?? m['name']}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
              const SizedBox(height: 3),
              TypeRow(m['types'] as List, dense: true),
            ]),
          ),
          _styleChip(m['style'] as String),
        ]),
        const SizedBox(height: 8),
        Text(tr('특성 {} · 종족값 합계 {}').replaceFirst('{}', '${ability['ko']}').replaceFirst('{}', '${m['baseTotal']}'),
            style: const TextStyle(fontSize: 12.5)),
        const SizedBox(height: 3),
        Text((m['tags'] as List).join(' · '), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        Row(children: [
          ItemIcon(stone['name'] as String, size: 20),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
                stone['pct'] == null
                    ? '${stone['ko']} · ${tr('아직 채용 기록 없음')}'
                    : tr('{} · {} 중 {} 채용')
                        .replaceFirst('{}', '${stone['ko']}')
                        .replaceFirst('{}', '${(m['base'] as Json)['ko']}')
                        .replaceFirst('{}', fmtPct(stone['pct'] as num)),
                style: const TextStyle(fontSize: 12.5)),
          ),
        ]),
      ]),
    );
  }
}

class _ItemRow extends StatelessWidget {
  final Json i;
  const _ItemRow(this.i);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final users = (i['users'] as List).cast<Json>();
    final fits = (i['fits'] as List).cast<Json>();
    final who = users.isNotEmpty ? users : fits;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ItemIcon(i['name'] as String, size: 28),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('${i['ko']}', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
              if (i['simulated'] != true)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(5)),
                  child: Text('모의전 미반영', style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
                ),
            ]),
            const SizedBox(height: 2),
            Text('${i['use']}', style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
            if (who.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(users.isNotEmpty ? tr('쓰는 포켓몬') : tr('어울리는 포켓몬'),
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
                for (final m in who)
                  MonPill(m,
                      caption: m['pct'] == null ? null : fmtPct(m['pct'] as num),
                      onTap: () => context.push(pokemonPath(m['id'] as String))),
              ]),
            ],
          ]),
        ),
      ]),
    );
  }
}
