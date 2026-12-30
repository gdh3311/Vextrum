import 'package:dio/dio.dart';
import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../lab_icons.dart';
import '../api.dart';
import '../main.dart';
import '../team_state.dart';
import '../widgets.dart';
import 'build_loader.dart';
import 'auto_team_result.dart';
import 'calc_common.dart' show PreviewRulesChip;
import '../i18n.dart';

const _focuses = <(String, String, String, LabGlyph)>[
  ('', '알아서 추천', '여러 운영을 비교해 시뮬레이션 성적이 좋은 팀을 찾습니다.', LabGlyph.spark),
  ('speed', '스피드', '스피드가 높은 공격수 3마리를 넣어 먼저 때릴 기회를 늘립니다.', LabGlyph.bolt),
  (
    'physical',
    '물리 공격',
    '공격 능력치를 쓰는 공격수를 3마리 이상 넣고 특수 공격도 보완합니다.',
    LabGlyph.versus
  ),
  (
    'special',
    '특수 공격',
    '특수공격 능력치를 쓰는 공격수를 3마리 이상 넣고 물리 공격도 보완합니다.',
    LabGlyph.crystal
  ),
  ('bulky', '내구', '공격을 받아내는 포켓몬 3마리와 회복 기술을 목표로 구성합니다.', LabGlyph.shield),
  ('balance', '균형', '물리 공격, 특수 공격, 내구 역할을 골고루 섞습니다.', LabGlyph.team),
];
const _weathers = <(String, String, String)>[
  ('', '날씨 조건 없음', ''),
  ('rain', '비', '비를 내릴 포켓몬과 비가 오면 물 기술이 강해지거나 더 빨라지는 포켓몬을 짝짓습니다.'),
  ('sun', '쾌청', '햇살을 만들 포켓몬과 햇살 아래에서 불 기술이 강해지거나 더 빨라지는 포켓몬을 짝짓습니다.'),
  ('sand', '모래바람', '모래바람을 만들고, 모래 속에서 빨라지거나 특수 공격을 더 잘 버티는 포켓몬을 넣습니다.'),
  ('snow', '눈', '눈을 내리고, 눈보라를 쓰거나 눈 속에서 빨라지거나 더 잘 버티는 포켓몬을 넣습니다.'),
];
const _tactics = <(String, String, String, bool)>[
  ('tailwind', '순풍', '일정 턴 동안 아군이 더 빨리 움직이게 합니다.', true),
  ('trickroom', '트릭룸', '느린 포켓몬이 먼저 행동하도록 순서를 바꿉니다.', true),
  ('psychic', '사이코필드', '지상 포켓몬을 선제기에서 보호하고 와이드포스를 강화합니다.', true),
  ('setup', '랭크업', '능력치를 올린 공격수로 후반에 압박합니다.', false),
  ('pivot', '교체 운영', '공격을 받아내거나 교체 기술로 유리한 포켓몬을 내보냅니다.', false),
];

