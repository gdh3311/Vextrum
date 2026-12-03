import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api.dart';
import '../i18n.dart';
import '../lab_icons.dart';
import '../main.dart';
import '../team_state.dart';
import '../widgets.dart';
import 'calc_common.dart';
import 'team_page.dart' show SetEditor;

/// 데미지 계산: 공격 측의 기술 4개가 방어 측에게 주는 최소~최대 데미지와 몇 번에 쓰러뜨리는지.
/// 계산은 배틀 엔진(/api/damage)과 같은 식을 쓴다.
class DamagePage extends ConsumerStatefulWidget {
  const DamagePage({super.key});
  @override
  ConsumerState<DamagePage> createState() => _DamagePageState();
}

/// 화면을 옮겨 다녀도 입력을 잃지 않게 앱이 켜져 있는 동안 기억한다.
class _Memory {
  TeamSlot? attacker, defender;
  String weather = 'auto';
  bool? spread;
  bool crit = false, helpingHand = false, screen = false, psychicTerrain = false;
  int atkStage = 0, defStage = 0, hpPct = 100;
}

final _memory = _Memory();

class _DamagePageState extends ConsumerState<DamagePage> {
  TeamSlot? attacker, defender;
  String weather = 'auto';
  bool? spread; // null = 기술 기준 자동
  bool crit = false, helpingHand = false, screen = false, psychicTerrain = false;
  int atkStage = 0, defStage = 0, hpPct = 100;
  Future<Json>? result;

