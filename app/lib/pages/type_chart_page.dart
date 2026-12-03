import 'dart:math';

import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api.dart';
import '../i18n.dart';
import '../lab_icons.dart';
import '../main.dart';
import '../settings.dart' show apiContextProvider;
import '../team_state.dart';
import '../widgets.dart';

/// 공격 타입 → 방어 타입 배율 (1배는 생략). 백엔드 typechart.py 와 같은 표다.
const typeChart = <String, Map<String, double>>{
  'Normal': {'Rock': .5, 'Ghost': 0, 'Steel': .5},
  'Fire': {'Fire': .5, 'Water': .5, 'Grass': 2, 'Ice': 2, 'Bug': 2, 'Rock': .5, 'Dragon': .5, 'Steel': 2},
  'Water': {'Fire': 2, 'Water': .5, 'Grass': .5, 'Ground': 2, 'Rock': 2, 'Dragon': .5},
  'Electric': {'Water': 2, 'Electric': .5, 'Grass': .5, 'Ground': 0, 'Flying': 2, 'Dragon': .5},
  'Grass': {'Fire': .5, 'Water': 2, 'Grass': .5, 'Poison': .5, 'Ground': 2, 'Flying': .5, 'Bug': .5, 'Rock': 2,
      'Dragon': .5, 'Steel': .5},
  'Ice': {'Fire': .5, 'Water': .5, 'Grass': 2, 'Ice': .5, 'Ground': 2, 'Flying': 2, 'Dragon': 2, 'Steel': .5},
  'Fighting': {'Normal': 2, 'Ice': 2, 'Poison': .5, 'Flying': .5, 'Psychic': .5, 'Bug': .5, 'Rock': 2, 'Ghost': 0,
      'Dark': 2, 'Steel': 2, 'Fairy': .5},
  'Poison': {'Grass': 2, 'Poison': .5, 'Ground': .5, 'Rock': .5, 'Ghost': .5, 'Steel': 0, 'Fairy': 2},
  'Ground': {'Fire': 2, 'Electric': 2, 'Grass': .5, 'Poison': 2, 'Flying': 0, 'Bug': .5, 'Rock': 2, 'Steel': 2},
  'Flying': {'Electric': .5, 'Grass': 2, 'Fighting': 2, 'Bug': 2, 'Rock': .5, 'Steel': .5},
  'Psychic': {'Fighting': 2, 'Poison': 2, 'Psychic': .5, 'Dark': 0, 'Steel': .5},
  'Bug': {'Fire': .5, 'Grass': 2, 'Fighting': .5, 'Poison': .5, 'Flying': .5, 'Psychic': 2, 'Ghost': .5, 'Dark': 2,
      'Steel': .5, 'Fairy': .5},
  'Rock': {'Fire': 2, 'Ice': 2, 'Fighting': .5, 'Ground': .5, 'Flying': 2, 'Bug': 2, 'Steel': .5},
  'Ghost': {'Normal': 0, 'Psychic': 2, 'Ghost': 2, 'Dark': .5},
  'Dragon': {'Dragon': 2, 'Steel': .5, 'Fairy': 0},
  'Dark': {'Fighting': .5, 'Psychic': 2, 'Ghost': 2, 'Dark': .5, 'Fairy': .5},
  'Steel': {'Fire': .5, 'Water': .5, 'Electric': .5, 'Ice': 2, 'Rock': 2, 'Steel': .5, 'Fairy': 2},
  'Fairy': {'Fire': .5, 'Fighting': 2, 'Poison': .5, 'Dragon': 2, 'Dark': 2, 'Steel': .5},
};

final allTypes = typeKo.keys.toList();

double typeMultiplier(String attack, Iterable<String> defend) =>
    defend.fold(1.0, (m, t) => m * (typeChart[attack]?[t] ?? 1.0));

String multLabel(double m) => switch (m) {
      0 => '0',
      .25 => '¼',
      .5 => '½',
      _ => m == m.roundToDouble() ? '${m.toInt()}' : '$m',
    };

/// 게임 속 메시지처럼 짧게
String multPhrase(double m) => switch (m) {
      0 => '효과가 없는 것 같다…',
      .25 => '효과가 매우 별로다',
      .5 => '효과가 별로인 듯하다',
      2 => '효과가 굉장했다!',
      4 => '효과가 엄청나다!!',
      _ => '보통 효과',
    };

