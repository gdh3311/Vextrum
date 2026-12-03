import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../i18n.dart';
import '../lab_icons.dart';
import '../main.dart';
import '../settings.dart' show apiContextProvider;
import '../team_state.dart';
import '../widgets.dart';

typedef _Query = ({String? regulation, String? pokemon, int limit});

final tournamentsProvider = FutureProvider.family<Json, _Query>((ref, q) async {
  ref.watch(apiContextProvider);
  ref.watch(battleDataVersionProvider);
  final fmt = ref.watch(formatProvider);
  final r = await dio.get('/api/tournaments', queryParameters: {
    'format': fmt,
    if (q.regulation != null) 'regulation': q.regulation,
    if (q.pokemon != null) 'pokemon': q.pokemon,
    'limit': q.limit,
  });
  return r.data as Json;
});

const _gold = Color(0xFFF5C84C), _silver = Color(0xFFB9C4D6), _bronze = Color(0xFFD9925B);

/// 대회 팀 아카이브: 최근 온라인 대회 상위 8팀.
class TournamentsPage extends ConsumerStatefulWidget {
  const TournamentsPage({super.key});
  @override
  ConsumerState<TournamentsPage> createState() => _TournamentsPageState();
}

class _TournamentsPageState extends ConsumerState<TournamentsPage> {
  String? regulation, pokemon;
  int limit = 15;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant);
    final q = (regulation: regulation, pokemon: pokemon, limit: limit);
    return PageBody(children: [
      PageHeader('대회 팀',
          glyph: LabGlyph.star,
          subtitle: '최근 45일 동안 열린 48명 이상 온라인 대회(Limitless)의 상위 8팀입니다. 팀을 눌러 세트를 보고 바로 내 팀으로 저장할 수 있습니다.'),
      AsyncView<Json>(ref.watch(tournamentsProvider(q)), (r) {
        if (r['note'] == 'doubles-only') {
          return Section('싱글배틀 대회 자료가 없습니다',
              child: Text('온라인 대회는 대부분 더블배틀이라 더블배틀에서만 보여 줍니다.', style: muted));
        }
        final events = (r['events'] as List).cast<Json>();
        final usage = (r['usage'] as List).cast<Json>();
        final regs = (r['regulations'] as List).cast<String>();
        final checked = (r['checkedAt'] as String?)?.replaceFirst('T', ' ').substring(0, 16);
        if (regs.isEmpty) {
          return Section('대회 자료를 받는 중입니다',
              subtitle: '처음 열면 최근 대회 결과를 뒤에서 받아 옵니다 (1분 정도)',
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                    onPressed: () => ref.invalidate(tournamentsProvider(q)), child: const Text('다시 불러오기')),
              ));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Section('상위 8팀 채용 순위',
              subtitle: tr('레귤레이션 {} · 대회 {}개 · 팀 {}개 · 누르면 그 포켓몬이 있는 팀만')
                  .replaceFirst('{}', '${r['regulation']}')
                  .replaceFirst('{}', '${r['eventCount']}')
                  .replaceFirst('{}', '${r['teamCount']}'),
              trailing: regs.length > 1
                  ? SegmentedButton<String>(
                      segments: [for (final g in regs) ButtonSegment(value: g, label: Text(g))],
                      selected: {r['regulation'] as String},
                      showSelectedIcon: false,
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                      onSelectionChanged: (v) => setState(() {
                        regulation = v.first;
                        pokemon = null;
                        limit = 15;
                      }),
                    )
                  : null,
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final u in usage.take(24))
                  _UsageChip(u,
                      selected: pokemon == u['id'],
                      onTap: () => setState(() {
                            pokemon = pokemon == u['id'] ? null : u['id'] as String;
                            limit = 15;
                          })),
              ])),
          if (pokemon != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(children: [
                Text(tr('{} 이(가) 있는 팀만 보는 중').replaceFirst(
                    '{}', '${usage.where((u) => u['id'] == pokemon).firstOrNull?['ko'] ?? pokemon}')),
                const SizedBox(width: 8),
                TextButton(onPressed: () => setState(() => pokemon = null), child: const Text('모두 보기')),
              ]),
            ),
          for (final ev in events) _EventCard(ev, key: ValueKey(ev['id'])),
          if ((r['eventCount'] as int) > events.length)
            Center(
              child: OutlinedButton(
                  onPressed: () => setState(() => limit += 15),
                  child: Text(tr('대회 더 보기 · {} / {}')
                      .replaceFirst('{}', '${events.length}')
                      .replaceFirst('{}', '${r['eventCount']}'))),
            ),
          const SizedBox(height: 8),
          Text(
              [
                tr('자료: {}').replaceFirst('{}', '${r['source']}'),
                if (checked != null) tr('{} UTC 확인').replaceFirst('{}', checked),
                tr('능력 포인트는 공개되지 않아 저장할 때 대표 세트 값으로 채웁니다'),
              ].join(' · '),
              style: muted),
        ]);
      }),
    ]);
  }
}