  @override
  void initState() {
    super.initState();
    final m = _memory;
    attacker = m.attacker;
    defender = m.defender;
    weather = m.weather;
    spread = m.spread;
    crit = m.crit;
    helpingHand = m.helpingHand;
    screen = m.screen;
    psychicTerrain = m.psychicTerrain;
    atkStage = m.atkStage;
    defStage = m.defStage;
    hpPct = m.hpPct;
    // 처음 열면 내 팀 첫 포켓몬 → 메타 1위로 바로 계산해 보여 준다.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final team = ref.read(teamProvider);
      attacker ??= team.isEmpty ? null : team.first;
      if (attacker == null || defender == null) {
        final fmt = ref.read(formatProvider);
        final all = await ref.read(pokemonListProvider.future);
        final ranked = [for (final p in all) if (p['ranks'][fmt] != null) p]
          ..sort((a, b) => (a['ranks'][fmt] as int).compareTo(b['ranks'][fmt] as int));
        // 팀이 비어 있으면 메타 1위 → 2위로 시작
        if (attacker == null && ranked.isNotEmpty && mounted) attacker = await slotFor(ref, ranked.first['id'] as String);
        final skip = attacker?.detail['id'];
        final top = ranked.where((p) => p['id'] != skip).firstOrNull;
        if (defender == null && top != null && mounted) defender = await slotFor(ref, top['id'] as String);
      }
      if (mounted) recalc();
    });
  }

  void remember() {
    _memory
      ..attacker = attacker
      ..defender = defender
      ..weather = weather
      ..spread = spread
      ..crit = crit
      ..helpingHand = helpingHand
      ..screen = screen
      ..psychicTerrain = psychicTerrain
      ..atkStage = atkStage
      ..defStage = defStage
      ..hpPct = hpPct;
  }

  void recalc() {
    remember();
    final a = attacker, d = defender;
    if (a == null || d == null) {
      setState(() => result = null);
      return;
    }
    setState(() => result = dio.post('/api/damage', data: {
          'format': ref.read(formatProvider),
          'attacker': a.set,
          'defender': d.set,
          'weather': weather,
          'spread': spread,
          'crit': crit,
          'helpingHand': helpingHand,
          'screen': screen,
          'psychicTerrain': psychicTerrain,
          'atkStage': atkStage,
          'defStage': defStage,
          'hpPct': hpPct,
          'preview': ref.read(previewRulesProvider),
        }).then((r) => r.data as Json));
  }

  /// 이 기술을 버티는 / 확정으로 쓰러뜨리는 데 필요한 능력 포인트를 역산해 보여 주고, 고르면 세트에 바로 넣는다.
  void openSolver(String move) {
    final a = attacker, d = defender;
    if (a == null || d == null) return;
    Future<Json> run(int hits) => dio.post('/api/damage/solve', data: {
          'format': ref.read(formatProvider),
          'attacker': a.set,
          'defender': d.set,
          'move': move,
          'hits': hits,
          'weather': weather,
          'spread': spread,
          'crit': crit,
          'helpingHand': helpingHand,
          'screen': screen,
          'psychicTerrain': psychicTerrain,
          'atkStage': atkStage,
          'defStage': defStage,
          'hpPct': hpPct,
          'preview': ref.read(previewRulesProvider),
        }).then((r) => r.data as Json);
    Json withPoints(TeamSlot s, Map<String, int> pts) {
      final cur = Map<String, dynamic>.from((s.set['points'] ?? const {}) as Map);
      return {...s.set, 'points': {...cur, ...pts}};
    }

    showDialog(
      context: context,
      builder: (_) => _SolveDialog(
        run: run,
        attacker: a,
        defender: d,
        onApplyDefender: (pts) {
          defender = d.withSet(withPoints(d, pts));
          recalc();
        },
        onApplyAttacker: (pts) {
          attacker = a.withSet(withPoints(a, pts));
          recalc();
        },
      ),
    );
  }

  Future<void> edit(bool isAttacker) async {
    final s = isAttacker ? attacker : defender;
    if (s == null) return;
    await showDialog(
        context: context,
        builder: (_) => SetEditor(
            slot: s,
            onChanged: (v) {
              final next = s.withSet(v);
              if (isAttacker) {
                attacker = next;
              } else {
                defender = next;
              }
            }));
    recalc();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(battleDataVersionProvider, (_, __) => recalc());
    ref.listen(previewRulesProvider, (_, __) => recalc());
    final fmt = ref.watch(formatProvider);
    final cs = Theme.of(context).colorScheme;
    final items = ref.watch(itemsProvider).valueOrNull ?? const <Json>[];
    final itemKo = {for (final i in items) i['name']: i['ko']};
    final natures = (ref.watch(infoProvider).valueOrNull?['natures'] ?? const {}) as Map;
    String abilityKo(TeamSlot s, String? name) {
      if (name == null) return '-';
      for (final a in (s.detail['abilities'] as List).cast<Json>()) {
        if (a['name'] == name) return (a['ko'] ?? name) as String;
      }
      return name;
    }

    Widget monCard(TeamSlot? s, bool isAttacker) {
      final set = s?.set ?? const {};
      final pts = (set['points'] ?? const {}) as Map;
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: cs.surfaceContainerHighest.withOpacity(.4), borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CalcMonHeader(
            slot: s,
            label: isAttacker ? tr('공격 측') : tr('방어 측'),
            onPick: () async {
              final picked = await pickCalcMon(context, ref);
              if (picked == null) return;
              if (isAttacker) {
                attacker = picked;
              } else {
                defender = picked;
              }
              recalc();
            },
            trailing: s == null ? null : TextButton(onPressed: () => edit(isAttacker), child: const Text('세트 편집')),
          ),
          QuickPicks(
              meta: !isAttacker || ref.watch(teamProvider).isEmpty,
              onPick: (picked) {
                if (isAttacker) {
                  attacker = picked;
                } else {
                  defender = picked;
                }
                recalc();
              }),
          if (s != null) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 10, runSpacing: 4, children: [
              Text('${tr('도구')}: ${set['item'] == null ? '-' : (itemKo[set['item']] ?? set['item'])}',
                  style: const TextStyle(fontSize: 12.5)),
              Text('${tr('특성')}: ${abilityKo(s, set['ability'] as String?)}', style: const TextStyle(fontSize: 12.5)),
              Text('${tr('성격')}: ${set['nature'] == null ? '-' : natureLabel(set['nature'] as String, (natures[set['nature']] as Map?)?['ko'] as String?)}',
                  style: const TextStyle(fontSize: 12.5)),
            ]),
            Text('${tr('능력 포인트')} ${statKeys.map((k) => '${pts[k] ?? 0}').join('/')}',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            StageDropdown(
                label: isAttacker ? tr('공격 랭크') : tr('방어 랭크'),
                value: isAttacker ? atkStage : defStage,
                onChanged: (v) {
                  if (isAttacker) {
                    atkStage = v;
                  } else {
                    defStage = v;
                  }
                  recalc();
                }),
            if (!isAttacker)
              Row(children: [
                SizedBox(width: 92, child: Text(tr('남은 HP {}%').replaceFirst('{}', '$hpPct'), style: const TextStyle(fontSize: 13))),
                Expanded(
                  child: Slider(
                      value: hpPct.toDouble(),
                      min: 1,
                      max: 100,
                      divisions: 99,
                      onChanged: (v) => setState(() => hpPct = v.round()),
                      onChangeEnd: (_) => recalc()),
                ),
              ]),
          ],
        ]),
      );
    }

    void toggle(void Function() f) {
      f();
      recalc();
    }

    return PageBody(children: [
      PageHeader('배틀 계산기',
          glyph: LabGlyph.shield,
          subtitle:
              '${fmt == 'Doubles' ? '더블배틀' : '싱글배틀'} · 공격 측 기술 4개가 주는 데미지 범위(난수 85~100%)와 몇 번에 쓰러뜨리는지 계산합니다. 앱의 배틀 엔진과 같은 식이라 실제 게임과 조금 다를 수 있습니다'),
      const CalcSwitcher('/damage'),
      LayoutBuilder(builder: (context, c) {
        final a = monCard(attacker, true), d = monCard(defender, false);
        final swap = IconButton(
            tooltip: tr('공격·방어 바꾸기'),
            onPressed: () {
              final t = attacker;
              attacker = defender;
              defender = t;
              final st = atkStage;
              atkStage = defStage;
              defStage = st;
              recalc();
            },
            icon: const LabIcon(LabGlyph.swap));
        return c.maxWidth >= 720
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: a),
                Padding(padding: const EdgeInsets.only(top: 18), child: swap),
                Expanded(child: d),
              ])
            : Column(children: [a, swap, d]);
      }),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            DropdownButton<String>(
              value: weather,
              isDense: true,
              items: const [
                DropdownMenuItem(value: 'auto', child: Text('날씨: 특성대로')),
                DropdownMenuItem(value: 'none', child: Text('날씨 없음')),
                DropdownMenuItem(value: 'sun', child: Text('쾌청')),
                DropdownMenuItem(value: 'rain', child: Text('비')),
                DropdownMenuItem(value: 'sand', child: Text('모래바람')),
                DropdownMenuItem(value: 'snow', child: Text('설경')),
              ],
              onChanged: (v) => toggle(() => weather = v ?? 'auto'),
            ),
            if (fmt == 'Doubles')
              DropdownButton<bool?>(
                value: spread,
                isDense: true,
                items: const [
                  DropdownMenuItem(value: null, child: Text('범위 기술: 기술대로')),
                  DropdownMenuItem(value: false, child: Text('한 마리만 맞음')),
                  DropdownMenuItem(value: true, child: Text('두 마리 맞음 (×0.75)')),
                ],
                onChanged: (v) => toggle(() => spread = v),
              ),
            const PreviewRulesChip(),
            FilterChip(label: const Text('급소'), selected: crit, onSelected: (v) => toggle(() => crit = v)),
            FilterChip(
                label: const Text('도우미'), selected: helpingHand, onSelected: (v) => toggle(() => helpingHand = v)),
            FilterChip(
                label: const Text('리플렉터·빛의장막'), selected: screen, onSelected: (v) => toggle(() => screen = v)),
            FilterChip(
                label: const Text('사이코필드'),
                selected: psychicTerrain,
                onSelected: (v) => toggle(() => psychicTerrain = v)),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      if (result == null)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text('공격 측과 방어 측 포켓몬을 고르면 계산합니다', style: TextStyle(color: cs.onSurfaceVariant)),
        )
      else
        FutureBuilder<Json>(
          future: result,
          builder: (context, snap) {
            if (snap.hasError) return Text(tr('계산하지 못했습니다'), style: TextStyle(color: cs.error));
            if (!snap.hasData) return const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator());
            return _DamageResults(snap.data!, onSolve: openSolver);
          },
        ),
    ]);
  }
}

