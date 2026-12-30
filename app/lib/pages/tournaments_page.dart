import 'dart:async';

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

String tournamentDateLabel(Object? value) {
  if (value is! String) return '—';
  final date = value.trim();
  if (date.length < 10 || DateTime.tryParse(date) == null) return '—';
  return date.substring(0, 10).replaceAll('-', '.');
}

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

final tournamentSimProvider = FutureProvider<Json>((ref) async {
  ref.watch(apiContextProvider);
  ref.watch(battleDataVersionProvider);
  final fmt = ref.watch(formatProvider);
  final r = await dio.get('/api/tournaments/sim', queryParameters: {'format': fmt, 'limit': 10});
  return r.data as Json;
});

Future<void> _saveSets(BuildContext context, WidgetRef ref, String name, List<Map<String, dynamic>> sets) async {
  try {
    await ref.read(teamProvider.notifier).saveParty(name, sets, ref.read(formatProvider));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('새 팀으로 저장했습니다'),
      action: SnackBarAction(label: tr('팀 빌더'), onPressed: () => context.go('/team')),
    ));
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('파티를 저장하지 못했습니다')));
    }
  }
}

const _gold = Color(0xFFF5C84C), _silver = Color(0xFFB9C4D6), _bronze = Color(0xFFD9925B);

/// 대회 팀 아카이브: 최근 온라인 대회 상위 8팀.
class TournamentsPage extends ConsumerStatefulWidget {
  const TournamentsPage({super.key});
  @override
  ConsumerState<TournamentsPage> createState() => _TournamentsPageState();
}

class _TournamentsPageState extends ConsumerState<TournamentsPage> {
  String? regulation, pokemon;
  int limit = 15, typeLimit = 12;
  String view = 'types';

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
          return Section('싱글배틀 대회 자료가 없습니다', child: Text('온라인 대회는 대부분 더블배틀이라 더블배틀에서만 보여 줍니다.', style: muted));
        }
        final events = (r['events'] as List).cast<Json>();
        final usage = (r['usage'] as List).cast<Json>();
        final regs = (r['regulations'] as List).cast<String>();
        final archetypes = ((r['archetypes'] ?? const []) as List).cast<Json>();
        final sleepers = ((r['sleepers'] ?? const []) as List).cast<Json>();
        final shown = view == 'sim' && pokemon != null ? 'types' : view;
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
                        typeLimit = 12;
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
                            typeLimit = 12;
                          })),
              ])),
          if (sleepers.isNotEmpty)
            Section('랭크보다 대회에서 강한 포켓몬',
                subtitle: '대회 상위 8팀 채용 순위가 랭크배틀 사용 순위보다 10계단 이상 높은 포켓몬 · 랭크 상대가 덜 대비하는 픽 후보',
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final u in sleepers)
                    _UsageChip(u,
                        selected: pokemon == u['id'],
                        showRanks: true,
                        onTap: () => setState(() {
                              pokemon = pokemon == u['id'] ? null : u['id'] as String;
                              limit = 15;
                              typeLimit = 12;
                            })),
                ])),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'types', label: Text(tr('팀 유형 {}').replaceFirst('{}', '${r['archetypeCount'] ?? archetypes.length}'))),
                  ButtonSegment(value: 'events', label: Text(tr('대회별 팀 {}').replaceFirst('{}', '${r['teamCount']}'))),
                  if (pokemon == null) const ButtonSegment(value: 'sim', label: Text('시뮬레이션 순위')),
                ],
                selected: {shown},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => view = v.first),
              ),
            ),
          ),
          if (shown == 'sim') const TournamentSimSection(),
          if (shown == 'types') ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('핵심 포켓몬 4마리 이상이 겹치는 팀끼리 묶었습니다 · 눌러서 그 유형의 팀과 세트를 봅니다', style: muted),
            ),
            for (final (i, a) in archetypes.take(typeLimit).indexed)
              _ArchetypeCard(a, key: ValueKey('${r['regulation']}|$pokemon|$i')),
            if (archetypes.length > typeLimit)
              Center(
                child: OutlinedButton(
                    onPressed: () => setState(() => typeLimit += 12),
                    child: Text(tr('유형 더 보기 · {} / {}')
                        .replaceFirst('{}', '$typeLimit')
                        .replaceFirst('{}', '${archetypes.length}'))),
              ),
          ],
          if (pokemon != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(children: [
                Text(tr('{} 이(가) 있는 팀만 보는 중')
                    .replaceFirst('{}', '${usage.where((u) => u['id'] == pokemon).firstOrNull?['ko'] ?? pokemon}')),
                const SizedBox(width: 8),
                TextButton(onPressed: () => setState(() => pokemon = null), child: const Text('모두 보기')),
              ]),
            ),
          if (shown == 'events')
            for (final ev in events) _EventCard(ev, key: ValueKey(ev['id'])),
          if (shown == 'events' && (r['eventCount'] as int) > events.length)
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
  const _UsageChip(this.u, {required this.selected, required this.onTap, this.showRanks = false});
  final Json u;
  final bool selected;
  final VoidCallback onTap;
  final bool showRanks; // 대회 순위 · 랭크 순위를 칩에 적는다

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wins = u['wins'] as int;
    final ladder = u['ladder'] as int?;
    final sleeper = u['sleeper'] == true;
    var tip = tr('상위 8팀 {}개 · 우승 {}회').replaceFirst('{}', '${u['count']}').replaceFirst('{}', '$wins');
    if (ladder != null) {
      tip += '\n${tr('대회 {}위 · 랭크배틀 {}위').replaceFirst('{}', '${u['tourRank']}').replaceFirst('{}', '$ladder')}';
    }
    return Tooltip(
      message: tip,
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
            if (showRanks && ladder != null) ...[
              const SizedBox(width: 6),
              Text(tr('랭크 {}위').replaceFirst('{}', '$ladder'),
                  style: TextStyle(fontSize: 11.5, color: cs.tertiary, fontWeight: FontWeight.w700)),
            ] else if (sleeper) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: tr('랭크보다 대회에서 강한 포켓몬'),
                child: Container(
                    width: 7, height: 7, decoration: BoxDecoration(color: cs.tertiary, shape: BoxShape.circle)),
              ),
            ],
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
    final date = tournamentDateLabel(ev['date']);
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