const _originalities = <(String, String, String)>[
  ('meta', '메타 중심', '승률을 가장 우선합니다. 상위 랭커 파티와 비슷한 팀이 나올 수 있습니다.'),
  ('balanced', '균형', '랭커 파티와 최대 3마리까지만 겹치게 하고, 그 안에서 승률이 가장 높은 팀을 찾습니다. 같은 전략도 여러 에이스에서 출발합니다.'),
  ('unique', '독창적', '랭커 파티와 최대 2마리만 겹치는 나만의 팀을 찾습니다. 메타 핵심을 덜 쓰는 만큼 승률은 조금 낮을 수 있습니다.'),
];
const _tournamentModes = <(String, String, String)>[
  ('off', '쓰지 않음', '랭커 파티와 사용률 자료만 씁니다.'),
  ('reference', '참고', '최근 온라인 대회 상위 8팀에서 함께 자주 쓰인 조합에 점수를 더합니다. 대회 팀도 팀 개성의 겹침 기준에 넣습니다.'),
  ('base', '출발점', '시뮬레이션 승률이 높은 대회 팀을 출발점으로 넣고 거기서 고쳐 나갑니다. 대회 팀과 많이 겹칠 수 있습니다.'),
];
const _jokerModes = <(String, String, String)>[
  ('off', '제외', '사용률 40위 안의 포켓몬으로만 구성합니다.'),
  ('allow', '허용', '조커 파인더의 세트도 후보에 넣어 함께 겨룹니다.'),
  ('force', '1마리 필수', '팀마다 사용률 40위 밖의 조커를 1마리 넣습니다.'),
];
const _megaModes = <(String, String, String)>[
  ('auto', '자동', '메가스톤은 많아야 1~2개. 성적이 좋은 쪽을 고릅니다.'),
  ('one', '1마리 필수', '메가진화 포켓몬을 반드시 1마리 넣습니다.'),
  ('none', '쓰지 않음', '메가스톤 없이 도구를 자유롭게 씁니다.'),
];
const _cores = <(String, String, String)>[
  ('', '상관없음', ''),
  ('fwg', '불·물·풀', '서로의 약점을 받아주는 불·물·풀 타입을 함께 넣습니다.'),
  ('dsf', '드래곤·강철·페어리', '드래곤·강철·페어리 타입으로 서로의 약점을 받아줍니다.'),
  ('resist', '약점 최소화', '여러 마리가 같은 약점을 갖는 구성을 더 강하게 피합니다.'),
];
const _tunes = <(String, String, String)>[
  ('off', '사용률 세트', '각 포켓몬의 가장 흔한 세트를 그대로 씁니다.'),
  ('quick', '빠르게', '도구·특성·기술·능력 포인트를 바꿔 보고 확인합니다 (후보당 40판 → 160판).'),
  ('standard', '표준', '도구·특성·기술·능력 포인트를 바꿔 보고 확인합니다 (후보당 60판 → 240판).'),
  ('deep', '정밀', '도구·특성·기술·능력 포인트를 바꿔 보고 확인합니다 (후보당 100판 → 400판).'),
];

/// 화면을 떠났다 돌아와도 조건·결과·진행 중인 작업을 이어 보도록 형식별로 기억한다.
class _AutoTeamSession {
  Set<String> tactics = {}, avoid = {};
  String focus = '', weather = '', objective = 'win', depth = 'standard', cpu = 'ultra';
  String joker = 'allow', mega = 'auto', core = '', tune = 'standard', originality = 'balanced';
  String tournaments = 'reference';
  Map<String, Json> include = {}, exclude = {};
  Set<String> locked = {};
  bool rankers = true, building = false;
  Json? result, progress;
  String? buildVersion, previewVersion;
  bool preview = false;
  String? error, job;
}

final _sessions = <String, _AutoTeamSession>{};

/// 대략 걸리는 시간 (6코어 PC 실측: 빠르게 약 1분, 표준 약 2분, 정밀 약 3분)
String _eta(String depth, String cpu, String tune) {
  var minutes = switch (depth) { 'quick' => 1.0, 'deep' => 2.7, _ => 1.8 };
  if (tune == 'off') minutes -= .4;
  if (cpu == 'champion') minutes *= 1.6;
  if (cpu == 'master') minutes *= 1.15;
  final rounded = minutes < 1.25 ? 1 : minutes.round();
  return tr('약 {}분').replaceFirst('{}', '$rounded');
}

class AutoTeamPage extends ConsumerWidget {
  const AutoTeamPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final format = ref.watch(formatProvider);
    return _AutoTeamForm(format: format, key: ValueKey(format));
  }
}

class _AutoTeamForm extends ConsumerStatefulWidget {
  const _AutoTeamForm({super.key, required this.format});
  final String format;

  @override
  ConsumerState<_AutoTeamForm> createState() => _AutoTeamFormState();
}