const _hot = Color(0xFFFF7A59);
const _hotter = Color(0xFFFF3D5A);
const _cool = Color(0xFF5B8DEF);
const _cooler = Color(0xFF3F5FBF);
const _none = Color(0xFF6B6F80);
const _strong = Color(0xFF34C77B);
const _weak = _hotter;

Color multColor(double m, ColorScheme cs) => switch (m) {
      0 => _none,
      .25 => _cooler,
      .5 => _cool,
      2 => _hot,
      4 => _hotter,
      _ => cs.onSurfaceVariant,
    };

class TypeChartPage extends ConsumerStatefulWidget {
  const TypeChartPage({super.key});
  @override
  ConsumerState<TypeChartPage> createState() => _TypeChartPageState();
}

class _TypeChartPageState extends ConsumerState<TypeChartPage> {
  String attack = 'Fire';
  List<String> defend = ['Grass', 'Steel'];
  (String, String)? hover;

  void toggleDefend(String t) => setState(() {
        if (defend.contains(t)) {
          if (defend.length > 1) defend = [...defend]..remove(t);
        } else {
          defend = defend.length >= 2 ? [defend.last, t] : [...defend, t];
        }
      });

  @override
  Widget build(BuildContext context) {
    final team = ref.watch(teamProvider);
    return PageBody(children: [
      const PageHeader('타입 상성표', glyph: LabGlyph.shield,
          subtitle: '표에서 칸을 짚으면 상성이 보이고, 줄·열 머리를 누르면 공격·방어 타입을 고릅니다'),
      LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 1100;
        final matrix = _Matrix(
          attack: attack,
          defend: defend,
          hover: hover,
          onHover: (h) => setState(() => hover = h),
          onAttack: (t) => setState(() => attack = t),
          onDefend: toggleDefend,
        );
        final side = Column(children: [
          _DefensePanel(defend: defend, onToggle: toggleDefend, team: team,
              onPick: (types) => setState(() => defend = types)),
          _AttackPanel(attack: attack, onPick: (t) => setState(() => attack = t)),
        ]);
        return wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                matrix,
                const SizedBox(width: 16),
                Expanded(child: side),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [matrix, const SizedBox(height: 16), side]);
      }),
      LayoutBuilder(builder: (context, c) => c.maxWidth >= 1100
          ? const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: _Quiz()),
              SizedBox(width: 16),
              Expanded(child: _MonQuiz()),
            ])
          : const Column(children: [_Quiz(), _MonQuiz()])),
      const _SpeedQuiz(),
    ]);
  }
}

// ---------------------------------------------------------------- 18×18 표
class _Matrix extends StatelessWidget {
  final String attack;
  final List<String> defend;
  final (String, String)? hover;
  final ValueChanged<(String, String)?> onHover;
  final ValueChanged<String> onAttack;
  final ValueChanged<String> onDefend;
  const _Matrix({required this.attack, required this.defend, required this.hover, required this.onHover,
      required this.onAttack, required this.onDefend});

