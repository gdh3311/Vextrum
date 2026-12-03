import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api.dart';
import '../i18n.dart';
import '../image_saver.dart';
import '../lab_icons.dart';
import '../settings.dart' show appVersion;
import '../team_state.dart';
import '../widgets.dart';

const cardSize = Size(1200, 675);
const _bg1 = Color(0xFF0E1726), _bg2 = Color(0xFF16233A), _panel = Color(0xFF1B2A44);
const _ink = Color(0xFFEAF1FF), _muted = Color(0xFF93A4C3), _accent = Color(0xFF5EE6C9);
const _statShort = {'hp': 'H', 'atk': 'A', 'def': 'B', 'spa': 'C', 'spd': 'D', 'spe': 'S'};

/// 팀 카드 이미지 미리보기 + 저장·복사.
Future<void> showTeamCardDialog(BuildContext context, WidgetRef ref) async {
  final team = ref.read(teamProvider);
  if (team.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('팀이 비어 있습니다')));
    return;
  }
  await showDialog(context: context, builder: (_) => const _TeamCardDialog());
}

class _TeamCardDialog extends ConsumerStatefulWidget {
  const _TeamCardDialog();
  @override
  ConsumerState<_TeamCardDialog> createState() => _TeamCardDialogState();
}

class _TeamCardDialogState extends ConsumerState<_TeamCardDialog> {
  final boundary = GlobalKey();
  bool busy = false, showPoints = true;

  Future<Uint8List?> _capture() async {
    // 스프라이트가 다 그려진 뒤에 찍는다
    for (final s in ref.read(teamProvider)) {
      await precacheImage(NetworkImage(spriteUrl(s.sprite)), context).catchError((_) {});
    }
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final ro = boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (ro == null) return null;
    final image = await ro.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  Future<void> _run(Future<void> Function(Uint8List) action) async {
    setState(() => busy = true);
    try {
      final png = await _capture();
      if (png == null) throw StateError('capture');
      await action(png);
    } catch (_) {
      _toast(tr('이미지를 만들지 못했습니다'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _toast(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), action: action));
  }

  @override
  Widget build(BuildContext context) {
    final name = ref.read(teamProvider.notifier).activeName;
    return AlertDialog(
      title: const Text('팀 카드 이미지'),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
      content: SizedBox(
        width: 840,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: FittedBox(
              child: RepaintBoundary(
                key: boundary,
                child: SizedBox.fromSize(size: cardSize, child: TeamCard(showPoints: showPoints)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Checkbox(value: showPoints, onChanged: (v) => setState(() => showPoints = v ?? true)),
            const Text('능력 포인트 보이기'),
            const Spacer(),
            Text('1200×675 · 2배 해상도', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ]),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('닫기')),
        if (canCopyImage)
          OutlinedButton.icon(
            onPressed: busy
                ? null
                : () => _run((png) async {
                      final ok = await copyPng(png);
                      _toast(ok ? tr('이미지를 클립보드에 복사했습니다') : tr('클립보드에 복사하지 못했습니다'));
                    }),
            icon: const LabIcon(LabGlyph.copy, size: 18),
            label: const Text('이미지 복사'),
          ),
        FilledButton.icon(
          onPressed: busy
              ? null
              : () => _run((png) async {
                    final path = await savePng(png, name);
                    if (path == null) {
                      _toast(tr('저장하지 못했습니다'));
                    } else {
                      _toast(tr('저장했습니다: {}').replaceFirst('{}', path),
                          action: canCopyImage ? SnackBarAction(label: tr('폴더 열기'), onPressed: () => revealFile(path)) : null);
                    }
                  }),
          icon: busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const LabIcon(LabGlyph.download, size: 18),
          label: const Text('PNG 저장'),
        ),
      ],
    );
  }
}

/// 공유용 팀 카드 (고정 1200×675, 앱 테마와 무관한 고정 색).
class TeamCard extends ConsumerWidget {
  const TeamCard({super.key, this.showPoints = true});
  final bool showPoints;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final team = ref.watch(teamProvider);
    final name = ref.read(teamProvider.notifier).activeName;
    final fmt = ref.watch(formatProvider);
    final items = ref.watch(itemsProvider).valueOrNull ?? const <Json>[];
    final itemKo = {for (final i in items) i['name']: i['ko']};
    final natures = (ref.watch(infoProvider).valueOrNull?['natures'] ?? const {}) as Map;
    final now = DateTime.now();
    final date = '${now.year}.${now.month.toString().padLeft(2, '0')}.${now.day.toString().padLeft(2, '0')}';
    return DefaultTextStyle(
      style: const TextStyle(color: _ink, fontSize: 14, decoration: TextDecoration.none),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_bg1, _bg2]),
        ),
        padding: const EdgeInsets.fromLTRB(32, 26, 32, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Container(width: 6, height: 34, decoration: BoxDecoration(color: _accent, borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 14),
            Expanded(
              child: Text(name,
                  style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, color: _ink),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            Text('${fmt == 'Doubles' ? tr('더블배틀') : tr('싱글배틀')} · $date',
                style: const TextStyle(fontSize: 15, color: _muted)),
          ]),
          const SizedBox(height: 18),
          Expanded(
            child: GridView.count(
              crossAxisCount: 3,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: 371 / 260,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              children: [
                for (final s in team.take(6)) _Member(s, itemKo: itemKo, natures: natures, showPoints: showPoints),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(children: [
            const Text('VEXTRUM', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, letterSpacing: 3, color: _accent)),
            const SizedBox(width: 8),
            Text('Champions Meta Lab v$appVersion', style: const TextStyle(fontSize: 12, color: _muted)),
          ]),
        ]),
      ),
    );
  }
}

