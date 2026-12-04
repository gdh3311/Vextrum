import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lab_icons.dart';
import 'api.dart';
import 'app_updates.dart';
import 'arena_ui.dart';
import 'backend_launcher.dart';
import 'pages/auto_team_page.dart';
import 'pages/battle_page.dart';
import 'pages/research_page.dart';
import 'pages/workspace_page.dart';
import 'pages/enemy_page.dart';
import 'pages/joker_page.dart';
import 'pages/meta_page.dart';
import 'pages/parties_page.dart';
import 'pages/tournaments_page.dart';
import 'pages/pokemon_page.dart';
import 'pages/pokemon_overview.dart';
import 'pages/settings_page.dart';
import 'pages/speed_page.dart';
import 'pages/type_chart_page.dart';
import 'pages/damage_page.dart';
import 'pages/next_season_page.dart';
import 'pages/team_page.dart';
import 'settings.dart';
import 'theme.dart';
import 'i18n.dart';

// ignore: unused_element
AppLifecycleListener? _exitListener;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 배포판: 실행 파일 옆 backend 폴더의 서버를 앱이 직접 켜고, 창을 닫으면 끈다.
  await ensureLocalBackend();
  _exitListener = AppLifecycleListener(onExitRequested: () async {
    await applyUpdateOnExit(); // 받아 둔 새 버전이 있으면 앱이 꺼진 뒤 적용
    stopLocalBackend();
    return AppExitResponse.exit;
  }, onDetach: stopLocalBackend);
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {}
  final fmt = prefs?.getString('format');
  final dark = prefs?.getBool('dark');
  final themeName = prefs?.getString('themeMode');
  final theme = switch (themeName) {
    'system' => ThemeMode.system,
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => dark == null ? null : (dark ? ThemeMode.dark : ThemeMode.light),
  };
  final arenaScene = prefs?.getInt('arenaScene');
  runApp(ProviderScope(
    overrides: [
      if (fmt == 'Singles' || fmt == 'Doubles') formatProvider.overrideWith((ref) => fmt!),
      if (theme != null) themeModeProvider.overrideWith((ref) => theme),
      settingsProvider.overrideWith((ref) => AppSettings.load(prefs)),
      if (arenaScene != null) arenaSceneProvider.overrideWith((ref) => arenaScene),
    ],
    observers: [_SettingsSaver(prefs)],
    child: const MetaLabApp(),
  ));
  startAutoUpdate();
}

/// 배틀 형식, 화면 밝기, 경기장 선택을 저장한다.
class _SettingsSaver extends ProviderObserver {
  final SharedPreferences? prefs;
  _SettingsSaver(this.prefs);
  @override
  void didUpdateProvider(ProviderBase provider, Object? previousValue, Object? newValue, ProviderContainer container) {
    if (provider == formatProvider && newValue is String) prefs?.setString('format', newValue);
    if (provider == themeModeProvider && newValue is ThemeMode) prefs?.setString('themeMode', newValue.name);
    if (provider == arenaSceneProvider && newValue is int) prefs?.setInt('arenaScene', newValue);
  }
}

final _navScroll = ScrollController();

Page<void> _routePage(GoRouterState state, Widget child) => CustomTransitionPage<void>(
      key: state.pageKey,
      child: child,
      transitionDuration: const Duration(milliseconds: 260),
      // 이전 화면이 먼저 사라진 뒤 새 화면이 나타나게 한다 (두 화면 글자가 겹쳐 보이지 않도록).
      reverseTransitionDuration: const Duration(milliseconds: 90),
      transitionsBuilder: (context, animation, _, page) {
        if (MediaQuery.disableAnimationsOf(context)) return page;
        final progress = animation.drive(CurveTween(curve: const Interval(.4, 1, curve: Curves.easeOutCubic)));
        return FadeTransition(
          opacity: progress,
          child: SlideTransition(
            position: progress.drive(Tween(begin: const Offset(0, .012), end: Offset.zero)),
            child: page,
          ),
        );
      },
    );