/// 팀 유형 하나: 핵심 포켓몬, 자주 바뀌는 자리, 성적 요약. 펼치면 그 유형의 대회 팀들.
class _ArchetypeCard extends StatefulWidget {
  const _ArchetypeCard(this.a, {super.key});
  final Json a;
  @override
  State<_ArchetypeCard> createState() => _ArchetypeCardState();
}

class _ArchetypeCardState extends State<_ArchetypeCard> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final a = widget.a;
    final muted = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    final core = (a['core'] as List).cast<Json>();
    final flex = (a['flex'] as List).cast<Json>();
    final tags = (a['tags'] as List).cast<String>();
    final teams = (a['teams'] as List).cast<Json>();
    final count = a['count'] as int;
    final wins = a['wins'] as int;
    final name = core.take(3).map((m) => '${m['ko'] ?? m['name']}').join(' · ');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: cs.surfaceContainerHighest.withOpacity(open ? .45 : .28),
        border: Border.all(color: wins > 0 ? _gold.withOpacity(.35) : Colors.transparent),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => open = !open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                    for (final t in tags)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration:
                            BoxDecoration(borderRadius: BorderRadius.circular(6), color: cs.primary.withOpacity(.14)),
                        child: Text(tr(t),
                            style: TextStyle(fontSize: 11.5, color: cs.primary, fontWeight: FontWeight.w600)),
                      ),
                  ]),
                ),
                Text(
                    [
                      tr('팀 {}개').replaceFirst('{}', '$count'),
                      if (wins > 0) tr('우승 {}').replaceFirst('{}', '$wins'),
                      tr('4강 {}').replaceFirst('{}', '${a['top4']}'),
                      tr('최고 {}위').replaceFirst('{}', '${a['best']}'),
                    ].join(' · '),
                    style: TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w600, color: wins > 0 ? _gold : cs.onSurfaceVariant)),
                const SizedBox(width: 6),
                LabIcon(open ? LabGlyph.up : LabGlyph.down, size: 18, color: cs.onSurfaceVariant),
              ]),
              const SizedBox(height: 6),
              Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Wrap(spacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  for (final m in core)
                    Tooltip(
                      message: count > 1 ? '${m['ko'] ?? m['name']} ${m['pct']}%' : '${m['ko'] ?? m['name']}',
                      child: Sprite(m['sprite'] as String, size: 46),
                    ),
                ]),
                if (flex.isNotEmpty)
                  Wrap(spacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text('${tr('바뀌는 자리')} ', style: muted),
                    for (final m in flex.take(6))
                      Tooltip(
                        message: '${m['ko'] ?? m['name']} ${m['pct']}%',
                        child: Opacity(opacity: .8, child: Sprite(m['sprite'] as String, size: 34)),
                      ),
                  ]),
              ]),
            ]),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Column(children: [
              for (final t in teams) _TeamRow(const {}, t),
              if (count > teams.length)
                Text(tr('높은 순위 {}팀만 보여 줍니다').replaceFirst('{}', '${teams.length}'), style: muted),
            ]),
          ),
      ]),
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
      await _saveSets(context, ref, '${t['player']} · ${tr('{}위').replaceFirst('{}', '${t['placing']}')}', sets);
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
    final medal = place == 1
        ? _gold
        : place == 2
            ? _silver
            : place <= 4
                ? _bronze
                : cs.onSurfaceVariant;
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
                      if (t['event'] != null) '${t['event']}',
                      if (t['country'] != null) '${t['country']}',
                      '${rec['wins'] ?? 0}-${rec['losses'] ?? 0}${(rec['ties'] ?? 0) != 0 ? '-${rec['ties']}' : ''}',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: medal.withOpacity(.18),
                      border: Border.all(color: medal.withOpacity(.7))),
                  child: Text('$place', style: TextStyle(fontWeight: FontWeight.w900, color: medal)),
                ),
                const SizedBox(width: 10),
                if (narrow)
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [who, sprites]))
                else ...[
                  SizedBox(width: 230, child: who),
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
              final cols = c.maxWidth >= 900
                  ? 3
                  : c.maxWidth >= 560
                      ? 2
                      : 1;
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

/// 눌러서 펼치면 6마리 세트(도구·특성·성격·포인트·기술)를 보여 주는 팀 줄.
class _ExpandableTeam extends StatefulWidget {
  const _ExpandableTeam({required this.members, required this.header, this.color, this.margin = 6, this.radius = 12});
  final List<Json> members;
  final Widget Function(bool open) header;
  final Color? color;
  final double margin, radius;
  @override
  State<_ExpandableTeam> createState() => _ExpandableTeamState();
}

class _ExpandableTeamState extends State<_ExpandableTeam> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = BorderRadius.circular(widget.radius);
    return Container(
      margin: EdgeInsets.only(bottom: widget.margin),
      decoration: BoxDecoration(
          borderRadius: r, color: widget.color ?? cs.surfaceContainerHighest.withOpacity(open ? .5 : .28)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(borderRadius: r, onTap: () => setState(() => open = !open), child: widget.header(open)),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            child: LayoutBuilder(builder: (context, c) {
              final cols = c.maxWidth >= 900
                  ? 3
                  : c.maxWidth >= 560
                      ? 2
                      : 1;
              final w = (c.maxWidth - (cols - 1) * 8) / cols;
              return Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in widget.members) SizedBox(width: w, child: _SetBox(m)),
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

  static const _stats = {'hp': 'H', 'atk': 'A', 'def': 'B', 'spa': 'C', 'spd': 'D', 'spe': 'S'};

  static String? _points(Object? raw) {
    if (raw is! Map) return null;
    final parts = [
      for (final e in _stats.entries)
        if (raw[e.key] is num && raw[e.key] != 0) '${e.value}${raw[e.key]}'
    ];
    return parts.isEmpty ? null : '${tr('능력 포인트')} ${parts.join(' ')}';
  }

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
              Wrap(
                  spacing: 3,
                  children: [for (final t in (m['types'] as List).cast<String>()) TypeChip(t, dense: true)]),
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
        if (_points(m['points']) case final String pts) Text(pts, style: muted),
        const SizedBox(height: 6),
        Wrap(spacing: 4, runSpacing: 4, children: [
          for (final mv in moves) MoveChip(mv['name'] as String, ko: mv['ko'] as String?, type: mv['type'] as String?),
        ]),
      ]),
    );
  }
}