class _DamageResults extends StatelessWidget {
  const _DamageResults(this.r, {this.onSolve});
  final Json r;
  final void Function(String move)? onSolve;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final moves = (r['moves'] as List).cast<Json>();
    final hp = r['defenderHp'] as num, current = r['currentHp'] as num;
    final defender = r['defender'] as Json;
    return Section(
      '결과',
      subtitle: tr('{} · HP {} / {}')
          .replaceFirst('{}', '${defender['ko'] ?? defender['name']}')
          .replaceFirst('{}', '$current')
          .replaceFirst('{}', '$hp'),
      child: Column(children: [
        for (final m in moves)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              if (m['type'] != null) TypeChip(m['type'] as String, dense: true) else const SizedBox(width: 52),
              const SizedBox(width: 8),
              SizedBox(
                width: 150,
                child: NameBlock(m['ko'] as String?, m['move'] as String, size: 13),
              ),
              Expanded(
                child: m['status'] == true
                    ? Text(((m['accuracy'] as num?) ?? 100) < 100 ? '변화 기술 · 명중 ${m['accuracy']}%' : '변화 기술',
                        style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant))
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        _RangeBar(
                            min: (m['minHp'] as num) / hp, max: (m['maxHp'] as num) / hp, current: current / hp),
                        const SizedBox(height: 3),
                        Wrap(spacing: 10, children: [
                          Text('${m['minPct']}% ~ ${m['maxPct']}%',
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                          Text('(${m['minHp']}~${m['maxHp']} HP)',
                              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                          Text(hitsLabel(m['hits'] as int?, (m['chance'] ?? 0) as num, m['sureHits'] as int?),
                              style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: m['hits'] == 1 ? const Color(0xFFF0616D) : cs.primary)),
                          if ((m['eff'] as num) != 1)
                            Text(tr('상성 ×{}').replaceFirst('{}', '${m['eff']}'),
                                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                          if (m['accuracy'] case final num acc when acc < 100)
                            Text('명중 $acc%', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                          if (m['flinch'] case final num chance when chance > 0)
                            Text('풀죽음 $chance%', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                        ]),
                      ]),
              ),
              if (m['status'] != true && onSolve != null) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message: tr('이 기술을 버티려면, 확정으로 쓰러뜨리려면 몇 포인트가 필요한지'),
                  child: TextButton(
                    onPressed: () => onSolve!(m['move'] as String),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    child: const Text('포인트 역산'),
                  ),
                ),
              ],
            ]),
          ),
      ]),
    );
  }
}