class _UsageChip extends StatelessWidget {
  const _UsageChip(this.u, {required this.selected, required this.onTap});
  final Json u;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wins = u['wins'] as int;
    return Tooltip(
      message: tr('상위 8팀 {}개 · 우승 {}회').replaceFirst('{}', '${u['count']}').replaceFirst('{}', '$wins'),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 3, 10, 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: selected ? cs.primary.withOpacity(.16) : cs.surfaceContainerHighest.withOpacity(.45),
            border: Border.all(color: selected ? cs.primary : Colors.transparent),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Sprite(u['sprite'] as String, size: 32),
            const SizedBox(width: 4),
            Text('${u['ko'] ?? u['name']}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            const SizedBox(width: 6),
            Text(fmtPct(u['pct'] as num), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            if (wins > 0) ...[
              const SizedBox(width: 4),
              const LabIcon(LabGlyph.starFill, size: 12, color: _gold),
              Text('$wins', style: const TextStyle(fontSize: 11.5, color: _gold)),
            ],
          ]),
        ),
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard(this.ev, {super.key});
  final Json ev;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final teams = (ev['teams'] as List).cast<Json>();
    final date = (ev['date'] as String).substring(0, 10).replaceAll('-', '.');
    return Section(
      ev['name'] as String,
      subtitle: tr('{} · {}명 · 레귤레이션 {}')
          .replaceFirst('{}', date)
          .replaceFirst('{}', '${ev['players']}')
          .replaceFirst('{}', '${ev['regulation']}'),
      trailing: Tooltip(
        message: ev['url'] as String,
        child: TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: ev['url'] as String));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('대회 링크를 복사했습니다')));
            }
          },
          icon: LabIcon(LabGlyph.link, size: 16, color: cs.primary),
          label: const Text('링크 복사'),
        ),
      ),
      child: Column(children: [for (final t in teams) _TeamRow(ev, t)]),
    );
  }
}

class _TeamRow extends ConsumerStatefulWidget {
  const _TeamRow(this.ev, this.t);
  final Json ev, t;
  @override
  ConsumerState<_TeamRow> createState() => _TeamRowState();
}

class _TeamRowState extends ConsumerState<_TeamRow> {
  bool open = false, saving = false;