/// 대회 팀끼리의 시뮬레이션 순위: 메타 상대 + 대회 강호와 맞붙인 승률의 95% 하한 순.
class TournamentSimSection extends ConsumerStatefulWidget {
  const TournamentSimSection({super.key});
  @override
  ConsumerState<TournamentSimSection> createState() => _TournamentSimSectionState();
}

class _TournamentSimSectionState extends ConsumerState<TournamentSimSection> {
  Timer? poll;

  @override
  void dispose() {
    poll?.cancel();
    super.dispose();
  }

  void _watchProgress(bool running) {
    if (running && poll == null) {
      poll = Timer.periodic(const Duration(seconds: 5), (_) => ref.invalidate(tournamentSimProvider));
    } else if (!running && poll != null) {
      poll!.cancel();
      poll = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant);
    final value = ref.watch(tournamentSimProvider);
    final r = value.valueOrNull;
    if (r == null) return const SizedBox();
    final status = r['status'] as String;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _watchProgress(status == 'running');
    });
    if (status == 'unavailable' || (r['total'] as int) == 0) return const SizedBox();
    final teams = (r['teams'] as List).cast<Json>();
    final runs = r['runs'] as Json;
    final regs = (r['regulations'] as List).cast<String>();
    final current = r['current'] as String?;
    return Section('시뮬레이션 최강 대회 팀',
        subtitle: tr('대회 팀마다 메타 상대 {}판 + 대회 강호 {}팀과 {}판씩 · 승률 95% 하한 순')
            .replaceFirst('{}', '${runs['meta']}')
            .replaceFirst('{}', '${runs['field']}')
            .replaceFirst('{}', '${runs['fieldGames']}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (current != null && !regs.contains(current))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                  tr('{} 대회 팀이 아직 적어 {} 대회 팀 중 지금도 쓸 수 있는 팀으로 계산했습니다')
                      .replaceFirst('{}', current)
                      .replaceFirst('{}', regs.join(', ')),
                  style: muted),
            ),
          if (status == 'running' && r['stage'] == 'playoff') ...[
            Text(tr('결승 연장전 {}라운드 진행 중 · 선두권끼리 더 붙이는 중').replaceFirst('{}', '${r['playoffRound']}'), style: muted),
            const SizedBox(height: 6),
            const LinearProgressIndicator(),
            const SizedBox(height: 10),
          ] else if (status == 'running' && r['stage'] == 'finals') ...[
            Text(
                tr('결승 리그 진행 중 · {} / {}')
                    .replaceFirst('{}', '${(r['finalsProgress'] as Json)['done']}')
                    .replaceFirst('{}', '${(r['finalsProgress'] as Json)['total']}'),
                style: muted),
            const SizedBox(height: 6),
            LinearProgressIndicator(
                value: ((r['finalsProgress'] as Json)['total'] as int) > 0
                    ? ((r['finalsProgress'] as Json)['done'] as int) / ((r['finalsProgress'] as Json)['total'] as int)
                    : null),
            const SizedBox(height: 10),
          ] else if (status == 'running') ...[
            Text(tr('시뮬레이션 중 · {} / {}팀').replaceFirst('{}', '${r['done']}').replaceFirst('{}', '${r['total']}'),
                style: muted),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: (r['total'] as int) > 0 ? (r['done'] as int) / (r['total'] as int) : null),
            const SizedBox(height: 10),
          ],
          if (r['error'] != null) Text('${r['error']}', style: TextStyle(fontSize: 12, color: cs.error)),
          if (r['finals'] case final Json finals when (finals['standings'] as List).isNotEmpty) ...[
            _Finals(finals, runs),
            const SizedBox(height: 14),
            Text('1차 순위', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
            const SizedBox(height: 6),
          ],
          for (final (i, t) in teams.indexed) _SimRow(i + 1, t),
          if (teams.isEmpty && status != 'running') Text('아직 시뮬레이션 결과가 없습니다', style: muted),
          const SizedBox(height: 4),
          Text('메타: 전략별로 만든 메타 파티와의 승률 · 강호: 우승·준우승 대회 팀과의 승률 · 공개되지 않은 능력 포인트와 시뮬레이터가 아직 못 쓰는 기술은 대표 세트로 바꿔 계산합니다',
              style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
        ]));
  }
}