class _SolveDialog extends StatefulWidget {
  const _SolveDialog(
      {required this.run,
      required this.attacker,
      required this.defender,
      required this.onApplyDefender,
      required this.onApplyAttacker});
  final Future<Json> Function(int hits) run;
  final TeamSlot attacker, defender;
  final void Function(Map<String, int>) onApplyDefender, onApplyAttacker;
  @override
  State<_SolveDialog> createState() => _SolveDialogState();
}

class _SolveDialogState extends State<_SolveDialog> {
  int hits = 1;
  late Future<Json> future = widget.run(1);

  String _name(TeamSlot s) => '${s.detail['ko'] ?? s.detail['name']}';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const good = Color(0xFF34C77B), warn = Color(0xFFE0A93B), bad = Color(0xFFF0616D);
    return AlertDialog(
      title: const Text('포인트 역산'),
      content: SizedBox(
        width: 520,
        child: FutureBuilder<Json>(
          future: future,
          builder: (context, snap) {
            if (snap.hasError) return Text(tr('계산하지 못했습니다'), style: TextStyle(color: cs.error));
            if (!snap.hasData) return const Padding(padding: EdgeInsets.all(24), child: LinearProgressIndicator());
            final r = snap.data!;
            final dk = r['defKey'] as String, ak = r['atkKey'] as String;
            final cur = r['current'] as Json;
            final curDef = cur['defender'] as Map;
            final survive = (r['survive'] as List).cast<Json>();
            final ko = r['ko'] as Json?;
            final move = '${r['ko_move'] ?? r['move']}';
            String pts(Map p) => '${tr('HP')} ${p['hp']} · ${tr(statKo[dk]!)} ${p[dk]}';
            final kindLabel = {'hp': 'HP만 올리기', 'def': '${tr(statKo[dk]!)}${tr('만 올리기')}', 'least': '합이 가장 적게'};
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('{}의 {} → {}')
                      .replaceFirst('{}', _name(widget.attacker))
                      .replaceFirst('{}', move)
                      .replaceFirst('{}', _name(widget.defender)),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(tr('지금 {}% ~ {}% · 다른 능력의 포인트는 그대로 두고 총합 {} 기준')
                      .replaceFirst('{}', '${cur['minPct']}')
                      .replaceFirst('{}', '${cur['maxPct']}')
                      .replaceFirst('{}', '${r['budget']}'),
                  style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
              const SizedBox(height: 12),
              Row(children: [
                Text(tr('{} 쪽에서 버티기').replaceFirst('{}', _name(widget.defender)),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                const Spacer(),
                SegmentedButton<int>(
                  segments: [
                    for (final n in [1, 2]) ButtonSegment(value: n, label: Text(tr('{}번 맞아도').replaceFirst('{}', '$n'))),
                  ],
                  selected: {hits},
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  onSelectionChanged: (v) => setState(() {
                    hits = v.first;
                    future = widget.run(hits);
                  }),
                ),
              ]),
              const SizedBox(height: 6),
              if (r['survivesNow'] == true)
                Text(tr('지금 포인트({})로도 확정으로 버팁니다').replaceFirst('{}', pts(curDef)),
                    style: const TextStyle(color: good, fontWeight: FontWeight.w700))
              else if (r['impossible'] == true)
                Text(tr('HP·{}를 모두 32로 올려도 버티지 못합니다 (최대 {}%)')
                        .replaceFirst('{}', tr(statKo[dk]!))
                        .replaceFirst('{}', '${r['maxedMaxPct']}'),
                    style: const TextStyle(color: bad, fontWeight: FontWeight.w700))
              else
                for (final o in survive)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(children: [
                      SizedBox(
                          width: 110,
                          child: Text(kindLabel[o['kind']] ?? '', style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant))),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(pts(o['points'] as Map), style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text(
                              o['overBudget'] == true
                                  ? tr('총합 {} · 다른 능력에서 {} 빼야 함').replaceFirst('{}', '${o['total']}').replaceFirst('{}', '${o['cut']}')
                                  : tr('총합 {} · 최대 {}%').replaceFirst('{}', '${o['total']}').replaceFirst('{}', '${o['maxPct']}'),
                              style: TextStyle(fontSize: 12, color: o['overBudget'] == true ? warn : cs.onSurfaceVariant)),
                        ]),
                      ),
                      TextButton(
                        onPressed: () {
                          widget.onApplyDefender(((o['points'] as Map)).map((k, v) => MapEntry(k as String, v as int)));
                          Navigator.pop(context);
                        },
                        child: const Text('적용'),
                      ),
                    ]),
                  ),
              const Divider(height: 24),
              Text(tr('{} 쪽에서 쓰러뜨리기').replaceFirst('{}', _name(widget.attacker)),
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              if (ko == null)
                Text(tr('{}를 32로 올려도 3타 안에 확정으로 쓰러뜨리지 못합니다').replaceFirst('{}', tr(statKo[ak]!)),
                    style: TextStyle(color: cs.onSurfaceVariant))
              else
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                          tr('확정 {}타: {} {} 포인트')
                              .replaceFirst('{}', '${ko['hits']}')
                              .replaceFirst('{}', tr(statKo[ak]!))
                              .replaceFirst('{}', '${ko['points']}'),
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                      Text(
                          ko['already'] == true
                              ? ((ko['spare'] as int) > 0
                                  ? tr('지금 {} · {} 포인트를 다른 능력으로 돌려도 됩니다')
                                      .replaceFirst('{}', '${cur['attacker']}')
                                      .replaceFirst('{}', '${ko['spare']}')
                                  : tr('지금 포인트 그대로 딱 맞습니다'))
                              : tr('지금 {} → {} 더 필요').replaceFirst('{}', '${cur['attacker']}').replaceFirst('{}', '${(ko['points'] as int) - (cur['attacker'] as int)}'),
                          style: TextStyle(fontSize: 12, color: ko['overBudget'] == true ? warn : cs.onSurfaceVariant)),
                    ]),
                  ),
                  if (ko['points'] != cur['attacker'])
                    TextButton(
                      onPressed: () {
                        widget.onApplyAttacker({ak: ko['points'] as int});
                        Navigator.pop(context);
                      },
                      child: const Text('적용'),
                    ),
                ]),
            ]);
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('닫기'))],
    );
  }
}