  Future<void> _save() async {
    final t = widget.t;
    final members = (t['members'] as List).cast<Json>().where((m) => m['id'] != null);
    final sets = [
      for (final m in members)
        {
          'id': m['id'],
          'item': m['item'],
          'ability': m['ability'],
          'nature': m['nature'],
          'moves': [for (final mv in (m['moves'] as List).cast<Json>()) mv['name']],
          'mega': m['mega'],
        }
    ];
    setState(() => saving = true);
    try {
      await ref.read(teamProvider.notifier).saveParty(
          '${t['player']} · ${tr('{}위').replaceFirst('{}', '${t['placing']}')}', sets, ref.read(formatProvider));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('새 팀으로 저장했습니다'),
        action: SnackBarAction(label: tr('팀 빌더'), onPressed: () => context.go('/team')),
      ));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('파티를 저장하지 못했습니다')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = widget.t;
    final members = (t['members'] as List).cast<Json>();
    final place = t['placing'] as int;
    final rec = (t['record'] ?? const {}) as Map;
    final medal = place == 1 ? _gold : place == 2 ? _silver : place <= 4 ? _bronze : cs.onSurfaceVariant;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: cs.surfaceContainerHighest.withOpacity(open ? .5 : .28),
      ),
      child: Column(children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => open = !open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
            child: LayoutBuilder(builder: (context, c) {
              final narrow = c.maxWidth < 620;
              final who = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${t['player']}',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                Text(
                    [
                      if (t['country'] != null) '${t['country']}',
                      '${rec['wins'] ?? 0}-${rec['losses'] ?? 0}${(rec['ties'] ?? 0) != 0 ? '-${rec['ties']}' : ''}',
                    ].join(' · '),
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]);
              final sprites = Row(mainAxisSize: MainAxisSize.min, children: [
                for (final m in members)
                  Tooltip(
                    message: '${m['ko'] ?? m['name']}${m['itemKo'] != null ? ' @ ${m['itemKo']}' : ''}',
                    child: m['sprite'] == null ? const SizedBox(width: 44) : Sprite(m['sprite'] as String, size: 44),
                  ),
              ]);
              return Row(children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: medal.withOpacity(.18),
                      border: Border.all(color: medal.withOpacity(.7))),
                  child: Text('$place', style: TextStyle(fontWeight: FontWeight.w900, color: medal)),
                ),
                const SizedBox(width: 10),
                if (narrow)
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [who, sprites]))
                else ...[
                  SizedBox(width: 170, child: who),
                  Expanded(child: Align(alignment: Alignment.centerLeft, child: sprites)),
                ],
                IconButton(
                  tooltip: tr('새 팀으로 저장'),
                  onPressed: saving ? null : _save,
                  icon: saving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : LabIcon(LabGlyph.save, size: 19, color: cs.primary),
                ),
                LabIcon(open ? LabGlyph.up : LabGlyph.down, size: 18, color: cs.onSurfaceVariant),
              ]);
            }),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            child: LayoutBuilder(builder: (context, c) {
              final cols = c.maxWidth >= 900 ? 3 : c.maxWidth >= 560 ? 2 : 1;
              final w = (c.maxWidth - (cols - 1) * 8) / cols;
              return Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in members) SizedBox(width: w, child: _SetBox(m)),
              ]);
            }),
          ),
      ]),
    );
  }
}

class _SetBox extends StatelessWidget {
  const _SetBox(this.m);
  final Json m;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    final moves = (m['moves'] as List).cast<Json>();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (m['sprite'] != null) Sprite(m['sprite'] as String, size: 40),
          const SizedBox(width: 6),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${m['ko'] ?? m['name']}',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              Wrap(spacing: 3, children: [for (final t in (m['types'] as List).cast<String>()) TypeChip(t, dense: true)]),
            ]),
          ),
        ]),
        const SizedBox(height: 6),
        Text('@ ${m['itemKo'] ?? m['item'] ?? '-'}', style: const TextStyle(fontSize: 12.5)),
        Text(
            [
              '${m['abilityKo'] ?? m['ability'] ?? '-'}',
              if (m['nature'] != null) '${m['natureKo'] ?? m['nature']}',
            ].join(' · '),
            style: muted),
        const SizedBox(height: 6),
        Wrap(spacing: 4, runSpacing: 4, children: [
          for (final mv in moves) MoveChip(mv['name'] as String, ko: mv['ko'] as String?, type: mv['type'] as String?),
        ]),
      ]),
    );
  }
}