  static const cell = 30.0;
  static const head = 64.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (ha, hd) = hover ?? ('', '');
    final readA = hover?.$1 ?? attack;
    final readD = hover == null ? defend : [hover!.$2];
    final m = typeMultiplier(readA, readD);
    final table = Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          width: head,
          height: head,
          child: Center(
            child: Text('공격 ↓  방어 →', textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant, height: 1.2)),
          ),
        ),
        for (final d in allTypes)
          _Head(type: d, vertical: true, selected: defend.contains(d), lit: d == hd, onTap: () => onDefend(d)),
      ]),
      for (final a in allTypes)
        Row(mainAxisSize: MainAxisSize.min, children: [
          _Head(type: a, vertical: false, selected: a == attack, lit: a == ha, onTap: () => onAttack(a)),
          for (final d in allTypes)
            _Cell(
              mult: typeMultiplier(a, [d]),
              cross: a == ha || d == hd,
              dim: hover != null && a != ha && d != hd,
              focus: a == ha && d == hd,
              picked: a == attack && defend.contains(d),
              onEnter: () => onHover((a, d)),
              onTap: () {
                onAttack(a);
                onDefend(d);
              },
            ),
        ]),
    ]);
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          // 읽어 주는 줄: 지금 짚은 칸 (없으면 고른 공격 → 고른 방어)
          AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: head + cell * 18,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: multColor(m, cs).withOpacity(m == 1 ? .06 : .14),
              border: Border.all(color: multColor(m, cs).withOpacity(m == 1 ? .2 : .5)),
            ),
            child: Row(children: [
              TypeChip(readA, dense: true),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: LabIcon(LabGlyph.forward, size: 14, color: cs.onSurfaceVariant)),
              for (final d in readD) ...[TypeChip(d, dense: true), const SizedBox(width: 4)],
              const SizedBox(width: 6),
              Expanded(
                child: Text(multPhrase(m),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700, color: m == 1 ? cs.onSurfaceVariant : multColor(m, cs))),
              ),
              Text('×${multLabel(m)}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: multColor(m, cs))),
            ]),
          ),
          MouseRegion(
            onExit: (_) => onHover(null),
            child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: table),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 14, runSpacing: 6, children: [
            for (final v in const [2.0, .5, 0.0])
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 18, height: 18,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: multColor(v, cs).withOpacity(.85), borderRadius: BorderRadius.circular(5)),
                  child: Text(multLabel(v), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
                ),
                const SizedBox(width: 6),
                Text(multPhrase(v), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]),
          ]),
        ]),
      ),
    );
  }
}

class _Head extends StatelessWidget {
  final String type;
  final bool vertical;
  final bool selected;
  final bool lit;
  final VoidCallback onTap;
  const _Head({required this.type, required this.vertical, required this.selected, required this.lit, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final base = typeColor[type]!;
    final label = Text(typeKo[type]!,
        maxLines: 1,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: selected ? Colors.white : base));
    return Tooltip(
      message: vertical ? tr('방어 타입으로 고르기') : tr('공격 타입으로 고르기'),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: (vertical ? _Matrix.cell : _Matrix.head) - 2,
          height: (vertical ? _Matrix.head : _Matrix.cell) - 2,
          margin: const EdgeInsets.all(1),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
          decoration: BoxDecoration(
            color: selected ? base : base.withOpacity(lit ? .32 : .14),
            borderRadius: BorderRadius.circular(6),
          ),
          child: vertical
              ? RotatedBox(quarterTurns: 3, child: FittedBox(fit: BoxFit.scaleDown, child: label))
              : FittedBox(fit: BoxFit.scaleDown, child: label),
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  final double mult;
  final bool cross;
  final bool focus;
  final bool picked;
  final VoidCallback onEnter;
  final VoidCallback onTap;
  final bool dim;
  const _Cell({required this.mult, required this.cross, this.dim = false, required this.focus, required this.picked,
      required this.onEnter, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tone = multColor(mult, cs);
    final plain = mult == 1;
    return MouseRegion(
      onEnter: (_) => onEnter(),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: _Matrix.cell - 2,
          height: _Matrix.cell - 2,
          margin: const EdgeInsets.all(1),
          alignment: Alignment.center,
          transform: focus ? (Matrix4.identity()..scale(1.18)) : Matrix4.identity(),
          transformAlignment: Alignment.center,
          decoration: BoxDecoration(
            color: plain
                ? (cross ? cs.onSurface.withOpacity(.07) : cs.onSurface.withOpacity(.025))
                : tone.withOpacity(cross ? 1 : dim ? .35 : .78),
            borderRadius: BorderRadius.circular(focus ? 7 : 5),
            border: picked ? Border.all(color: Colors.white, width: 2) : null,
            boxShadow: focus ? [BoxShadow(color: tone.withOpacity(.5), blurRadius: 10)] : null,
          ),
          child: plain
              ? null
              : Text(multLabel(mult), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white)),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 방어 조합 계산
class _DefensePanel extends StatelessWidget {
  final List<String> defend;
  final ValueChanged<String> onToggle;
  final ValueChanged<List<String>> onPick;
  final List<TeamSlot> team;
  const _DefensePanel({required this.defend, required this.onToggle, required this.onPick, required this.team});

  static List<String> typesOf(TeamSlot s) {
    for (final m in (s.detail['megas'] as List).cast<Json>()) {
      if (m['name'] == s.set['mega']) return (m['types'] as List).cast<String>();
    }
    return (s.detail['types'] as List).cast<String>();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final groups = <double, List<String>>{};
    for (final a in allTypes) {
      groups.putIfAbsent(typeMultiplier(a, defend), () => []).add(a);
    }
    return Section('이 타입이 공격받으면',
        subtitle: '방어 타입을 2개까지 고릅니다 · 내 팀 포켓몬을 누르면 그 타입이 들어갑니다',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (team.isNotEmpty) ...[
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final s in team)
                Tooltip(
                  message: '${s.detail['ko'] ?? s.detail['name']} · ${typesOf(s).map((t) => tr(typeKo[t]!)).join('/')}',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => onPick(typesOf(s)),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: _same(typesOf(s), defend) ? cs.primary : cs.outlineVariant.withOpacity(.5),
                            width: _same(typesOf(s), defend) ? 2 : 1),
                      ),
                      child: Sprite(s.sprite, size: 40),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 12),
          ],
          Wrap(spacing: 5, runSpacing: 5, children: [
            for (final t in allTypes)
              _Pill(type: t, on: defend.contains(t), onTap: () => onToggle(t)),
          ]),
          const SizedBox(height: 14),
          for (final v in const [4.0, 2.0, .5, .25, 0.0])
            if (groups[v] != null) _Bucket(mult: v, types: groups[v]!),
          if (groups[1.0] != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(tr('보통 효과 {}개').replaceFirst('{}', '${groups[1.0]!.length}'),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ),
        ]));
  }

  static bool _same(List<String> a, List<String> b) => a.length == b.length && a.toSet().containsAll(b);
}

class _Pill extends StatelessWidget {
  final String type;
  final bool on;
  final VoidCallback onTap;
  const _Pill({required this.type, required this.on, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final base = typeColor[type]!;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: on ? base : base.withOpacity(.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: base.withOpacity(on ? 1 : .35)),
        ),
        child: Text(typeKo[type]!,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: on ? Colors.white : base)),
      ),
    );
  }
}