class _SimRow extends ConsumerWidget {
  const _SimRow(this.rank, this.t);
  final int rank;
  final Json t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final sim = t['sim'] as Json;
    final members = (t['members'] as List).cast<Json>();
    final ci = (sim['ci'] as List).cast<num>();
    String pct(num? v) => v == null ? '-' : '${(v * 100).round()}%';
    final medal = rank == 1
        ? _gold
        : rank == 2
            ? _silver
            : rank == 3
                ? _bronze
                : cs.onSurfaceVariant;
    final date = tournamentDateLabel(t['date']);
    final who = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${t['player']}',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
      Text('${t['event']} · ${tr('{}위').replaceFirst('{}', '${t['placing']}')} · $date',
          style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis),
    ]);
    final sprites = Row(mainAxisSize: MainAxisSize.min, children: [
      for (final m in members)
        Tooltip(message: '${m['ko'] ?? m['name']}', child: Sprite(m['sprite'] as String, size: 40)),
    ]);
    final score = Tooltip(
      message: [
        tr('95% 신뢰 구간 {}~{}%').replaceFirst('{}', '${ci[0]}').replaceFirst('{}', '${ci[1]}'),
        tr('메타 상대 {} ({}판)').replaceFirst('{}', pct(sim['meta'] as num?)).replaceFirst('{}', '${sim['metaRuns']}'),
        tr('대회 강호 {} ({}판)').replaceFirst('{}', pct(sim['field'] as num?)).replaceFirst('{}', '${sim['fieldRuns']}'),
        if ((t['adjusted'] as int) > 0) tr('시뮬레이터용으로 바꾼 요소 {}개').replaceFirst('{}', '${t['adjusted']}'),
      ].join('\n'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text(pct(sim['rate'] as num?),
            style: TextStyle(
                fontSize: 17, fontWeight: FontWeight.w800, color: medal == cs.onSurfaceVariant ? cs.onSurface : medal)),
        Text(
            tr('메타 {} · 강호 {}')
                .replaceFirst('{}', pct(sim['meta'] as num?))
                .replaceFirst('{}', pct(sim['field'] as num?)),
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
      ]),
    );
    return _ExpandableTeam(
      members: members,
      header: (open) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        child: LayoutBuilder(builder: (context, c) {
          final narrow = c.maxWidth < 700;
          return Row(children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: medal.withOpacity(.18),
                  border: Border.all(color: medal.withOpacity(.7))),
              child: Text('$rank', style: TextStyle(fontWeight: FontWeight.w900, color: medal)),
            ),
            const SizedBox(width: 10),
            if (narrow)
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [who, sprites]))
            else ...[
              SizedBox(width: 230, child: who),
              Expanded(child: Align(alignment: Alignment.centerLeft, child: sprites)),
            ],
            const SizedBox(width: 8),
            score,
            IconButton(
              tooltip: tr('새 팀으로 저장'),
              onPressed: () => _saveSets(context, ref, '${t['player']} · ${tr('시뮬 {}위').replaceFirst('{}', '$rank')}',
                  [for (final s in (t['sets'] as List)) Map<String, dynamic>.from(s as Map)]),
              icon: LabIcon(LabGlyph.save, size: 19, color: cs.primary),
            ),
            LabIcon(open ? LabGlyph.up : LabGlyph.down, size: 18, color: cs.onSurfaceVariant),
          ]);
        }),
      ),
    );
  }
}

