import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'settings.dart';

typedef Json = Map<String, dynamic>;

String pokemonPath(String id, [String? season]) =>
    Uri(path: '/pokemon/$id', queryParameters: season == null ? null : {'season': season}).toString();

/// 기본 API 주소. `--dart-define=API_BASE=http://10.0.2.2:8000` 으로 바꿀 수 있다.
/// 웹에서 백엔드가 직접 앱을 서빙하는 경우(같은 출처)에는 그 주소를 그대로 쓴다.
/// 설정 화면에서 다른 주소를 넣으면 그쪽이 우선한다.
String get defaultApiBase {
  const fromEnv = String.fromEnvironment('API_BASE');
  if (fromEnv.isNotEmpty) return fromEnv;
  if (kIsWeb && (kReleaseMode || Uri.base.port == 8000)) return Uri.base.origin;
  return 'http://localhost:8000';
}

String? _apiOverride;
String get apiBase => _apiOverride ?? defaultApiBase;

final dio = Dio(BaseOptions(baseUrl: defaultApiBase, connectTimeout: const Duration(seconds: 10)));

/// 서버 주소와 응답 언어(X-Lang: 포켓몬·기술·도구 이름을 그 언어로 받는다)를 정한다.
void configureApi({String? base, required String lang}) {
  final b = base?.trim();
  _apiOverride = (b == null || b.isEmpty) ? null : b.replaceAll(RegExp(r'/+$'), '');
  dio.options.baseUrl = apiBase;
  dio.options.headers['X-Lang'] = lang;
}

String spriteUrl(String name) => '$apiBase/img/pokemon/${Uri.encodeComponent(name)}';
String itemUrl(String name) => '$apiBase/img/item/${Uri.encodeComponent(name)}';

/// 현재 포맷: Doubles(기본) / Singles
final formatProvider = StateProvider<String>((ref) => 'Doubles');

final infoProvider = FutureProvider<Json>((ref) async {
  ref.watch(apiContextProvider);
  return (await dio.get('/api/info')).data as Json;
});

final dataSyncProvider = FutureProvider<Json>((ref) async {
  ref.watch(apiContextProvider);
  var delay = const Duration(seconds: 30);
  Timer? timer;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  try {
    final res = await dio.get('/api/data/status',
        options: Options(receiveTimeout: const Duration(seconds: 6)));
    final status = res.data as Json;
    if (status['phase'] == 'checking' || status['dataVersion'] == null) {
      delay = const Duration(seconds: 4);
    }
    return status;
  } on DioException catch (error) {
    if (error.response?.statusCode == 404) {
      delay = const Duration(minutes: 5);
    }
    rethrow;
  } finally {
    if (!disposed) timer = Timer(delay, ref.invalidateSelf);
  }
});

final battleDataVersionProvider = StateProvider<String?>((ref) => null);

/// 발표된 다음 시즌 변경이 모두 적용되는 시각 (없으면 null)
final nextSeasonAtProvider = Provider<DateTime?>((ref) {
  final raw = ref.watch(dataSyncProvider.select((s) => s.valueOrNull?['nextSeasonAt'] as String?));
  return raw == null ? null : DateTime.tryParse(raw)?.toLocal();
});

/// 팀 자동 구성·계산기를 '다음 시즌 규칙'으로 돌릴지. 다음 시즌 정보가 없으면 무시된다.
final previewRulesSwitchProvider = StateProvider<bool>((ref) => false);
final previewRulesProvider = Provider<bool>(
    (ref) => ref.watch(previewRulesSwitchProvider) && ref.watch(nextSeasonAtProvider) != null);

final previewVersionProvider = Provider<String?>((ref) =>
    ref.watch(dataSyncProvider.select((s) => s.valueOrNull?['previewVersion'] as String?)));

/// GitHub 배포 목록의 최신 앱 버전 ({version, url, title} 또는 빈 값)
final latestAppProvider = FutureProvider<Json>((ref) async {
  ref.watch(apiContextProvider);
  try {
    return (await dio.get('/api/app/latest')).data as Json;
  } catch (_) {
    return const {};
  }
});