class _Bucket extends StatelessWidget {
  final double mult;
  final List<String> types;
  const _Bucket({required this.mult, required this.types});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tone = multColor(mult, cs);
    return TweenAnimationBuilder<double>(
      key: ValueKey('$mult${types.join()}'),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutBack,
      builder: (context, v, child) => Opacity(opacity: v.clamp(0, 1), child: Transform.translate(
          offset: Offset(0, 8 * (1 - v)), child: child)),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(
          color: tone.withOpacity(.08),
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: tone, width: 4)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 46,
            child: Text('×${multLabel(mult)}',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: tone)),
          ),
          Expanded(
            child: Wrap(spacing: 4, runSpacing: 4, children: [for (final t in types) TypeChip(t, dense: true)]),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- 공격 타입 한 개
class _AttackPanel extends StatelessWidget {
  final String attack;
  final ValueChanged<String> onPick;
  const _AttackPanel({required this.attack, required this.onPick});
  @override
  Widget build(BuildContext context) {
    final groups = <double, List<String>>{};
    for (final d in allTypes) {
      groups.putIfAbsent(typeMultiplier(attack, [d]), () => []).add(d);
    }
    return Section('이 타입으로 공격하면',
        subtitle: '표의 줄 머리를 눌러도 바뀝니다',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 5, runSpacing: 5, children: [
            for (final t in allTypes) _Pill(type: t, on: t == attack, onTap: () => onPick(t)),
          ]),
          const SizedBox(height: 14),
          for (final v in const [2.0, .5, 0.0])
            if (groups[v] != null) _Bucket(mult: v, types: groups[v]!),
        ]));
  }
}

// ---------------------------------------------------------------- 상성 퀴즈
class _Quiz extends StatefulWidget {
  const _Quiz();
  @override
  State<_Quiz> createState() => _QuizState();
}

class _QuizState extends State<_Quiz> {
  final _rng = Random();
  late String atk;
  late List<String> defs;
  double? picked;
  int streak = 0, best = 0, solved = 0, tried = 0;

  @override
  void initState() {
    super.initState();
    _next();
  }