class _Member extends StatelessWidget {
  const _Member(this.slot, {required this.itemKo, required this.natures, required this.showPoints});
  final TeamSlot slot;
  final Map itemKo, natures;
  final bool showPoints;

  @override
  Widget build(BuildContext context) {
    final s = slot.set, d = slot.detail;
    final mega = ((d['megas'] ?? const []) as List).cast<Json>().where((m) => m['name'] == s['mega']).firstOrNull;
    final title = '${(mega ?? d)['ko'] ?? (mega ?? d)['name']}';
    final types = ((mega ?? d)['types'] as List).cast<String>();
    final learn = {for (final m in ((d['learnset'] ?? const []) as List).cast<Json>()) m['name']: m};
    final abilities = {for (final a in ((d['abilities'] ?? const []) as List).cast<Json>()) a['name']: a['ko']};
    final moves = ((s['moves'] ?? const []) as List).cast<String>();
    final item = s['item'] as String?;
    final ability = s['ability'] as String?;
    final nature = s['nature'] as String?;
    final pts = (s['points'] ?? const {}) as Map;
    final spread = [for (final k in statKeys) if (((pts[k] ?? 0) as num) > 0) '${_statShort[k]}${pts[k]}'].join(' ');
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: (typeColor[types.first] ?? _muted).withOpacity(.45), width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [(typeColor[types.first] ?? _muted).withOpacity(.35), Colors.transparent]),
            ),
            child: Center(child: Sprite(slot.sprite, size: 68)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: _ink),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Row(children: [
                for (final t in types)
                  Container(
                    margin: const EdgeInsets.only(right: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: typeColor[t], borderRadius: BorderRadius.circular(5)),
                    child: Text(tr(typeKo[t] ?? t),
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white)),
                  ),
              ]),
              const SizedBox(height: 5),
              _line('@', item == null ? '-' : '${itemKo[item] ?? item}'),
              _line('✦', ability == null ? '-' : '${abilities[ability] ?? ability}'),
            ]),
          ),
        ]),
        const SizedBox(height: 6),
        Text(
            [
              if (nature != null) '${(natures[nature] as Map?)?['ko'] ?? nature}',
              if (showPoints && spread.isNotEmpty) spread,
            ].join(' · '),
            style: const TextStyle(fontSize: 12.5, color: _muted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        const Spacer(),
        for (var r = 0; r < 2; r++)
          Padding(
            padding: EdgeInsets.only(top: r == 0 ? 0 : 5),
            child: Row(children: [
              for (var c = 0; c < 2; c++) ...[
                if (c == 1) const SizedBox(width: 5),
                Expanded(child: _move(r * 2 + c < moves.length ? moves[r * 2 + c] : null, learn)),
              ],
            ]),
          ),
      ]),
    );
  }

  Widget _line(String mark, String text) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(children: [
          SizedBox(width: 16, child: Text(mark, style: const TextStyle(fontSize: 12, color: _accent))),
          Expanded(
            child: Text(text,
                style: const TextStyle(fontSize: 13.5, color: _ink), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ]),
      );

  Widget _move(String? name, Map learn) {
    final m = name == null ? null : learn[name] as Json?;
    final type = m?['type'] as String?;
    final color = typeColor[type] ?? _muted;
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: name == null ? Colors.transparent : color.withOpacity(.22),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: name == null ? _muted.withOpacity(.25) : color.withOpacity(.6)),
      ),
      alignment: Alignment.centerLeft,
      child: Text(name == null ? '' : '${m?['ko'] ?? name}',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _ink),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
    );
  }
}