/// 남은 HP 막대 위에 최소~최대 데미지 구간을 겹쳐 보여 준다.
class _RangeBar extends StatelessWidget {
  const _RangeBar({required this.min, required this.max, required this.current});
  final double min, max, current;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      double x(double v) => (v.clamp(0, 1)) * w;
      final hpEnd = x(current);
      final lo = (current - max).clamp(0, 1).toDouble(), hi = (current - min).clamp(0, 1).toDouble();
      return SizedBox(
        height: 10,
        child: Stack(children: [
          Container(decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(5))),
          // 확실히 남는 HP
          Container(
              width: x(lo),
              decoration: BoxDecoration(color: const Color(0xFF34C77B), borderRadius: BorderRadius.circular(5))),
          // 난수에 따라 남거나 깎이는 구간
          Positioned(
              left: x(lo),
              width: (x(hi) - x(lo)).clamp(0, w),
              top: 0,
              bottom: 0,
              child: Container(color: const Color(0xFFE0A93B))),
          // 확실히 깎이는 구간
          Positioned(
              left: x(hi),
              width: (hpEnd - x(hi)).clamp(0, w),
              top: 0,
              bottom: 0,
              child: Container(color: const Color(0xFFF0616D).withOpacity(.55))),
        ]),
      );
    });
  }
}