class _AutoTeamFormState extends ConsumerState<_AutoTeamForm> {
  final tactics = <String>{};
  final avoid = <String>{}; // 비선호 전략: 이 전략의 시동 세트는 (꼭 넣을 포켓몬이 아니면) 팀에 넣지 않는다
  String focus = '';
  String weather = '';
  final include = <String, Json>{};
  final exclude = <String, Json>{};
  final locked = <String>{};
  String objective = 'win';
  String depth = 'standard';
  String cpu = 'ultra';
  String joker = 'allow';
  String mega = 'auto';
  String core = '';
  String tune = 'standard';
  bool rankers = true;
  String originality = 'balanced';
  String tournaments = 'reference';
  Json? result;
  String? error;
  bool building = false;
  Json? progress;
  int _run = 0;
  String? job;
  final resultsKey = GlobalKey();
  final loaderKey = GlobalKey();
  final cardKeys = <GlobalKey>[];

  _AutoTeamSession get _session => _sessions.putIfAbsent(widget.format, _AutoTeamSession.new);

  @override
  void initState() {
    super.initState();
    final s = _session;
    tactics.addAll(s.tactics);
    avoid.addAll(s.avoid);
    include.addAll(s.include);
    exclude.addAll(s.exclude);
    locked.addAll(s.locked);
    focus = s.focus;
    weather = s.weather;
    objective = s.objective;
    depth = s.depth;
    cpu = s.cpu;
    joker = s.joker;
    mega = s.mega;
    core = s.core;
    tune = s.tune;
    rankers = s.rankers;
    originality = s.originality;
    tournaments = s.tournaments;
    result = s.result;
    error = s.error;
    // 만드는 중에 다른 화면에 다녀왔으면 서버 작업을 그대로 이어서 기다린다.
    if (s.building && s.job != null) {
      job = s.job;
      building = true;
      progress = s.progress;
      final run = ++_run;
      _finish(() => _follow(s.job!, run), run);
    }
  }

  @override
  void dispose() {
    final s = _session
      ..tactics = {...tactics}
      ..avoid = {...avoid}
      ..include = {...include}
      ..exclude = {...exclude}
      ..locked = {...locked}
      ..focus = focus
      ..weather = weather
      ..objective = objective
      ..depth = depth
      ..cpu = cpu
      ..joker = joker
      ..mega = mega
      ..core = core
      ..tune = tune
      ..rankers = rankers
      ..originality = originality
      ..tournaments = tournaments
      ..result = result
      ..error = error
      ..building = building
      ..progress = progress;
    s.job = building ? job : null;
    super.dispose();
  }

  GlobalKey _cardKey(int i) {
    while (cardKeys.length <= i) {
      cardKeys.add(GlobalKey());
    }
    return cardKeys[i];
  }

  void _cancel() {
    final id = job;
    setState(() {
      _run++;
      building = false;
      progress = null;
      job = null;
    });
    _session
      ..building = false
      ..job = null;
    // 서버 계산도 멈춘다 (다음 팀 구성이 느려지지 않게).
    if (id != null) dio.post('/api/team/build/$id/cancel').ignore();
  }

  void _change(VoidCallback action) {
    setState(() {
      action();
      result = null;
      error = null;
    });
  }

  Future<void> _add(List<Json> mons, Set<String> excluded,
      Map<String, Json> destination) async {
    final selected = await showPokemonPicker(
      context,
      mons.where((p) => p['eligible'] != false && !excluded.contains(p['id'])).toList(),
      widget.format,
    );
    if (!mounted || selected == null) return;
    _change(() => destination[selected['id'] as String] = selected);
  }