final _router = GoRouter(routes: [
  ShellRoute(
    builder: (context, state, child) => Shell(location: state.uri.path, child: child),
    routes: [
      GoRoute(path: '/', pageBuilder: (c, s) => _routePage(s, const MetaPage())),
      GoRoute(path: '/team', pageBuilder: (c, s) => _routePage(s, const TeamPage())),
      GoRoute(path: '/workspace', pageBuilder: (c, s) => _routePage(s, WorkspacePage(
        initialTab: s.uri.queryParameters['tab'] == 'feedback' ? 3 : 0,
      ))),
      GoRoute(path: '/team/auto', pageBuilder: (c, s) => _routePage(s, const AutoTeamPage())),
      GoRoute(path: '/enemy', pageBuilder: (c, s) => _routePage(s, const EnemyPage())),
      GoRoute(path: '/jokers', pageBuilder: (c, s) => _routePage(s, const JokerPage())),
      GoRoute(path: '/parties', pageBuilder: (c, s) => _routePage(s, const PartiesPage())),
      GoRoute(path: '/tournaments', pageBuilder: (c, s) => _routePage(s, const TournamentsPage())),
      GoRoute(path: '/battle', pageBuilder: (c, s) => _routePage(s, BattlePage(practice: s.extra as Json?))),
      GoRoute(path: '/research', pageBuilder: (c, s) => _routePage(s, const ResearchPage())),
      GoRoute(path: '/speed', pageBuilder: (c, s) => _routePage(s, const SpeedPage())),
      GoRoute(path: '/damage', pageBuilder: (c, s) => _routePage(s, const DamagePage())),
      GoRoute(path: '/types', pageBuilder: (c, s) => _routePage(s, const TypeChartPage())),
      GoRoute(path: '/next', pageBuilder: (c, s) => _routePage(s, const NextSeasonPage())),
      GoRoute(path: '/settings', pageBuilder: (c, s) => _routePage(s, const SettingsPage())),
      GoRoute(
          path: '/pokemon/:id',
          pageBuilder: (c, s) {
            final id = s.pathParameters['id']!;
            final season = s.uri.queryParameters['season'];
            return _routePage(
              s, season == null
                  ? PokemonPage(id: id)
                  : PageBody(children: [PokemonOverview(id: id, season: season)]),
            );
          }),
    ],
  ),
]);

class MetaLabApp extends ConsumerWidget {
  const MetaLabApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsNotifierProvider);
    ref.listen(dataSyncProvider, (previous, next) {
      final before = previous?.valueOrNull;
      final after = next.valueOrNull;
      if (after == null) return;
      if (after['dataVersion'] != null &&
          (before?['dataVersion'] != after['dataVersion'] || before?['rulesVersion'] != after['rulesVersion'])) {
        invalidateBattleData(ref);
        ref.read(battleDataVersionProvider.notifier).state = "${after['dataVersion']}/${after['rulesVersion'] ?? ''}";
      } else if (before?['newsVersion'] != after['newsVersion']) {
        ref.invalidate(infoProvider);
        ref.invalidate(seasonMetaProvider);
      }
    });
    // 언어·이름 표시가 바뀌면 SettingsNotifier 가 화면 전체를 다시 그린다 (문구는 그릴 때 번역된다).
    return MaterialApp.router(
      title: 'Champions Meta Lab',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: ref.watch(themeModeProvider),
      routerConfig: _router,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(s.textScale),
            disableAnimations: mq.disableAnimations || s.reduceMotion,
          ),
          child: child!,
        );
      },
    );
  }
}

/// 메뉴: 하는 일별로 4묶음. 좁은 화면에서는 아래 막대에 묶음 4개, 묶음 안의 화면은 위쪽 탭으로 고른다.
class _Dest {
  final String path;
  final LabGlyph glyph;
  final String label;
  final Color color;
  final List<String> also; // 같은 메뉴로 보는 다른 경로 (예: 배틀 계산기의 스피드/데미지)
  const _Dest(this.path, this.glyph, this.label, this.color, {this.also = const []});
  bool matches(String location) =>
      [path, ...also].any((p) => location == p || (p != '/' && location.startsWith('$p/')));
}

class _Group {
  final String title;
  final String short;
  final LabGlyph glyph;
  final List<_Dest> items;
  const _Group(this.title, this.short, this.glyph, this.items);
}

const _groups = [
  _Group('메타 분석', '메타', LabGlyph.meta, [
    _Dest('/', LabGlyph.meta, '메타', Color(0xFF78DACE)),
    _Dest('/next', LabGlyph.spark, '다음 시즌', Color(0xFFFFD56B)),
    _Dest('/parties', LabGlyph.archive, '파티 탐색', Color(0xFFFFCB6D)),
    _Dest('/tournaments', LabGlyph.star, '대회 팀', Color(0xFFF5C84C)),
    _Dest('/jokers', LabGlyph.crystal, '조커 파인더', Color(0xFFC3A6FF)),
  ]),
  _Group('팀 만들기', '팀', LabGlyph.team, [
    _Dest('/team', LabGlyph.team, '팀 빌더', Color(0xFF83B9FF)),
    _Dest('/workspace', LabGlyph.stack, '팀 워크스페이스', Color(0xFF8FD3FF)),
  ]),
  _Group('배틀 준비', '준비', LabGlyph.versus, [
    _Dest('/enemy', LabGlyph.versus, '상대 분석', Color(0xFFFF9C92)),
    _Dest('/speed', LabGlyph.bolt, '배틀 계산기', Color(0xFF9FD8FF), also: ['/damage']),
    _Dest('/types', LabGlyph.shield, '타입 상성표', Color(0xFFFFB38A)),
  ]),
  _Group('시뮬레이션', '배틀', LabGlyph.controller, [
    _Dest('/battle', LabGlyph.controller, '가상 배틀', Color(0xFFA8DF98)),
    _Dest('/research', LabGlyph.spark, '자동 연구', Color(0xFFFF9EDB)),
  ]),
];