  void _next() {
    atk = allTypes[_rng.nextInt(allTypes.length)];
    final a = allTypes[_rng.nextInt(allTypes.length)];
    var b = allTypes[_rng.nextInt(allTypes.length)];
    // 너무 쉬운 '보통' 문제만 나오지 않게, 상성이 걸린 조합을 조금 더 자주 낸다.
    if (typeMultiplier(atk, [a]) == 1 && _rng.nextBool()) {
      final hits = typeChart[atk]!.keys.toList();
      b = hits[_rng.nextInt(hits.length)];
    }
    defs = a == b || _rng.nextInt(3) == 0 ? [a] : [a, b];
    picked = null;
  }

  void _answer(double v) {
    if (picked != null) return;
    final right = v == typeMultiplier(atk, defs);
    setState(() {
      picked = v;
      tried++;
      if (right) {
        solved++;
        streak++;
        best = max(best, streak);
      } else {
        streak = 0;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final answer = typeMultiplier(atk, defs);
    final right = picked != null && picked == answer;
    return Section('상성 퀴즈',
        subtitle: '공격이 얼마나 먹힐까요? 연속으로 맞혀 보세요',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
            child: Text(tr('연속 {}').replaceFirst('{}', '$streak'),
                key: ValueKey(streak),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: streak >= 3 ? _hot : cs.onSurface)),
          ),
          const SizedBox(width: 12),
          Text(tr('최고 {} · {}/{}').replaceFirst('{}', '$best').replaceFirst('{}', '$solved').replaceFirst('{}', '$tried'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 8, children: [
            TypeChip(atk),
            Text('기술로', style: TextStyle(color: cs.onSurfaceVariant)),
            for (final d in defs) TypeChip(d),
            Text('포켓몬을 공격하면?', style: TextStyle(color: cs.onSurfaceVariant)),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final v in const [0.0, .25, .5, 1.0, 2.0, 4.0])
              _Choice(
                mult: v,
                state: picked == null
                    ? 0
                    : v == answer
                        ? 1
                        : v == picked
                            ? -1
                            : 0,
                onTap: () => _answer(v),
              ),
          ]),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            child: picked == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Row(children: [
                      LabIcon(right ? LabGlyph.check : LabGlyph.cross, color: right ? const Color(0xFF34C77B) : _hotter),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          right
                              ? '${tr('정답!')} ${tr(multPhrase(answer))}'
                              : tr('정답은 ×{} · {}').replaceFirst('{}', multLabel(answer)).replaceFirst('{}', tr(multPhrase(answer))),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      FilledButton(onPressed: () => setState(_next), child: const Text('다음 문제')),
                    ]),
                  ),
          ),
        ]));
  }
}

class _Choice extends StatelessWidget {
  final double mult;
  final int state; // 1 정답, -1 고른 오답, 0 그 외
  final VoidCallback onTap;
  const _Choice({required this.mult, required this.state, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tone = state == 1 ? const Color(0xFF34C77B) : state == -1 ? _hotter : multColor(mult, cs);
    return AnimatedScale(
      scale: state == 1 ? 1.12 : 1,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 64,
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tone.withOpacity(state == 0 ? .12 : .9),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: tone.withOpacity(.6)),
          ),
          child: Text('×${multLabel(mult)}',
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w800, color: state == 0 ? tone : Colors.white)),
        ),
      ),
    );
  }
}


// ---------------------------------------------------------------- 포켓몬 타입 맞히기
class _MonQuiz extends ConsumerStatefulWidget {
  const _MonQuiz();
  @override
  ConsumerState<_MonQuiz> createState() => _MonQuizState();
}

class _MonQuizState extends ConsumerState<_MonQuiz> {
  static const metaTop = 80;
  final _rng = Random();
  Json? mon;
  Set<String> picked = {};
  bool revealed = false, hint = false, metaOnly = true, silhouette = false;
  int streak = 0, best = 0, solved = 0, tried = 0;

  List<Json> _pool(List<Json> all, String fmt) {
    if (!metaOnly) return all;
    final ranked = all.where((p) => (p['ranks'] as Map?)?[fmt] != null).toList()
      ..sort((a, b) => ((a['ranks'] as Map)[fmt] as num).compareTo((b['ranks'] as Map)[fmt] as num));
    return ranked.take(metaTop).toList();
  }