/// 결승 리그: 상위 팀끼리 모두 맞붙인 순위표와 상대 전적표.
class _Finals extends ConsumerWidget {
  const _Finals(this.f, this.runs);
  final Json f, runs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    final rows = (f['standings'] as List).cast<Json>();
    final complete = f['complete'] == true;
    final verdict = f['verdict'] as String?;
    final leader = rows.first;
    final playoff = (f['playoff'] ?? const {}) as Map;
    final rounds = (playoff['rounds'] ?? 0) as int;
    final tied = verdict == 'tied';
    final decided = verdict == 'clear' || verdict == 'tiebreak';
    final tiebreak = f['tiebreak'] as Json?;
    final loser = tiebreak == null ? null : rows.where((t) => t['key'] == tiebreak['loser']).firstOrNull;
    final keys = [for (final t in rows) t['key'] as String];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _gold.withOpacity(.45)),
        color: _gold.withOpacity(.05),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const LabIcon(LabGlyph.starFill, size: 18, color: _gold),
          const SizedBox(width: 8),
          Text(tr('결승 리그 · 상위 {}팀').replaceFirst('{}', '${rows.length}'),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                tr('서로 {}판씩 + 메타 상대 {}판')
                    .replaceFirst('{}', '${runs['finalGames']}')
                    .replaceFirst('{}', '${runs['finalMeta']}'),
                style: muted,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
        ]),
        const SizedBox(height: 10),
        if (complete && verdict != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: (decided ? _gold : cs.primary).withOpacity(.12),
            ),
            child: Row(children: [
              LabIcon(decided ? LabGlyph.starFill : LabGlyph.versus, size: 20, color: decided ? _gold : cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                      verdict == 'clear'
                          ? tr('1위 확정: {}').replaceFirst('{}', '${leader['player']}')
                          : verdict == 'tiebreak'
                              ? tr('1위: {} (맞대결 우위)').replaceFirst('{}', '${leader['player']}')
                              : tied
                                  ? tr('사실상 공동 1위: {} 근소하게 앞섬').replaceFirst('{}', '${leader['player']}')
                                  : tr('선두권 접전: {} 근소하게 앞섬').replaceFirst('{}', '${leader['player']}'),
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  Text(
                      [
                        verdict == 'clear'
                            ? tr('1위의 승률 95% 하한이 2위의 승률보다 높습니다')
                            : verdict == 'tiebreak' && tiebreak != null
                                ? tr('종합 승률은 오차 범위 안이지만 {}와(과)의 맞대결에서 {}승 {}패로 확실히 앞섭니다')
                                    .replaceFirst('{}', '${loser?['player'] ?? ''}')
                                    .replaceFirst('{}', '${tiebreak['win']}')
                                    .replaceFirst('{}', '${tiebreak['loss']}')
                                : tied
                                    ? tr('연장전을 끝까지 돌려도 1위와 2위의 차이가 오차 범위 안입니다')
                                    : tr('1위와 2위의 차이가 아직 오차 범위 안입니다'),
                        if (rounds > 0)
                          tr('연장전 {}라운드 · 선두권 {}팀')
                              .replaceFirst('{}', '$rounds')
                              .replaceFirst('{}', '${(playoff['contenders'] as List? ?? const []).length}'),
                      ].join(' · '),
                      style: muted),
                ]),
              ),
            ]),
          )
        else
          Text('결승 리그 결과를 모으는 중입니다', style: muted),
        const SizedBox(height: 10),
        for (final (i, t) in rows.indexed) _FinalRow(i + 1, t),
        const SizedBox(height: 10),
        Text('상대 전적 (가로 팀이 세로 팀을 상대로 낸 승률)', style: muted),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const FixedColumnWidth(46),
            columnWidths: const {0: FixedColumnWidth(150)},
            children: [
              TableRow(children: [
                const SizedBox(),
                for (final (j, _) in rows.indexed)
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: Text('${j + 1}', textAlign: TextAlign.center, style: muted),
                  ),
              ]),
              for (final (i, t) in rows.indexed)
                TableRow(children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text('${i + 1}. ${t['player']}',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                  ),
                  for (final other in keys) _cell(context, t, other),
                ]),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _cell(BuildContext context, Json t, String other) {
    final cs = Theme.of(context).colorScheme;
    if (other == t['key']) {
      return Container(margin: const EdgeInsets.all(2), height: 24, color: cs.surfaceContainerHighest.withOpacity(.4));
    }
    final rate = ((t['finals'] as Json)['vs'] as Json)[other] as num?;
    final color = rate == null
        ? cs.surfaceContainerHighest
        : rate >= .55
            ? const Color(0xFF34C77B)
            : rate <= .45
                ? const Color(0xFFF0616D)
                : const Color(0xFFE0A93B);
    return Container(
      margin: const EdgeInsets.all(2),
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color.withOpacity(.18), borderRadius: BorderRadius.circular(5)),
      child: Text(rate == null ? '·' : '${(rate * 100).round()}',
          style: TextStyle(
              fontSize: 11.5, fontWeight: FontWeight.w700, color: rate == null ? cs.onSurfaceVariant : color)),
    );
  }
}