class _Logo extends StatelessWidget {
  const _Logo();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 39, height: 39,
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFFFFDB80), Color(0xFFEFA94D)]),
          borderRadius: BorderRadius.circular(11),
        ),
        child: const Center(child: LabIcon(LabGlyph.ball, size: 28, color: Color(0xFF1C2B41))),
      ),
      const SizedBox(width: 9),
      Flexible(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('CHAMPIONS', overflow: TextOverflow.ellipsis, style: TextStyle(
              color: cs.onSurfaceVariant, fontSize: 9, letterSpacing: 1.8, fontWeight: FontWeight.w700)),
          const Text('META LAB', overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, letterSpacing: .65, height: 1.1)),
        ]),
      ),
    ]);
  }
}

class _FormatToggle extends ConsumerWidget {
  final bool expand;
  const _FormatToggle({this.expand = false});
  @override
  Widget build(BuildContext context, WidgetRef ref) => SegmentedButton<String>(
        showSelectedIcon: false,
        expandedInsets: expand ? EdgeInsets.zero : null,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        segments: const [
          ButtonSegment(value: 'Doubles', label: Text('더블')),
          ButtonSegment(value: 'Singles', label: Text('싱글')),
        ],
        selected: {ref.watch(formatProvider)},
        onSelectionChanged: (s) => ref.read(formatProvider.notifier).state = s.first,
      );
}