  void _next(List<Json> pool) {
    if (pool.isEmpty) return;
    var next = pool[_rng.nextInt(pool.length)];
    if (pool.length > 1 && next['id'] == mon?['id']) next = pool[_rng.nextInt(pool.length)];
    setState(() {
      mon = next;
      picked = {};
      revealed = false;
      hint = false;
    });
  }

  List<String> get answer => ((mon?['types'] ?? const []) as List).cast<String>();
  bool get right => picked.length == answer.length && picked.containsAll(answer);

  void _check() {
    if (picked.isEmpty || revealed) return;
    setState(() {
      revealed = true;
      tried++;
      if (right) {
        solved++;
        streak++;
        best = max(best, streak);
      } else {
        streak = 0;
      }
    });
  }

  void _toggle(String t) {
    if (revealed) return;
    setState(() {
      if (picked.contains(t)) {
        picked = {...picked}..remove(t);
      } else if (picked.length < 2) {
        picked = {...picked, t};
      } else {
        picked = {picked.last, t};
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fmt = ref.watch(formatProvider);
    final all = ref.watch(eligiblePokemonProvider).valueOrNull ?? const <Json>[];
    final pool = _pool(all, fmt);
    if (mon == null && pool.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && mon == null) _next(pool);
      });
    }
    final m = mon;
    final hidden = silhouette && !revealed;
    final name = m == null ? '' : '${m['ko'] ?? m['name']}';
    return Section('포켓몬 타입 맞히기',
        subtitle: '이 포켓몬의 타입은? 1개 또는 2개를 고르고 확인을 누르세요',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
            child: Text(tr('연속 {}').replaceFirst('{}', '$streak'),
                key: ValueKey(streak),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: streak >= 3 ? _hot : cs.onSurface)),
          ),
          const SizedBox(width: 12),
          Text(tr('최고 {} · {}/{}').replaceFirst('{}', '$best').replaceFirst('{}', '$solved').replaceFirst('{}', '$tried'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ]),
        child: m == null
            ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, runSpacing: 6, children: [
                  FilterChip(
                    label: Text(tr('메타 상위 {}마리만').replaceFirst('{}', '$metaTop')),
                    selected: metaOnly,
                    onSelected: (v) {
                      metaOnly = v;
                      _next(_pool(all, fmt));
                    },
                  ),
                  FilterChip(
                    label: const Text('실루엣'),
                    selected: silhouette,
                    onSelected: (v) => setState(() => silhouette = v),
                  ),
                ]),
                const SizedBox(height: 14),
                Row(children: [
                  // 정답을 확인하면 실루엣이 걷히며 살짝 튀어 오른다.
                  TweenAnimationBuilder<double>(
                    key: ValueKey('${m['id']}$revealed'),
                    tween: Tween(begin: revealed ? .85 : 1, end: 1),
                    duration: const Duration(milliseconds: 380),
                    curve: Curves.elasticOut,
                    builder: (context, v, child) => Transform.scale(scale: v, child: child),
                    child: Container(
                      width: 112,
                      height: 112,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(colors: [
                          (revealed ? typeColor[answer.first]! : cs.primary).withOpacity(.28),
                          cs.surfaceContainer,
                        ]),
                      ),
                      child: Center(
                        child: hidden
                            ? ColorFiltered(
                                colorFilter: ColorFilter.mode(cs.onSurface.withOpacity(.85), BlendMode.srcIn),
                                child: Sprite(m['sprite'] as String, size: 92))
                            : Sprite(m['sprite'] as String, size: 92),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(hidden ? '???' : name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      if (revealed)
                        Wrap(spacing: 4, children: [for (final t in answer) TypeChip(t)])
                      else
                        Row(children: [
                          for (var i = 0; i < 2; i++)
                            Container(
                              width: 52,
                              height: 24,
                              margin: const EdgeInsets.only(right: 6),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: cs.outlineVariant),
                                color: i < picked.length ? typeColor[picked.elementAt(i)]!.withOpacity(.85) : null,
                              ),
                              child: Text(
                                  i < picked.length
                                      ? typeKo[picked.elementAt(i)]!
                                      : (hint && i >= answer.length ? '—' : '?'),
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: i < picked.length ? Colors.white : cs.onSurfaceVariant)),
                            ),
                          TextButton(
                            onPressed: hint ? null : () => setState(() => hint = true),
                            child: Text(hint
                                ? tr('타입 {}개').replaceFirst('{}', '${answer.length}')
                                : tr('힌트')),
                          ),
                        ]),
                    ]),
                  ),
                ]),
                const SizedBox(height: 14),
                Wrap(spacing: 5, runSpacing: 5, children: [
                  for (final t in allTypes)
                    Opacity(
                      opacity: revealed && !answer.contains(t) && !picked.contains(t) ? .35 : 1,
                      child: Container(
                        decoration: revealed && answer.contains(t)
                            ? BoxDecoration(
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(color: const Color(0xFF34C77B), width: 2))
                            : null,
                        child: _Pill(type: t, on: picked.contains(t), onTap: () => _toggle(t)),
                      ),
                    ),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  if (revealed) ...[
                    LabIcon(right ? LabGlyph.check : LabGlyph.cross, color: right ? const Color(0xFF34C77B) : _hotter),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        right
                            ? tr('정답! {}의 타입은 {}').replaceFirst('{}', name).replaceFirst('{}', answer.map((t) => tr(typeKo[t]!)).join('/'))
                            : tr('아쉬워요. {}의 타입은 {}').replaceFirst('{}', name).replaceFirst('{}', answer.map((t) => tr(typeKo[t]!)).join('/')),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    FilledButton(onPressed: () => _next(pool), child: const Text('다음 포켓몬')),
                  ] else ...[
                    const Spacer(),
                    TextButton(onPressed: () => _next(pool), child: const Text('건너뛰기')),
                    const SizedBox(width: 8),
                    FilledButton(onPressed: picked.isEmpty ? null : _check, child: const Text('확인')),
                  ],
                ]),
              ]));
  }
}