class _FinalRow extends ConsumerWidget {
  const _FinalRow(this.rank, this.t);
  final int rank;
  final Json t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final f = t['finals'] as Json;
    final series = f['series'] as Json;
    final ci = (f['ci'] as List).cast<num>();
    String pct(num? v) => v == null ? '-' : '${(v * 100).round()}%';
    final medal = rank == 1
        ? _gold
        : rank == 2
            ? _silver
            : rank == 3
                ? _bronze
                : cs.onSurfaceVariant;
    return _ExpandableTeam(
      members: (t['members'] as List).cast<Json>(),
      margin: 5,
      radius: 10,
      color: cs.surface.withOpacity(.5),
      header: (open) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 5, 4, 5),
        child: LayoutBuilder(builder: (context, c) {
          final narrow = c.maxWidth < 700;
          final who = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${t['player']}',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            Text('${t['event']} · ${tr('{}위').replaceFirst('{}', '${t['placing']}')}',
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ]);
          final sprites = Row(mainAxisSize: MainAxisSize.min, children: [
            for (final m in (t['members'] as List).cast<Json>())
              Tooltip(message: '${m['ko'] ?? m['name']}', child: Sprite(m['sprite'] as String, size: 38)),
          ]);
          return Row(children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: medal.withOpacity(.18),
                  border: Border.all(color: medal.withOpacity(.7))),
              child: Text('$rank', style: TextStyle(fontWeight: FontWeight.w900, color: medal)),
            ),
            const SizedBox(width: 10),
            if (narrow)
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [who, sprites]))
            else ...[
              SizedBox(width: 210, child: who),
              Expanded(child: Align(alignment: Alignment.centerLeft, child: sprites)),
            ],
            Tooltip(
              message: [
                tr('95% 신뢰 구간 {}~{}%').replaceFirst('{}', '${ci[0]}').replaceFirst('{}', '${ci[1]}'),
                tr('결승 상대 {} ({}판)').replaceFirst('{}', pct(f['h2h'] as num?)).replaceFirst('{}', '${f['h2hRuns']}'),
                tr('메타 상대 {} ({}판)').replaceFirst('{}', pct(f['meta'] as num?)).replaceFirst('{}', '${f['metaRuns']}'),
              ].join('\n'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(pct(f['rate'] as num?),
                    style:
                        TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: rank <= 3 ? medal : cs.onSurface)),
                Text(
                    tr('상대 {}승 {}무 {}패 · {}판')
                        .replaceFirst('{}', '${series['won']}')
                        .replaceFirst('{}', '${series['drawn']}')
                        .replaceFirst('{}', '${series['lost']}')
                        .replaceFirst('{}', '${f['runs']}'),
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
              ]),
            ),
            IconButton(
              tooltip: tr('새 팀으로 저장'),
              onPressed: () => _saveSets(context, ref, '${t['player']} · ${tr('결승 {}위').replaceFirst('{}', '$rank')}',
                  [for (final s in (t['sets'] as List)) Map<String, dynamic>.from(s as Map)]),
              icon: LabIcon(LabGlyph.save, size: 19, color: cs.primary),
            ),
            LabIcon(open ? LabGlyph.up : LabGlyph.down, size: 18, color: cs.onSurfaceVariant),
          ]);
        }),
      ),
    );
  }
}