class Shell extends ConsumerWidget {
  final String location;
  final Widget child;
  const Shell({super.key, required this.location, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 960;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hasRuleAlerts = ref.watch(dataSyncProvider.select(
      (status) => (status.valueOrNull?['ruleAlerts'] as List?)?.isNotEmpty ?? false,
    ));
    // '다음 시즌'은 발표된 다음 시즌 변경이 있을 때만 메뉴에 보인다.
    final status = ref.watch(dataSyncProvider);
    final showNext = ref.watch(nextSeasonAtProvider) != null;
    final groups = [
      for (final g in _groups)
        _Group(g.title, g.short, g.glyph, [for (final d in g.items) if (d.path != '/next' || showNext) d]),
    ];
    if (!showNext && status.hasValue && location == '/next') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.go('/');
      });
    }
    final isDetail = location.startsWith('/pokemon');
    final isTeamDraft = location == '/team/auto';
    // 지금 화면이 속한 묶음과 메뉴 (상세 화면이면 없음)
    var group = 0;
    _Dest? current;
    for (var g = 0; g < groups.length && current == null; g++) {
      for (final d in groups[g].items) {
        if (d.matches(location)) {
          group = g;
          current = d;
          break;
        }
      }
    }
    if (isDetail) current = null;
    void back() => context.canPop() ? context.pop() : context.go(isTeamDraft ? '/team' : '/');
    void toggleTheme() => ref.read(themeModeProvider.notifier).state = dark ? ThemeMode.light : ThemeMode.dark;

    if (!wide) {
      return Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: isDetail || isTeamDraft
              ? IconButton(tooltip: tr('뒤로'), icon: const LabIcon(LabGlyph.back), onPressed: back)
              : null,
          titleSpacing: isDetail || isTeamDraft ? 0 : 16,
          title: const _Logo(),
        actions: [
          const _FormatToggle(),
          const UpdatesButton(compact: true),
          IconButton(
            tooltip: tr(hasRuleAlerts ? '설정 · 배틀 규칙 확인 필요' : '설정'),
            onPressed: () => context.go('/settings'),
            icon: Badge(
              isLabelVisible: hasRuleAlerts,
              child: Icon(Icons.settings_outlined, size: 20, color: location == '/settings' ? cs.primary : null),
            ),
          ),
          IconButton(
            tooltip: tr(dark ? '밝은 화면' : '어두운 화면'),
            onPressed: toggleTheme,
            icon: LabIcon(dark ? LabGlyph.sun : LabGlyph.moon, size: 19),
          ),
        ],
        ),
        body: Column(children: [
          if (current != null && groups[group].items.length > 1)
            Container(
              width: double.infinity,
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final d in groups[group].items)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        avatar: LabIcon(d.glyph, size: 16, color: d == current ? cs.primary : null),
                        label: Text(d.label),
                        selected: d == current,
                        showCheckmark: false,
                        onSelected: (_) => context.go(d.path),
                      ),
                    ),
                ]),
              ),
            ),
          Expanded(child: child),
        ]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: group,
          onDestinationSelected: (i) => context.go(groups[i].items.first.path),
          destinations: [
            for (final g in groups)
              NavigationDestination(icon: LabIcon(g.glyph, size: 22),
                  selectedIcon: LabIcon(g.glyph, size: 22, color: cs.primary), label: tr(g.short)),
          ],
        ),
      );
    }

    return Scaffold(
      body: Row(children: [
        Container(
          width: 218,
          decoration: BoxDecoration(
            color: cs.surfaceContainerLowest,
            border: Border(right: BorderSide(color: cs.outlineVariant)),
          ),
          padding: const EdgeInsets.fromLTRB(14, 24, 14, 15),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(padding: EdgeInsets.only(left: 8), child: _Logo()),
            const SizedBox(height: 21),
            // 창이 낮으면 메뉴 일부가 아래에 숨는다: 스크롤 막대를 늘 보여 더 있다는 걸 알린다.
            Expanded(child: Scrollbar(controller: _navScroll, thumbVisibility: true, child: ListView(
                controller: _navScroll, padding: const EdgeInsets.only(right: 6), children: [
              for (final g in groups) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(10, g == groups.first ? 0 : 10, 8, 5),
                  child: Text(g.title,
                      style: TextStyle(
                          fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: .3, color: cs.onSurfaceVariant)),
                ),
                for (final d in g.items)
                  _NavItem(
                    icon: d.glyph,
                    accent: dark ? d.color : cs.primary,
                    label: d.label,
                    selected: d == current,
                    onTap: () => context.go(d.path),
                  ),
              ],
            ]))),
            const UpdatesButton(),
            const SizedBox(height: 6),
            const Divider(height: 12),
            Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 6, top: 2),
              child: Text('배틀 형식', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ),
            const _FormatToggle(expand: true),
            const SizedBox(height: 8),
            // 설정·화면 밝기는 한 줄에 (메뉴 목록에 자리를 더 준다)
            Row(children: [
              Expanded(
                child: _NavItem(
                    icon: LabGlyph.spark,
                    accent: cs.primary,
                    label: '설정',
                    hasAlert: hasRuleAlerts,
                    selected: location == '/settings',
                    onTap: () => context.go('/settings')),
              ),
              IconButton(
                tooltip: tr(dark ? '밝은 화면' : '어두운 화면'),
                onPressed: toggleTheme,
                icon: LabIcon(dark ? LabGlyph.sun : LabGlyph.moon, size: 19),
              ),
            ]),
          ]),
        ),
        Expanded(
          child: Column(children: [
            if (isDetail)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 0, 0),
                  child: TextButton.icon(
                      onPressed: back, icon: const LabIcon(LabGlyph.back, size: 18), label: const Text('뒤로')),
                ),
              ),
            Expanded(child: child),
          ]),
        ),
      ]),
    );
  }
}

class _NavItem extends StatelessWidget {
  final LabGlyph icon;
  final String label;
  final bool selected;
  final Color accent;
  final bool hasAlert;
  final VoidCallback onTap;
  const _NavItem({required this.icon, required this.label, required this.selected, required this.accent,
    required this.onTap, this.hasAlert = false});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? accent.withOpacity(.40) : Colors.transparent),
          color: selected ? accent.withOpacity(.12) : Colors.transparent,
        ),
        child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            child: Row(children: [
              Container(
                width: 30, height: 30,
                decoration: BoxDecoration(color: accent.withOpacity(.12), borderRadius: BorderRadius.circular(9)),
                child: Center(
                  child: Badge(
                    isLabelVisible: hasAlert,
                    child: LabIcon(icon, size: 20, color: accent),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(label,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? cs.onSurface : cs.onSurfaceVariant)),
            ]),
          ),
        ),
        ),
      ),
    );
  }
}

/// 본문 공통 래퍼: 최대 폭 제한 + 스크롤
class PageBody extends StatelessWidget {
  final List<Widget> children;
  const PageBody({super.key, required this.children});
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 960;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
        child: ListView(
            padding: wide ? const EdgeInsets.fromLTRB(32, 28, 32, 40) : const EdgeInsets.all(16), children: children),
      ),
    );
  }
}

/// 페이지 제목 + 설명
class PageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final LabGlyph glyph;
  const PageHeader(this.title, {super.key, this.subtitle, this.trailing, this.glyph = LabGlyph.ball});
  @override
  Widget build(BuildContext context) => ArenaHeader(
      title: title, subtitle: subtitle, trailing: trailing, glyph: glyph);
}