  Future<void> _generate(List<Json> sets) async {
    final run = ++_run;
    _session
      ..buildVersion = ref.read(battleDataVersionProvider)
      ..preview = ref.read(previewRulesProvider)
      ..previewVersion = ref.read(previewVersionProvider);
    setState(() {
      building = true;
      result = null;
      error = null;
      progress = null;
      job = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (loaderKey.currentContext case final target?) {
        Scrollable.ensureVisible(target,
            alignment: .5, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
      }
    });
    final body = {
      'format': widget.format,
      'styles': [
        if (focus.isNotEmpty) focus,
        if (weather.isNotEmpty) weather,
        ...tactics
      ],
      'avoid': [
        for (final key in avoid)
          if (key != focus && key != weather && !tactics.contains(key)) key
      ],
      'include': include.keys.toList(),
      'exclude': exclude.keys.toList(),
      'locked': sets,
      'objective': objective,
      'depth': depth,
      'cpu': cpu,
      'joker': joker,
      'mega': mega,
      'core': core,
      'tune': tune,
      'rankers': rankers,
      'originality': originality,
      'tournaments': widget.format == 'Doubles' ? tournaments : 'off',
      'preview': ref.read(previewRulesProvider),
    };
    await _finish(() async {
      try {
        // 뒤에서 돌리고 진행 상황을 받아 애니메이션에 보여 준다.
        final started = (await dio.post('/api/team/build/start', data: body)).data as Json;
        final id = started['id'] as String;
        job = id;
        _session
          ..job = id
          ..building = true;
        return await _follow(id, run);
      } on DioException catch (failure) {
        if (failure.response?.statusCode != 404 && failure.response?.statusCode != 405) rethrow;
        // 진행 상황을 모르는 예전 서버
        return (await dio.post('/api/team/build', data: body)).data as Json;
      }
    }, run);
  }

  /// 작업 결과를 기다려 화면에 넣는다. 화면을 떠나 있었으면 돌아왔을 때 이어서 기다린다.
  Future<void> _finish(Future<Json> Function() wait, int run) async {
    try {
      final data = await wait();
      _session
        ..job = null
        ..building = false
        ..result = data;
      if (!mounted || run != _run) return;
      setState(() {
        result = data;
        job = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (resultsKey.currentContext case final target?) {
          Scrollable.ensureVisible(target,
              alignment: .02, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
        }
      });
    } on DioException catch (failure) {
      _session
        ..job = null
        ..building = false;
      final body = failure.response?.data;
      final detail = body is Json ? body['detail'] : null;
      final message = failure.response?.statusCode == 422 && detail is String
          ? detail
          : failure.response?.statusCode == 404
              ? tr('이전에 만들던 팀 작업을 찾을 수 없습니다 (앱이 다시 시작됨). 다시 만들어 주세요.')
              : tr('팀을 만들지 못했습니다. 연결을 확인하고 다시 시도해 주세요.');
      _session.error = message;
      if (mounted && run == _run) setState(() => error = message);
    } on _Cancelled {
      // 그만 보기를 눌렀거나 화면을 떠났다 (떠난 경우 작업은 서버에서 계속되고 돌아오면 이어 본다).
    } finally {
      if (mounted && run == _run) setState(() => building = false);
    }
  }

  Future<Json> _follow(String job, int run) async {
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 650));
      if (!mounted || run != _run) throw _Cancelled();
      final status = (await dio.get('/api/team/build/$job')).data as Json;
      if (!mounted || run != _run) throw _Cancelled();
      if (status['progress'] case final Json p) setState(() => progress = p);
      if (status['progress'] case final Json p) _session.progress = p;
      switch (status['state']) {
        case 'done':
          return status['result'] as Json;
        case 'cancelled':
          throw _Cancelled();
        case 'error':
          throw DioException(
            requestOptions: RequestOptions(path: '/api/team/build/$job'),
            response: Response(
              requestOptions: RequestOptions(path: '/api/team/build/$job'),
              statusCode: 422,
              data: {'detail': status['error']},
            ),
          );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final team = ref.watch(teamProvider);
    final preview = ref.watch(previewRulesProvider);
    final mons = preview
        ? ref.watch(previewPokemonListProvider).valueOrNull
        : ref.watch(pokemonListProvider).valueOrNull;
    final version = ref.watch(battleDataVersionProvider);
    final previewVersion = ref.watch(previewVersionProvider);
    final stale = result != null && (_session.preview != preview ||
        (preview && _session.previewVersion != previewVersion) ||
        (_session.buildVersion != null && version != null && _session.buildVersion != version));
    final lockSets = [
      for (final slot in team)
        if (locked.contains(slot.set['id'])) slot.set
    ];
    final fixedCount = include.length + lockSets.length;
    final doubles = widget.format == 'Doubles';
    final cs = Theme.of(context).colorScheme;
    final candidates = (result?['candidates'] as List? ?? []).cast<Json>();
    final unavailable = {
      ...include.keys,
      ...exclude.keys,
      ...lockSets.map((s) => s['id'] as String)
    };
    final textTheme = Theme.of(context).textTheme;
    final muted = TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant, height: 1.4);
    String pick(List<(String, String, String)> options, String value) =>
        tr(options.firstWhere((o) => o.$1 == value).$2);
    final depthLabel = switch (depth) { 'quick' => tr('빠르게'), 'deep' => tr('정밀'), _ => tr('표준') };
    final advancedSummary = [
      '${tr('팀 개성')} ${pick(_originalities, originality)}',
      if (doubles) '${tr('대회 팀')} ${pick(_tournamentModes, tournaments)}',
      '${tr('조커')} ${pick(_jokerModes, joker)}',
      '${tr('메가')} ${pick(_megaModes, mega)}',
      if (core.isNotEmpty) pick(_cores, core),
      '${tr('세트')} ${pick(_tunes, tune)}',
      '${tr('평가')} $depthLabel',
    ].join(' · ');
    Widget chips(List<Widget> children) => Wrap(spacing: 8, runSpacing: 8, children: children);
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 7),
          child: Text(text, style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        );
    Widget monChip(Json p, VoidCallback onDeleted) => InputChip(
          deleteIcon: const LabIcon(LabGlyph.cross, size: 15),
          label: Text('${p['ko'] ?? p['name']}'),
          avatar: Sprite(p['sprite'] as String, size: 24),
          onDeleted: building ? null : onDeleted,
        );
    final selectedTactics = [for (final t in _tactics) if (tactics.contains(t.$1)) t];
    return PageBody(children: [
      PageHeader(
        '팀 자동 구성',
        glyph: LabGlyph.spark,
        subtitle: '${doubles ? '더블배틀' : '싱글배틀'} · 조건에 맞는 6마리 팀을 만들고 같은 상대군에서 성적을 비교합니다.',
        trailing: TextButton(onPressed: () => context.go('/team'), child: const Text('팀 빌더')),
      ),
      if (ref.watch(nextSeasonAtProvider) != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const PreviewRulesChip(),
            Text(
                ref.watch(previewRulesProvider)
                    ? '다음 시즌의 참가 포켓몬·밸런스 조정·새 포켓몬(임시 데이터)으로 팀을 짭니다. 상대 메타는 지금 통계 기준입니다.'
                    : '켜면 시즌이 시작되기 전에 다음 시즌 규칙으로 팀을 미리 짜 볼 수 있습니다.',
                style: muted),
          ]),
        ),
      Section(
        '1. 어떤 팀을 원하나요?',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          chips([
            for (final (key, text, _, glyph) in _focuses)
              ChoiceChip(
                avatar: LabIcon(glyph, size: 17),
                label: Text(text),
                selected: focus == key,
                onSelected: building ? null : (_) => _change(() => focus = key),
              ),
          ]),
          const SizedBox(height: 7),
          Text(_focuses.firstWhere((option) => option.$1 == focus).$3, style: muted),
          label('날씨'),
          chips([
            for (final (key, text, _) in _weathers)
              ChoiceChip(
                label: Text(key.isEmpty ? tr('사용 안 함') : text),
                selected: weather == key,
                onSelected: building
                    ? null
                    : (_) => _change(() {
                          weather = key;
                          avoid.remove(key);
                        }),
              ),
          ]),
          if (weather.isNotEmpty) ...[
            const SizedBox(height: 7),
            Text(_weathers.firstWhere((option) => option.$1 == weather).$3, style: muted),
          ],
          label('전술 (여러 개 선택 가능)'),
          chips([
            for (final (key, text, help, doublesOnly) in _tactics)
              if (doubles || !doublesOnly)
                Tooltip(
                  message: help,
                  child: FilterChip(
                    label: Text(text),
                    selected: tactics.contains(key),
                    onSelected: building
                        ? null
                        : (value) => _change(() {
                              if (value) {
                                tactics.add(key);
                                avoid.remove(key);
                              } else {
                                tactics.remove(key);
                              }
                            }),
                  ),
                ),
          ]),
          for (final (_, text, help, _) in selectedTactics)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${tr(text)} · ${tr(help)}', style: muted),
            ),
          label('피하고 싶은 전략 (여러 개 선택 가능)'),
          chips([
            for (final (key, text) in [
              for (final (key, text, _) in _weathers)
                if (key.isNotEmpty) (key, text),
              for (final (key, text, _, doublesOnly) in _tactics)
                if (doubles || !doublesOnly) (key, text),
            ])
              FilterChip(
                avatar: avoid.contains(key) ? const LabIcon(LabGlyph.cross, size: 15, color: Color(0xFFF0616D)) : null,
                showCheckmark: false,
                label: Text(text),
                selected: avoid.contains(key),
                selectedColor: const Color(0xFFF0616D).withOpacity(.16),
                // 원하는 전략으로 고른 것은 피할 수 없다
                onSelected: building || key == weather || tactics.contains(key)
                    ? null
                    : (value) => _change(() => value ? avoid.add(key) : avoid.remove(key)),
              ),
          ]),
          const SizedBox(height: 6),
          Text(
              avoid.isEmpty
                  ? '고르면 그 전략을 시작하는 세트(예: 순풍·트릭룸을 쓰는 세트, 비를 내리는 특성)는 팀에 넣지 않습니다. 꼭 넣을 포켓몬은 그대로 둡니다.'
                  : tr('피함: {}').replaceFirst(
                      '{}',
                      [
                        for (final (key, text, _) in _weathers)
                          if (avoid.contains(key)) tr(text),
                        for (final (key, text, _, _) in _tactics)
                          if (avoid.contains(key)) tr(text),
                      ].join(', ')),
              style: muted),
        ]),
      ),
      Section(
        '2. 넣거나 뺄 포켓몬',
        subtitle: '선택 사항입니다. 남은 자리는 자동으로 채웁니다.',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('꼭 넣기 · {}/5').replaceFirst('{}', '$fixedCount'),
              style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 7),
          chips([
            for (final p in include.values) monChip(p, () => _change(() => include.remove(p['id']))),
            OutlinedButton.icon(
              onPressed: mons == null || building || fixedCount >= 5 ? null : () => _add(mons, unavailable, include),
              icon: const LabIcon(LabGlyph.plus, size: 18),
              label: const Text('포켓몬 추가'),
            ),
          ]),
          if (team.isNotEmpty) ...[
            label('지금 팀의 세트 그대로 쓰기'),
            chips([
              for (final slot in team)
                FilterChip(
                  label: Text('${slot.detail['ko'] ?? slot.detail['name']}'),
                  avatar: Sprite(slot.sprite, size: 24),
                  selected: locked.contains(slot.set['id']),
                  onSelected: building ||
                          include.containsKey(slot.set['id']) ||
                          exclude.containsKey(slot.set['id']) ||
                          (!locked.contains(slot.set['id']) && fixedCount >= 5)
                      ? null
                      : (value) => _change(() {
                            final id = slot.set['id'] as String;
                            value ? locked.add(id) : locked.remove(id);
                          }),
                ),
            ]),
          ],
          label('빼기'),
          chips([
            for (final p in exclude.values) monChip(p, () => _change(() => exclude.remove(p['id']))),
            OutlinedButton.icon(
              onPressed: mons == null || building || exclude.length >= 12 ? null : () => _add(mons, unavailable, exclude),
              icon: const LabIcon(LabGlyph.plus, size: 18),
              label: const Text('제외할 포켓몬 추가'),
            ),
          ]),
        ]),
      ),
      Container(
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.outlineVariant.withOpacity(.6)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: LabExpansionTile(
          tilePadding: EdgeInsets.zero,
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: const Text('고급 설정'),
          subtitle: Text(advancedSummary, style: muted, maxLines: 2, overflow: TextOverflow.ellipsis),
          children: [
            _OptionRow(
                label: '팀 개성',
                options: _originalities,
                value: originality,
                onChanged: building ? null : (v) => _change(() => originality = v)),
            if (doubles)
              _OptionRow(
                  label: '대회 팀 자료',
                  options: _tournamentModes,
                  value: tournaments,
                  onChanged: building ? null : (v) => _change(() => tournaments = v)),
            _OptionRow(
                label: '조커 포켓몬',
                options: _jokerModes,
                value: joker,
                onChanged: building ? null : (v) => _change(() => joker = v)),
            _OptionRow(
                label: '메가진화',
                options: _megaModes,
                value: mega,
                onChanged: building ? null : (v) => _change(() => mega = v)),
            _OptionRow(
                label: '타입 조합',
                options: _cores,
                value: core,
                onChanged: building ? null : (v) => _change(() => core = v)),
            _OptionRow(
                label: '세트 최적화',
                options: _tunes,
                value: tune,
                onChanged: building ? null : (v) => _change(() => tune = v)),
            _OptionRow(
              label: '팀을 고르는 기준',
              options: [
                ('win', '종합 승률', '여러 상대를 합친 전체 승률이 높은 팀을 먼저 봅니다.'),
                ('stability', '약점 보완', '전략별 승률 중 가장 낮은 값이 높은 팀을 먼저 봅니다.'),
                if (rankers) ('ranker', '랭커 파티 상대', '메타 상대군 승률과 랭커 파티 상대 승률을 반씩 합쳐 봅니다.'),
              ],
              value: objective,
              onChanged: building ? null : (v) => _change(() => objective = v),
            ),
            _OptionRow(
              label: '평가 깊이',
              options: const [
                ('quick', '빠르게', '약 1분 · 후보 36팀을 겨뤄 고르고 최종 40판으로 확인합니다. 조건을 여러 번 바꿔 볼 때.'),
                ('standard', '표준', '약 2분 · 후보 56팀, 멤버 교체 2라운드, 최종 80판. 보통은 이것으로 충분합니다.'),
                ('deep', '정밀', '약 3분 · 후보 90팀, 멤버 교체 3라운드, 최종 160판. 마지막으로 확정할 때.'),
              ],
              value: depth,
              onChanged: building ? null : (v) => _change(() => depth = v),
            ),
            _OptionRow(
              label: '검증 CPU',
              options: const [
                ('ultra', '하이퍼볼', '표준 CPU'),
                ('master', '마스터볼', '상대 행동을 예측하는 CPU'),
                ('champion', '챔피언', '실전 플레이어 수준 · 시간이 1.5배 이상 걸립니다'),
              ],
              value: cpu,
              onChanged: building ? null : (v) => _change(() => cpu = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('랭커 파티 상대 전적도 확인'),
              subtitle: const Text('시즌 상위 랭커 파티와도 싸워 유리·호각·불리를 보여 줍니다.'),
              value: rankers,
              onChanged: building
                  ? null
                  : (v) => _change(() {
                        rankers = v;
                        if (!v && objective == 'ranker') objective = 'win';
                      }),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: building
            ? TeamBuildLoader(
                key: loaderKey,
                progress: progress,
                onCancel: _cancel,
              )
            : SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                  onPressed: () => _generate(lockSets),
                  icon: const LabIcon(LabGlyph.spark, size: 18),
                  label: Text('${tr('팀 만들고 성적 비교')} · ${_eta(depth, cpu, tune)}'),
                ),
              ),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(error!, style: TextStyle(color: cs.error)),
        ),
      if (stale)
        Text('적용 규칙이나 데이터가 바뀌어 이전 추천을 숨겼습니다. 선택한 조건으로 다시 만들 수 있습니다.', style: muted)
      else if (result?['evaluation'] case final Json evaluation) ...[
        Padding(
          key: resultsKey,
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('추천 팀 {}개').replaceFirst('{}', '${candidates.length}'),
                style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text(
                result?['cached'] == true
                    ? tr('같은 조건으로 만든 결과를 바로 불러왔습니다 (후보 {}팀 비교)')
                        .replaceFirst('{}', '${evaluation['screened']}')
                    : tr('후보 {}팀을 모의전으로 겨뤄 고르고, 처음 보는 상대로 다시 검증했습니다 · {}초')
                        .replaceFirst('{}', '${evaluation['screened']}')
                        .replaceFirst('{}', '${(evaluation['seconds'] as num? ?? 0).round()}'),
                style: muted),
            Text('승률은 앱의 배틀 엔진과 CPU 기준이며 실제 랭크전 승률이 아닙니다.', style: muted),
          ]),
        ),
        if ((evaluation['ignored'] as List? ?? const []).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
                tr('싱글배틀에서는 쓸 수 없는 전술을 빼고 만들었습니다: {}')
                    .replaceFirst('{}', (evaluation['ignored'] as List).map((e) => tr(e as String)).join(', ')),
                style: muted),
          ),
        for (final w in (evaluation['dataWarnings'] as List? ?? const []).cast<Json>())
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
                color: (w['level'] == 'warn' ? cs.tertiaryContainer : cs.surfaceContainerHigh),
                borderRadius: BorderRadius.circular(10)),
            child: Text(tr(w['text'] as String),
                style: TextStyle(color: w['level'] == 'warn' ? cs.onTertiaryContainer : null, fontSize: 12.5)),
          ),
        if (result?['splitWeather'] == true)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('서로 덮어쓰는 날씨는 각각 후보를 만들었습니다.', style: muted),
          ),
        if (candidates.length > 1)
          AutoTeamCompare(
            candidates: candidates,
            onOpen: (i) {
              if (i < cardKeys.length && cardKeys[i].currentContext != null) {
                Scrollable.ensureVisible(cardKeys[i].currentContext!,
                    alignment: .02, duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic);
              }
            },
          ),
        for (final (i, candidate) in candidates.indexed)
          KeyedSubtree(
            key: _cardKey(i),
            child: AutoTeamCard(key: ValueKey(candidate['id']), party: candidate, index: i),
          ),
      ],
    ]);
  }
}

/// 라벨 + 선택 칩 + 고른 항목 설명
class _OptionRow extends StatelessWidget {
  const _OptionRow(
      {required this.label,
      required this.options,
      required this.value,
      required this.onChanged});
  final String label;
  final List<(String, String, String)> options;
  final String value;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final help = options.firstWhere((o) => o.$1 == value).$3;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.titleSmall),
        const SizedBox(height: 5),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final (key, text, _) in options)
            ChoiceChip(
              label: Text(text),
              selected: value == key,
              onSelected: onChanged == null ? null : (_) => onChanged!(key),
            ),
        ]),
        if (help.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(help, style: theme.textTheme.bodySmall),
        ],
      ]),
    );
  }
}

class _Cancelled implements Exception {}