/// a 가 b 보다 새 버전인가 (1.22.0 형식)
bool newerVersion(String? a, String b) {
  if (a == null) return false;
  List<int> parts(String v) => v.split('.').map((x) => int.tryParse(x) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}

void invalidateBattleData(WidgetRef ref) {
  ref.invalidate(infoProvider);
  ref.invalidate(seasonMetaProvider);
  ref.invalidate(seasonDetailProvider);
  ref.invalidate(pokemonListProvider);
  ref.invalidate(itemsProvider);
  ref.invalidate(pokemonDetailProvider);
  ref.invalidate(labProvider);
  ref.invalidate(jokersProvider);
  ref.invalidate(partiesProvider);
  ref.invalidate(simulatedPartiesProvider);
}

final metaSeasonProvider = StateProvider<String?>((ref) => null);

final seasonMetaProvider = FutureProvider.family<Json, String?>((ref, season) async {
  ref.watch(apiContextProvider);
  final fmt = ref.watch(formatProvider);
  return (await dio.get('/api/meta',
          queryParameters: {'format': fmt, 'top': 300, if (season != null) 'season': season}))
      .data as Json;
});

final metaProvider = seasonMetaProvider(null);

final pokemonListProvider = FutureProvider<List<Json>>((ref) async {
  ref.watch(apiContextProvider);
  ref.watch(battleDataVersionProvider); // 새 레귤레이션 포켓몬이 들어오면 다시 받는다
  return ((await dio.get('/api/pokemon')).data as List).cast<Json>();
});

final eligiblePokemonProvider = FutureProvider<List<Json>>((ref) async {
  final pokemon = await ref.watch(pokemonListProvider.future);
  return pokemon.where((p) => p['eligible'] != false).toList();
});

final previewPokemonListProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  ref.watch(apiContextProvider);
  ref.watch(battleDataVersionProvider);
  ref.watch(previewVersionProvider);
  return ((await dio.get('/api/pokemon', queryParameters: {'preview': true})).data as List).cast<Json>();
});

final itemsProvider = FutureProvider<List<Json>>((ref) async {
  ref.watch(apiContextProvider);
  return ((await dio.get('/api/items')).data as List).cast<Json>();
});

final pokemonDetailProvider = FutureProvider.family<Json, String>((ref, id) async {
  ref.watch(apiContextProvider);
  final fmt = ref.watch(formatProvider);
  return (await dio.get('/api/pokemon/$id', queryParameters: {'format': fmt})).data as Json;
});

final seasonDetailProvider = FutureProvider.autoDispose.family<Json, (String, String)>((ref, key) async {
  ref.watch(apiContextProvider);
  final fmt = ref.watch(formatProvider);
  return (await dio.get('/api/pokemon/${key.$1}', queryParameters: {'format': fmt, 'season': key.$2})).data as Json;
});

final partiesProvider = FutureProvider<Json>((ref) async {
  ref.watch(apiContextProvider);
  final fmt = ref.watch(formatProvider);
  return (await dio.get('/api/parties', queryParameters: {'format': fmt})).data as Json;
});

final simulatedPartiesProvider = FutureProvider<Json>((ref) async {
  ref.watch(apiContextProvider);
  final format = ref.watch(formatProvider);
  return (await dio.get('/api/parties/simulated', queryParameters: {'format': format})).data as Json;
});

class JokerFilter {
  final int minRank;
  final int topN;
  final String? role;
  final String? type;
  const JokerFilter({this.minRank = 50, this.topN = 20, this.role, this.type});
  JokerFilter copyWith({int? minRank, int? topN, String? Function()? role, String? Function()? type}) => JokerFilter(
      minRank: minRank ?? this.minRank,
      topN: topN ?? this.topN,
      role: role != null ? role() : this.role,
      type: type != null ? type() : this.type);
  @override
  bool operator ==(Object other) =>
      other is JokerFilter && other.minRank == minRank && other.topN == topN && other.role == role && other.type == type;
  @override
  int get hashCode => Object.hash(minRank, topN, role, type);
}

final jokerFilterProvider = StateProvider<JokerFilter>((ref) => const JokerFilter());

final jokersProvider = FutureProvider<Json>((ref) async {
  ref.watch(apiContextProvider);
  final fmt = ref.watch(formatProvider);
  final f = ref.watch(jokerFilterProvider);
  return (await dio.get('/api/jokers', queryParameters: {
    'format': fmt,
    'minRank': f.minRank,
    'topN': f.topN,
    if (f.role != null) 'role': f.role,
    if (f.type != null) 'type': f.type,
  }))
      .data as Json;
});

Future<Json> fetchDetail(String id, String fmt) async =>
    (await dio.get('/api/pokemon/$id', queryParameters: {'format': fmt})).data as Json;

/// 연구실: (포켓몬 id, 세트 JSON 문자열, 기준 메타 수) → 상성표·파트너·운용법
final labProvider = FutureProvider.family<Json, (String, String, int)>((ref, k) async {
  ref.watch(apiContextProvider);
  final fmt = ref.watch(formatProvider);
  return (await dio.post('/api/lab', data: {'format': fmt, 'id': k.$1, 'set': jsonDecode(k.$2), 'topN': k.$3})).data
      as Json;
});

Future<Json> fetchDuel(String fmt, Json me, Json foe) async =>
    (await dio.post('/api/duel', data: {'format': fmt, 'me': me, 'foe': foe})).data as Json;