// ---------------------------------------------------------------- 스피드 퀴즈
final speedPoolProvider = FutureProvider<List<Json>>((ref) async {
  ref.watch(apiContextProvider);
  ref.watch(battleDataVersionProvider);
  final fmt = ref.watch(formatProvider);
  final r = await dio.get('/api/speed-quiz', queryParameters: {'format': fmt, 'top': 60});
  return (r.data as List).cast<Json>();
});

/// 메타 포켓몬 둘 중 누가 먼저 움직이나. 흔한 세트(성격·포인트·도구) 기준 Lv.50 실제 스피드.
class _SpeedQuiz extends ConsumerStatefulWidget {
  const _SpeedQuiz();
  @override
  ConsumerState<_SpeedQuiz> createState() => _SpeedQuizState();
}

class _SpeedQuizState extends ConsumerState<_SpeedQuiz> {
  final _rng = Random();
  Json? a, b;
  String? pick; // 'a' | 'b' | 'tie'
  bool close = true, scarf = true;
  int streak = 0, best = 0, solved = 0, tried = 0;

  int _spe(Json m) => (scarf ? m['speed'] : m['stat']) as int;

  void _next(List<Json> pool) {
    if (pool.length < 2) return;
    final x = pool[_rng.nextInt(pool.length)];
    var others = pool.where((m) => m['id'] != x['id'] && m['ko'] != x['ko']).toList();
    if (close) {
      // 차이가 12 이내인 짝을 우선: 외워 둘 만한 스피드 라인끼리
      final near = others.where((m) => (_spe(m) - _spe(x)).abs() <= 12).toList();
      if (near.isNotEmpty) others = near;
    }
    setState(() {
      a = x;
      b = others[_rng.nextInt(others.length)];
      pick = null;
    });
  }

  String get answer {
    final d = _spe(a!) - _spe(b!);
    return d > 0 ? 'a' : d < 0 ? 'b' : 'tie';
  }

  void _choose(String p) {
    if (pick != null) return;
    setState(() {
      pick = p;
      tried++;
      if (p == answer) {
        solved++;
        streak++;
        best = max(best, streak);
      } else {
        streak = 0;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pool = ref.watch(speedPoolProvider).valueOrNull ?? const <Json>[];
    if (a == null && pool.length >= 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && a == null) _next(pool);
      });
    }
    final done = pick != null;
    return Section('누가 더 빠를까',
        subtitle: '메타 상위 포켓몬의 흔한 세트(성격·포인트·도구) 기준 Lv.50 스피드 · 먼저 움직이는 쪽을 누르세요',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('연속 {}').replaceFirst('{}', '$streak'),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: streak >= 3 ? _hot : cs.onSurface)),
          const SizedBox(width: 12),
          Text(tr('최고 {} · {}/{}').replaceFirst('{}', '$best').replaceFirst('{}', '$solved').replaceFirst('{}', '$tried'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ]),
        child: a == null || b == null
            ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, runSpacing: 6, children: [
                  FilterChip(
                    label: const Text('비슷한 스피드끼리'),
                    selected: close,
                    onSelected: (v) {
                      close = v;
                      _next(pool);
                    },
                  ),
                  FilterChip(
                    label: const Text('구애스카프 반영'),
                    selected: scarf,
                    onSelected: (v) {
                      scarf = v;
                      _next(pool);
                    },
                  ),
                ]),
                const SizedBox(height: 14),
                Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                  Expanded(child: _SpeedCard(a!, _spe(a!), done: done, win: answer == 'a', picked: pick == 'a', onTap: () => _choose('a'))),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('VS', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: cs.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: done ? null : () => _choose('tie'),
                        style: pick == 'tie'
                            ? OutlinedButton.styleFrom(side: BorderSide(color: answer == 'tie' ? _strong : _weak, width: 2))
                            : null,
                        child: const Text('동속'),
                      ),
                    ]),
                  ),
                  Expanded(child: _SpeedCard(b!, _spe(b!), done: done, win: answer == 'b', picked: pick == 'b', onTap: () => _choose('b'))),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: Text(
                      !done
                          ? tr('트릭룸이 없을 때 누가 먼저 움직일까요?')
                          : pick == answer
                              ? (answer == 'tie' ? tr('정답! 동속이라 순서는 무작위입니다') : tr('정답!'))
                              : (answer == 'tie' ? tr('아쉬워요. 둘은 동속입니다') : tr('아쉬워요. 차이는 {}입니다').replaceFirst('{}', '${(_spe(a!) - _spe(b!)).abs()}')),
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: done ? FontWeight.w700 : FontWeight.w400,
                          color: !done ? cs.onSurfaceVariant : pick == answer ? _strong : _weak),
                    ),
                  ),
                  FilledButton.tonal(onPressed: () => _next(pool), child: Text(done ? '다음 문제' : '건너뛰기')),
                ]),
              ]));
  }
}

class _SpeedCard extends StatelessWidget {
  final Json m;
  final int speed;
  final bool done, win, picked;
  final VoidCallback onTap;
  const _SpeedCard(this.m, this.speed, {required this.done, required this.win, required this.picked, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ring = !done ? cs.outlineVariant : win ? _strong : picked ? _weak : cs.outlineVariant;
    final item = m['item'] as Json?;
    final pts = m['points'] as int;
    return InkWell(
      onTap: done ? null : onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: done && win ? _strong.withOpacity(.08) : cs.surfaceContainerHighest.withOpacity(.35),
          border: Border.all(color: ring, width: done && (win || picked) ? 2 : 1),
        ),
        child: Row(children: [
          Sprite(m['sprite'] as String, size: 64),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${m['ko'] ?? m['name']}',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Wrap(spacing: 4, children: [for (final t in (m['types'] as List).cast<String>()) TypeChip(t)]),
              const SizedBox(height: 6),
              if (done) ...[
                Text(tr('스피드 {}').replaceFirst('{}', '$speed'),
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: win ? _strong : cs.onSurface)),
                Text(
                    [
                      tr('종족값 {}').replaceFirst('{}', '${m['base']}'),
                      tr(m['natureKo'] as String? ?? m['nature'] as String),
                      tr('포인트 {}').replaceFirst('{}', '$pts'),
                      if (item != null) tr(item['ko'] as String? ?? item['name'] as String),
                    ].join(' · '),
                    style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
              ] else
                Text(tr('메타 {}위').replaceFirst('{}', '${m['rank']}'),
                    style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
    );
  }
}
