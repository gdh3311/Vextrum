import 'dart:async';

import 'package:flutter/material.dart' hide Text, Tooltip;
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'backend_launcher.dart';

import 'lab_icons.dart';
import 'settings.dart';
import 'widgets.dart';
import 'i18n.dart';

const _seenKey = 'last_read_app_update';

Timer? _autoUpdateTimer;

/// 자동 업데이트: 배포판에서 새 버전이 나오면 알림 없이 바뀐 파일을 받아 둔다 (시작 20초 뒤, 그 뒤 6시간마다).
/// 받아 둔 업데이트는 앱을 닫을 때 [applyUpdateOnExit] 가 적용한다. 설정에서 끌 수 있다.
void startAutoUpdate() {
  _autoUpdateTimer?.cancel();
  Timer(const Duration(seconds: 20), _autoUpdateTick);
  _autoUpdateTimer = Timer.periodic(const Duration(hours: 6), (_) => _autoUpdateTick());
}

Future<void> _autoUpdateTick() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('autoUpdate') ?? true)) return;
    final latest = (await dio.get('/api/app/latest')).data as Json;
    final version = latest['version'] as String?;
    if (latest['inApp'] != true || !newerVersion(version, appVersion)) return;
    final s = (await dio.get('/api/app/update')).data as Json;
    final phase = s['phase'] as String? ?? 'idle';
    if (phase == 'idle' || phase == 'error' || (phase == 'ready' && s['version'] != version)) {
      await dio.post('/api/app/update/download');
    }
  } catch (_) {}
}

/// 앱을 닫을 때: 받아 둔 새 버전이 있으면 적용 스크립트를 띄운다. 스크립트는 앱이 완전히 꺼진 뒤 파일을 바꾸고,
/// 앱을 다시 켜지는 않는다 (다음에 켜면 새 버전).
Future<void> applyUpdateOnExit() async {
  final quick = Options(sendTimeout: const Duration(seconds: 2), receiveTimeout: const Duration(seconds: 3));
  try {
    final s = (await dio.get('/api/app/update', options: quick)).data as Json;
    if (s['phase'] != 'ready' || !newerVersion(s['version'] as String?, appVersion)) return;
    // 백엔드가 스크립트를 직접 띄운다 (앱이 detached 로 띄우면 PowerShell 이 콘솔이 없어 아무것도 하지 않는다)
    await dio.post('/api/app/update/apply',
        queryParameters: {'restart': false, 'launch': true},
        options: quick.copyWith(receiveTimeout: const Duration(seconds: 20)));
  } catch (_) {}
}

const _releases = [
  (
    version: appVersion,
    date: '2026.12.30',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '메가 특성 9종 모의전 반영',
        detail: '메가싸리용·히드런·장크로다일·화염레오·저리더프·팬텀·할비롱·우츠보트·다부니의 특성이 가상 배틀에서 작동합니다. 메가팬텀의 그림자밟기에 걸리면 직접 교체할 수 없습니다. 타입을 바꾸는 특성은 상성 표시도 바뀐 타입을 따릅니다.',
      ),
      (
        glyph: LabGlyph.shield,
        title: '시즌·규정 자동 반영 강화',
        detail: '공식 도구 목록과 도구 중복 규칙을 팀 구성·추천·검사에 적용하고, 새로 참가한 포켓몬을 자동 구성 후보에 유지합니다. 규칙이나 데이터가 바뀌면 이전 추천은 숨깁니다.',
      ),
      (
        glyph: LabGlyph.star,
        title: '대회 강세 포켓몬',
        detail: '랭크배틀보다 대회에서 많이 쓰이는 포켓몬을 대회 화면에 표시합니다. 대회 날짜 오류를 고치고, 대회 규정은 개최 시점의 공식 공지로 분류합니다.',
      ),
    ],
  ),
  (
    version: '1.38.0',
    date: '2026.12.05',
    entries: [
      (
        glyph: LabGlyph.note,
        title: '업데이트 적용 고침',
        detail: '「다시 시작해 적용」과 앱을 닫을 때 적용이 실제로는 파일을 바꾸지 못하던 문제를 고쳤습니다. 1.36·1.37 에서는 앱 안 업데이트가 끝나지 않으니, 이번 한 번만 다운로드 페이지에서 전체 파일을 받아 설치해 주세요. 그 뒤로는 자동 업데이트가 제대로 적용됩니다.',
      ),
    ],
  ),
  (
    version: '1.37.0',
    date: '2026.12.04',
    entries: [
      (
        glyph: LabGlyph.note,
        title: '자동 업데이트',
        detail: '이제 새 버전이 나오면 알림 없이 뒤에서 바뀐 파일만 받아 두었다가, 앱을 닫을 때 적용합니다. 다음에 켜면 새 버전입니다. 설정의 「자동 업데이트」에서 끌 수 있고, 업데이트 창에서 바로 다시 시작해 적용할 수도 있습니다.',
      ),
    ],
  ),
  (
    version: '1.36.0',
    date: '2026.12.04',
    entries: [
      (
        glyph: LabGlyph.star,
        title: '대회 팀 유형 보기',
        detail: '대회 팀 화면이 「팀 유형」으로 열립니다. 핵심 포켓몬 4마리 이상이 겹치는 대회 팀끼리 묶어 유형마다 핵심 포켓몬·바뀌는 자리·날씨/트릭룸/순풍 태그와 팀 수·우승·4강·최고 순위를 보여 주고, 눌러서 그 유형의 실제 대회 팀과 세트를 봅니다. 위의 전환 버튼으로 대회별 팀 목록과 시뮬레이션 순위로 바꿔 볼 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.35.0',
    date: '2026.12.04',
    entries: [
      (
        glyph: LabGlyph.team,
        title: '시뮬레이션 대회 팀 세트 보기',
        detail: '시뮬레이션 최강 대회 팀과 결승 리그의 팀 줄을 누르면 대회 팀 목록처럼 6마리의 도구·특성·성격·능력 포인트·기술을 펼쳐 봅니다. 시뮬레이션에 실제로 쓴 세트 기준이며, 저장 버튼으로 바로 팀 빌더에 새 팀으로 넣을 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.34.0',
    date: '2026.12.03',
    entries: [
      (
        glyph: LabGlyph.star,
        title: '대회 팀 시뮬레이션 순위',
        detail: '대회 팀 화면에서 대회 팀마다 메타 파티와 대회 강호를 상대로 모의전을 돌리고, 상위 8팀은 결승 리그로 서로 20판씩 더 붙여 1위를 가립니다. 상대 전적표와 1위 확정 여부를 보여 주며, 공개되지 않은 능력 포인트와 시뮬레이터가 아직 못 쓰는 기술은 대표 세트로 바꿔 계산합니다.',
      ),
      (
        glyph: LabGlyph.team,
        title: '팀 자동 구성에 대회 팀 자료',
        detail: '고급 설정의 「대회 팀 자료」에서 「참고」는 대회 팀에서 함께 자주 쓰인 조합에 점수를 더하고, 「출발점」은 시뮬레이션 승률이 높은 대회 팀에서 출발해 고쳐 나갑니다. 새 레귤레이션 대회가 적을 때는 지금도 쓸 수 있는 전 레귤레이션 팀을 낮은 비중으로 씁니다.',
      ),
    ],
  ),
  (
    version: '1.33.0',
    date: '2026.12.03',
    entries: [
      (
        glyph: LabGlyph.star,
        title: '대회 팀 아카이브',
        detail: '새 「대회 팀」 화면에서 최근 45일 동안 열린 48명 이상 온라인 대회(Limitless)의 상위 8팀을 봅니다. 상위 8팀 채용 순위의 포켓몬을 누르면 그 포켓몬이 있는 팀만 남고, 팀을 펼쳐 도구·특성·성격·기술을 본 뒤 바로 새 팀으로 저장할 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.32.0',
    date: '2026.12.03',
    entries: [
      (
        glyph: LabGlyph.download,
        title: '팀 카드 이미지',
        detail: '팀 관리 메뉴(⋯)의 「팀 카드 이미지」로 여섯 마리의 도구·특성·성격·능력 포인트·기술을 한 장으로 만들어 PNG로 저장하거나, 윈도우에서는 클립보드에 복사해 디스코드·카톡에 바로 붙여 넣을 수 있습니다.',
      ),
      (
        glyph: LabGlyph.team,
        title: '팀이 많을 때 옆으로 넘기기',
        detail: '팀 목록이 화면을 넘치면 마우스 휠·끌기·양옆 화살표로 넘길 수 있고, 고른 팀은 늘 보이는 곳으로 옮겨집니다.',
      ),
    ],
  ),
  (
    version: '1.31.0',
    date: '2026.12.03',
    entries: [
      (
        glyph: LabGlyph.meta,
        title: '티어표와 대응 수단 점검',
        detail: '메타 화면에서 순위표와 S~D 티어표를 바꿔 볼 수 있습니다. 티어는 사용 순위와 지난 시즌 상위 100위 랭커 파티 채용 비율로 나눕니다. 팀 요약에는 트릭룸·순풍·랭크업·유도·속이다·날씨·위협마다 내 팀에서 누가 어떻게 맞서는지와 메타에서 얼마나 쓰이는지를 보여 줍니다.',
      ),
      (
        glyph: LabGlyph.shield,
        title: '포인트 역산 · 스피드 퀴즈 · 비선호 전략',
        detail: '배틀 계산기의 기술마다 「포인트 역산」으로 이 공격을 버티는 데 필요한 HP·방어 포인트와 확정으로 쓰러뜨리는 데 필요한 공격 포인트를 찾고 바로 적용합니다. 타입 상성표에 메타 포켓몬끼리 누가 더 빠른지 맞히는 퀴즈를 더했고, 팀 자동 구성에서 피하고 싶은 전략(순풍·트릭룸·날씨 등)을 고를 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.30.0',
    date: '2026.12.03',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '이번 시즌 새로 나온 것과 예상 쓰임새',
        detail: '메타 화면의 공식 시즌 카드에서 M-D에 새로 나온 포켓몬 26종·메가진화 4종·도구 22종을 한눈에 봅니다. 포켓몬마다 순위·형(물리·특수 어태커, 서포터 등)과 예상 세트를, 도구마다 쓰임새와 이미 쓰는 포켓몬(채용률) 또는 어울리는 포켓몬을 보여 줍니다. 공식 도구 목록을 읽어 새 도구도 팀에 고를 수 있습니다.',
      ),
      (
        glyph: LabGlyph.meta,
        title: '포켓몬 상세: 형·종족값·배울 수 있는 기술',
        detail: '메타 랭킹 행을 펼치면 어떤 형인지, 종족값, 특성·메가진화, 배울 수 있는 기술(물리·특수·변화별, 위력순)이 먼저 나옵니다. 새 포켓몬은 팀 자동 구성에서 도구·메가스톤까지 시험하고, 버치·복슝·복분·배리열매도 배틀에 반영했습니다.',
      ),
    ],
  ),
  (
    version: '1.29.0',
    date: '2026.12.02',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: 'M-D 새 포켓몬 자동 반영',
        detail: '레귤레이션 M-D 참가 목록에 새로 들어온 26종(라티아스·라티오스·히드런·레지 시리즈 등)과 새 메가진화를 공개 도감 데이터로 바로 쓸 수 있게 했습니다. 유대변화 개굴닌자를 알아보고, 유대변화 효과(처음 쓰러뜨리면 공격·특공·스피드 +1)도 배틀에 넣었습니다.',
      ),
      (
        glyph: LabGlyph.search,
        title: '메타 목록에서 모든 포켓몬 찾기',
        detail: '메타 랭킹 목록 끝에 아직 순위가 없는 참가 가능 포켓몬도 함께 보여, 검색·타입 필터로 찾을 수 있습니다. 이번에 새로 들어온 포켓몬은 NEW로 표시되고 「새로 추가」 칩으로 모아 볼 수 있습니다. 다음 시즌 메뉴는 발표된 변경이 있을 때만 보입니다.',
      ),
    ],
  ),
  (
    version: '1.28.0',
    date: '2026.12.02',
    entries: [
      (
        glyph: LabGlyph.archive,
        title: '랭커 파티 자동 반영',
        detail: '시즌 최종 순위 상위 파티를 자동으로 받아 옵니다. 새 시즌 글이 올라오면 그 시즌 상위 26팀과 직전 시즌 상위 4팀으로 랭커 목록이 바뀌고, 파티 탐색·팀 자동 구성·랭커 연습 경기가 새 랭커 기준으로 다시 계산됩니다.',
      ),
      (
        glyph: LabGlyph.star,
        title: '포켓몬 타입 맞히기',
        detail: '타입 상성표에 포켓몬 타입 맞히기 게임을 더했습니다. 실루엣 모드와 타입 개수 힌트가 있고, 메타 상위 80마리 또는 전체에서 문제를 냅니다. 상성표의 위쪽 타입 칸과 아래 칸이 어긋나던 것도 고쳤습니다.',
      ),
    ],
  ),
  (
    version: '1.27.0',
    date: '2026.12.02',
    entries: [
      (
        glyph: LabGlyph.shield,
        title: '타입 상성표',
        detail: '배틀 준비에 타입 상성표를 추가했습니다. 18×18 표에서 칸을 짚으면 줄·열이 함께 밝아지며 상성을 읽어 주고, 방어 타입을 2개까지 골라 4배·2배·반감·무효를 바로 봅니다. 내 팀 포켓몬을 누르면 그 타입이 들어가고, 연속 정답에 도전하는 상성 퀴즈도 있습니다.',
      ),
      (
        glyph: LabGlyph.info,
        title: '시즌 표기 바로잡기',
        detail: '원본이 진행 중인 시즌을 Current로만 줄 때, 수집 시각이 속한 공식 시즌으로 이름을 붙입니다. 시즌 M9가 열린 직후 순위·채용률이 M7이 아니라 M8 마지막 날 표본이라는 것을 정확히 보여 주고, 원본이 M9 데이터를 올리면 자동으로 바뀝니다.',
      ),
    ],
  ),
  (
    version: '1.26.0',
    date: '2026.11.30',
    entries: [
      (
        glyph: LabGlyph.team,
        title: '팀 요약과 경고 등급',
        detail: '팀 빌더 카드 아래에 팀 요약을 늘 보여 줍니다. 물리·특수 공격수, 스피드 컨트롤, 위협, 속이다, 선공기, 유도를 몇 마리가 맡는지와 충분·부족·중복을 표시하고, 꼭 확인할 문제를 바로 아래에 올립니다. 약점 진단은 꼭 확인·주의·참고로 나눴고, 스피드 컨트롤이 없으면 주의로 올립니다. 카드의 스피드는 실전 능력치이며 메가진화 후 기준과 구애스카프 적용 값을 함께 보여 주고, 역할은 중요한 3개만 표시합니다.',
      ),
    ],
  ),
  (
    version: '1.25.0',
    date: '2026.11.29',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '팀 자동 구성 편의·속도 개선',
        detail: '만드는 중에 다른 화면에 다녀와도 작업이 이어지고, 고른 조건과 결과가 그대로 남습니다. 같은 조건으로 다시 만들면 저장된 결과를 바로 보여 주고, 그만 보기를 누르면 계산도 멈춰 다음 팀 구성이 느려지지 않습니다. 평가 깊이마다 걸리는 시간을 보여 주고, 추천 팀을 한눈에 비교하는 줄을 추가했습니다. 추천 팀끼리 같은 코어가 반복되지 않도록 성적이 비슷하면 더 다른 팀을 고릅니다.',
      ),
    ],
  ),
  (
    version: '1.24.2',
    date: '2026.11.29',
    entries: [
      (
        glyph: LabGlyph.check,
        title: '테스터 피드백 반영',
        detail: '상대 빠른 입력에서 빠르게 치고 Enter를 누르면 엉뚱한 포켓몬이 들어가던 문제, 화면을 바꿀 때 글자가 겹쳐 보이던 문제를 고쳤습니다. 빈 팀 화면에 Showdown 텍스트 가져오기, 멤버만 공개된 랭커 파티를 대표 세트로 팀 만들기, 위협도 표의 대응 포켓몬 이름, 낮은 창의 메뉴 스크롤 막대를 추가했습니다.',
      ),
    ],
  ),
  (
    version: '1.24.1',
    date: '2026.11.28',
    entries: [
      (
        glyph: LabGlyph.team,
        title: '팀 자동 구성 추가 점검',
        detail: '트릭룸 시동만 여러 마리인 팀을 만들지 않고, 구애 도구에 드래곤테일 같은 느린 기술을 넣지 않습니다. 모의전에서 변환자재·리베로가 나올 때마다 한 번만 타입을 바꾸도록 고쳐 특정 포켓몬이 과대평가되던 문제를 줄였습니다. 포켓몬별 요약에 잘 잡는 상대를 이름과 함께 보여 줍니다.',
      ),
    ],
  ),
  (
    version: '1.24.0',
    date: '2026.11.28',
    entries: [
      (
        glyph: LabGlyph.team,
        title: '팀 자동 구성 개선',
        detail: '서로 날씨를 덮어쓰거나, 팀 날씨에서 약해지는 공격수를 넣거나, 트릭룸 팀에 빠른 포켓몬을 넣는 조합을 더 이상 만들지 않습니다. 포켓몬마다 뽑은 이유와 도구·특성·성격·기술을 고른 이유를 보여 주고, 결과 화면을 정리했습니다.',
      ),
      (
        glyph: LabGlyph.archive,
        title: '앱 안에서 업데이트',
        detail: '새 버전이 나오면 업데이트 내역 창에서 [업데이트]를 누르면 바뀐 파일만 받아 적용하고 앱을 다시 켭니다. 압축을 새로 받아 풀 필요가 없고, 연구 기록·받은 데이터는 그대로 남습니다.',
      ),
    ],
  ),
  (
    version: '1.23.0',
    date: '2026.11.27',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '다음 시즌 미리보기',
        detail: '다음 레귤레이션·밸런스 조정이 발표되면 시즌 시작 전에 바뀌는 것, 영향받는 메타 포켓몬, 새 포켓몬의 상성, 내 팀 영향을 보여 줍니다. 팀 자동 구성과 배틀 계산기도 다음 시즌 규칙으로 미리 돌려 볼 수 있습니다.',
      ),
      (
        glyph: LabGlyph.note,
        title: '새 버전 알림',
        detail: '새 앱 버전이 배포되면 업데이트 버튼에 표시되고, 업데이트 내역 창에서 다운로드 페이지 링크를 볼 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.22.0',
    date: '2026.11.27',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '시즌·규정·밸런스 자동 반영',
        detail: '앱이 켜져 있는 동안 배틀 데이터는 6시간마다, 공식 공지는 10분마다 확인합니다. 새 레귤레이션의 참가 포켓몬·메가진화와 밸런스 조정(명중률·풀죽음 확률·습득 기술·특성)이 적용 시각부터 팀 자동 구성·계산기·가상 배틀에 반영됩니다. 사람이 확인해야 할 때만 설정에 알림이 뜹니다.',
      ),
      (
        glyph: LabGlyph.team,
        title: '새 포켓몬 임시 데이터',
        detail: '레귤레이션 M-D에서 새로 참가하는 히드런·어써러셔·싸리용과 메가진화를, 랭킹 원본에 올라오기 전에도 공개 도감 기준 임시 데이터로 쓸 수 있습니다.',
      ),
      (
        glyph: LabGlyph.stack,
        title: '메뉴 정리와 배틀 계산기',
        detail: '메뉴를 메타 분석·팀 만들기·배틀 준비·시뮬레이션 네 묶음으로 정리했습니다. 스피드 비교와 데미지 계산은 배틀 계산기 한 곳에서 오가고, 열자마자 계산되며, 내 팀·메타 상위 포켓몬을 한 번에 넣을 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.21.0',
    date: '2026.11.18',
    entries: [
      (
        glyph: LabGlyph.shield,
        title: '데미지 계산',
        detail: '공격 측 기술 4개가 상대에게 주는 데미지 범위와 확정·난수 몇 타인지 계산합니다. 날씨, 급소, 도우미, 벽, 랭크, 남은 HP를 바꿔 볼 수 있습니다.',
      ),
      (
        glyph: LabGlyph.bolt,
        title: '스피드 비교',
        detail: '스피드 티어에서 두 포켓몬의 실제 스피드를 포인트·성격·구애스카프·순풍·마비·랭크까지 넣어 비교합니다.',
      ),
      (
        glyph: LabGlyph.team,
        title: '세트 편집 개선',
        detail: '성격을 챔피언스처럼 올라가는 능력과 내려가는 능력 표에서 고르고, 능력 포인트 옆에 종족값을 보여 줍니다. 도구에 마우스를 올리면 설명이 나옵니다.',
      ),
    ],
  ),
  (
    version: '1.20.1',
    date: '2026.11.18',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '도구·기술까지 보는 팀 모델 실험',
        detail: '팀 모델이 포켓몬별 도구·기술·특성 차이까지 학습할 수 있게 했습니다. 보류 상대 검증에서 승률 차이가 확인되지 않아 기본 팀 자동 구성은 1.20.0과 같게 두었습니다.',
      ),
    ],
  ),
  (
    version: '1.20.0',
    date: '2026.11.18',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '실제 전투 결과로 배운 팀 구성',
        detail: '자동 연구에 쌓인 6만여 팀의 전적으로 포켓몬별 강도와 함께 쓸 때의 시너지를 학습했습니다. 팀 자동 구성이 이 모델로 후보를 고르고, 보류 상대 검증에서 이전 엔진보다 승률이 올랐고 팀도 더 다양해졌습니다.',
      ),
    ],
  ),
  (
    version: '1.19.1',
    date: '2026.11.16',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '백그라운드 자동 연구 켜기·끄기',
        detail: '자동 연구는 기본으로 꺼져 있습니다. 설정과 자동 연구 화면에서 바꿀 수 있고, 끄면 진행 중인 계산을 중단합니다.',
      ),
      (
        glyph: LabGlyph.team,
        title: '팀 워크스페이스 편집 패널 개선',
        detail: '팀 이름과 포켓몬별 도구를 읽기 쉽게 배치했습니다. 세트 편집 버튼과 관리 메뉴에서 팀을 수정할 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.19.0',
    date: '2026.11.14',
    entries: [
      (
        glyph: LabGlyph.note,
        title: '경기 전 예측과 실전 기록 비교',
        detail: '상대 6마리를 입력해 예측을 저장하고, 경기 뒤 실제 선출·첫 턴 선택·결과와 비교합니다.',
      ),
      (
        glyph: LabGlyph.versus,
        title: '상대별 선출과 첫 턴 비교',
        detail: '같은 상대 가설에서 추천 선출과 대안을 비교하고 CPU의 첫 턴 선택과 전술 활용을 확인합니다. 봉인과 사슬묶기도 배틀에 반영했습니다.',
      ),
    ],
  ),
  (
    version: '1.18.0',
    date: '2026.11.14',
    entries: [
      (
        glyph: LabGlyph.versus,
        title: '공개 정보로 판단하는 배틀 CPU',
        detail: '마스터볼 이상에서 양쪽 CPU가 같은 판단 엔진으로 공격·방어·교체를 비교합니다. 모의전에서 쓴 선출과 상대 성향을 연습에 가져옵니다.',
      ),
    ],
  ),
  (
    version: '1.17.0',
    date: '2026.11.14',
    entries: [
      (
        glyph: LabGlyph.versus,
        title: '전략 실행 기록과 패배 매치 연습',
        detail: '자동 구성에서 핵심 선출, 전략 발동, 효과 활용을 확인하고 같은 상대와 선출로 다시 연습합니다.',
      ),
    ],
  ),
  (
    version: '1.16.0',
    date: '2026.11.14',
    entries: [
      (
        glyph: LabGlyph.stack,
        title: '팀 워크스페이스',
        detail: '팀을 고치면 규칙·전략·속도·약점·메타 위협 분석이 바로 바뀝니다. 되돌리기, 포켓몬·항목 잠금, 한 자리 교체 추천과 그 이유, 상대 포켓몬·상대 팀 대응, 모의전 실험과 실전 기록 분석을 한 화면에서 이어서 할 수 있습니다.',
      ),
      (
        glyph: LabGlyph.check,
        title: '추천은 모의전으로 확인',
        detail: '교체 후보는 정적 지표로 찾고, 같은 상대·같은 난수의 모의전과 별도 상대군 재검증으로 개선·악화·결론 보류를 판정합니다. 팀을 고치면 이전 결과에는 이전 버전 표시가 붙습니다.',
      ),
    ],
  ),
  (
    version: '1.15.0',
    date: '2026.11.13',
    entries: [
      (
        glyph: LabGlyph.book,
        title: '보류 상대 검증과 메가진화 선택',
        detail: '자동 구성 후보를 보류 상대 코어로 평가하고, 직접 배틀에서는 메가진화할 포켓몬과 턴을 선택할 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.14.0',
    date: '2026.11.13',
    entries: [
      (
        glyph: LabGlyph.book,
        title: '선출과 모의전을 연결한 전략 가이드',
        detail: '현재 선출의 기술과 특성으로 대응을 안내합니다. 상대 전략별 선출, 실제 첫 턴 행동과 전적을 보고 같은 상대와 연습할 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.13.0',
    date: '2026.11.13',
    entries: [
      (
        glyph: LabGlyph.swap,
        title: '팀과 선출을 처음부터 함께 탐색',
        detail: '좋은 6마리가 나쁜 선출 때문에 탈락하지 않도록, 탐색 중간에도 선출을 먼저 바꿔 보고 그 계획을 깔고 멤버 교체를 비교합니다. 자동 연구도 이제 팀과 선출 계획을 한 묶음으로 기록합니다.',
      ),
      (
        glyph: LabGlyph.note,
        title: '상대 전략을 확률로 읽기',
        detail: '미리보기 6마리를 순풍·트릭룸 중 하나로 단정하지 않고, 랭커 채용률로 각 전략의 가능성을 계산합니다. 애매하면 두 전략을 함께 대비하는 선출을 따로 검증합니다.',
      ),
      (
        glyph: LabGlyph.spark,
        title: '독창성 다섯 갈래와 데이터 경고',
        detail: '종 구성·세트·운영·새 조합·실전성을 따로 보여 주고, 무엇을 바꿨을 때 나아졌는지(선출·세트·멤버)를 나눠 적습니다. 순위 표본이 공식 시즌보다 오래되면 경고하고, 표본 중 이전 시즌의 랭커 팀은 덜 반영합니다.',
      ),
    ],
  ),
  (
    version: '1.12.0',
    date: '2026.11.13',
    entries: [
      (
        glyph: LabGlyph.swap,
        title: '선출까지 함께 최적화',
        detail: '같은 6마리라도 상대 전략(미리보기로 추정)마다 선봉 2·후발 2를 직접 바꿔 보고, 새 상대군에서도 확실히 나아진 선출만 계획으로 채택합니다. 팀을 고치기 전에 선출 문제인지 먼저 가립니다.',
      ),
      (
        glyph: LabGlyph.controller,
        title: '플레이 스타일이 다른 CPU',
        detail: '같은 랭크에서도 공격형·수비형·전개형·피벗형·카운터형 CPU가 서로 다른 판단을 합니다. 마스터볼 리그는 여러 스타일과, 스트레스 리그는 승리 조건을 노리는 카운터형과 싸웁니다.',
      ),
    ],
  ),
  (
    version: '1.11.0',
    date: '2026.11.13',
    entries: [
      (
        glyph: LabGlyph.ball,
        title: '랭크별 리그로 검증하는 팀',
        detail: '추천 팀을 몬스터볼·하이퍼볼·마스터볼·챔피언 CPU와 각각 싸워 보고, 가장 약한 상대 전략만 모은 스트레스 리그까지 결과와 95% 범위로 보여 줍니다. 챔피언 리그에서 무너지는 팀은 경고합니다. CPU는 이제 상대의 숨겨진 도구·능력 포인트를 모른 채 판단합니다.',
      ),
      (
        glyph: LabGlyph.note,
        title: '선출 계획과 실제 패배 원인',
        detail: '상대 전략마다 실제 모의전에서 가장 많이 쓴 선봉 2·후발 2와 첫 턴 행동, 그 전적을 보여 줍니다. 진 판은 선제기·광역기·행동 전 기절·트릭룸 대응 실패처럼 배틀에서 실제로 일어난 일로 원인을 적습니다.',
      ),
    ],
  ),
  (
    version: '1.10.0',
    date: '2026.11.13',
    entries: [
      (
        glyph: LabGlyph.book,
        title: '전략부터 짜는 팀 자동 구성 V2',
        detail: '비+순풍, 트릭룸+사이코필드 같은 주·보조 전략 조합부터 초안을 만들고, 결과를 공격형·안정형·변칙형처럼 서로 다른 전략 가족으로 고릅니다. 팀마다 주 승리 조건과 막혔을 때의 계획, 다른 CPU 상대 성적, 쓸 만한 선봉 수, 자주 지는 이유를 보여 줍니다.',
      ),
      (
        glyph: LabGlyph.shield,
        title: '규칙 검증과 데이터 출처',
        detail: '날따름·사이코필드·와이드가드·방음·틀깨기 등 핵심 규칙을 테스트로 고정하고, 방음과 선출 정보(상대의 실제 세트를 미리 보던 문제)를 고쳤습니다. 공식 시즌·레귤레이션과 데이터의 시즌 표기를 따로 보여 줍니다.',
      ),
    ],
  ),
  (
    version: '1.9.0',
    date: '2026.11.12',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '계속 연구하는 자동 연구',
        detail: '앱 서버가 켜져 있는 동안 팀을 계속 새로 만들고, 한 마리씩 바꾸고, 서로 섞어 매번 새로운 상대와 싸워 봅니다. 성적과 함께 쓴 포켓몬의 시너지가 쌓여 오래 연구할수록 강하고 다양한 팀이 남고, 팀 자동 구성도 여기서 찾은 팀에서 출발합니다. 자동 연구 화면에서 진행 상황과 발견한 팀, 배운 조합을 볼 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.8.0',
    date: '2026.11.12',
    entries: [
      (
        glyph: LabGlyph.swap,
        title: '모의전으로 파티 멤버 교체',
        detail: '패배한 상대와 전략을 보고 포켓몬을 한두 마리 바꿉니다. 새 상대군에서도 개선된 조합을 남기고, 결과에서 교체 전후 전적을 볼 수 있습니다.',
      ),
      (
        glyph: LabGlyph.star,
        title: '나만의 팀을 만드는 팀 개성',
        detail: '메타 중심·균형·독창적 중에서 고릅니다. 균형은 랭커 파티와 최대 3마리, 독창적은 2마리까지만 겹치게 하고 그 안에서 승률이 가장 높은 팀을 찾습니다. 후보를 여러 에이스에서 훨씬 많이 만든 뒤 짧은 모의전부터 단계적으로 걸러, 다양하면서도 강한 팀이 남습니다.',
      ),
      (
        glyph: LabGlyph.ball,
        title: '실전처럼 메가진화를 쓰는 CPU',
        detail: '가상 배틀의 상대 파티는 거의 항상 메가진화 포켓몬을 넣고 선출에도 데려옵니다. 도구도 실전 채용대로 지닙니다.',
      ),
    ],
  ),
  (
    version: '1.7.1',
    date: '2026.11.12',
    entries: [
      (
        glyph: LabGlyph.controller,
        title: '팀 자동 구성 진행 화면',
        detail: '기다리는 동안 단계별 장면이 바뀝니다. 랭커 노트를 훔쳐보고, 후보를 면접 보고, 모의전에서 맞붙고, 세트를 하나씩 바꿔 보는 모습을 실제 진행 상황과 모의전 수, 지금 시험 중인 변경으로 보여 줍니다.',
      ),
    ],
  ),
  (
    version: '1.7.0',
    date: '2026.11.12',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '더 잘 만드는 팀 자동 구성',
        detail: '조커·메가진화·타입 조합·세트 최적화를 고를 수 있습니다. 팀을 짤 때 사용률보다 랭커 파티의 동시 채용 코어를 중시하고, 최종 후보는 도구·특성·기술·능력 포인트를 바꿔 보며 시뮬레이션으로 확인된 변경만 반영합니다. 랭커 파티 상대 전적과 그 기준의 순위도 볼 수 있습니다.',
      ),
      (
        glyph: LabGlyph.bolt,
        title: '실전 도구와 4배 빠른 시뮬레이션',
        detail: '필드 시드, 하양허브, 멘탈허브, 잠깨는열매, 노말주얼, 빛의가루, 기합의머리띠, 힘의머리띠, 박식안경의 효과를 배틀에 반영했습니다. 시뮬레이션을 CPU 코어에 나눠 돌려 추천과 팀 구성이 더 많은 판을 빠르게 검증합니다.',
      ),
    ],
  ),
  (
    version: '1.6.0',
    date: '2026.11.12',
    entries: [
      (
        glyph: LabGlyph.archive,
        title: '랭커 연구로 만드는 추천 파티',
        detail: '시즌 최종 상위 랭커 29팀의 코어를 분석해 추천의 출발점으로 삼고, 모든 후보를 메타 상대군과 랭커 파티 상대로 수천 판 시뮬레이션합니다. 조커 제외·허용·필수와 평가 깊이, 검증 CPU를 고를 수 있고 랭커 파티별 유리·호각·불리를 보여 줍니다.',
      ),
      (
        glyph: LabGlyph.controller,
        title: '더 편한 배틀 명령과 제대로 쓰는 순풍',
        detail: '넓은 화면에서는 명령 메뉴가 경기장 옆에 붙고, 포켓몬마다 한 장씩 명령을 고릅니다. 숫자 키·S·Enter 단축키와 기술별 상성 표시를 더했습니다. CPU는 순풍·트릭룸이 뒤집는 스피드 관계를 계산해 엘풍 같은 시동 요원이 첫 턴에 순풍을 겁니다.',
      ),
    ],
  ),
  (
    version: '1.5.0',
    date: '2026.11.11',
    entries: [
      (
        glyph: LabGlyph.bolt,
        title: '챔피언스 실제 규칙으로 바뀐 배틀',
        detail: '화상·마비·잠듦·독·얼음을 챔피언스 수치(마비 12.5%, 잠듦 최대 2턴, 급소 1/24)로 계산하고, 벽·설치 기술·대타·앙코르·하품 등 실전 보조기와 바뀐 기술 위력을 반영합니다. 메가스톤이 잘못 연결된 11마리도 바로잡았습니다.',
      ),
      (
        glyph: LabGlyph.controller,
        title: '진짜 게임 같은 배틀 화면',
        detail: '타입 색 기술 이펙트, 급소·효과 굉장 시 화면 흔들림, 비·쾌청·모래바람·눈과 필드 연출, 몬스터볼 등장과 메가진화 연출, 상태 이상·능력 변화 표시, 한 글자씩 나오는 메시지 창을 더했습니다.',
      ),
    ],
  ),
  (
    version: '1.4.0',
    date: '2026.11.11',
    entries: [
      (
        glyph: LabGlyph.crystal,
        title: '실전 플레이어 수준의 챔피언 CPU',
        detail: '내 행동을 예측하고 2턴 앞까지 내다보며, 막혔을 때의 최악의 경우까지 따집니다. 같은 팀끼리 붙였을 때 표준 CPU를 상대로 81% 승리합니다.',
      ),
      (
        glyph: LabGlyph.team,
        title: '더 자세한 팀 자동 구성과 시뮬레이션',
        detail: '평가 깊이와 검증 CPU를 고를 수 있고, 후보 비교표, 팀 분석, 포켓몬별 활약·선봉 조합 승률·위협적인 상대·승률 신뢰 구간을 보여 줍니다.',
      ),
    ],
  ),
  (
    version: '1.3.0',
    date: '2026.11.11',
    entries: [
      (
        glyph: LabGlyph.controller,
        title: '게임처럼 진행되는 가상 배틀',
        detail: '원근감 있는 경기장, 이름표와 HP 바, 메시지 창에서 한 턴의 행동이 차례로 재생됩니다. 기술은 타입 색 버튼으로 고르고 대상마다 상성이 표시됩니다.',
      ),
      (
        glyph: LabGlyph.bolt,
        title: '스피드 티어 · PokePaste',
        detail: '메타 상위권의 실전 스피드와 내 팀을 한 줄에 놓고 비교합니다. 팀 가져오기에 pokepast.es 링크를 붙여 넣을 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.2.1',
    date: '2026.11.11',
    entries: [
      (
        glyph: LabGlyph.swap,
        title: '가상 배틀 교체 전술',
        detail: '유턴이나 막말내뱉기 뒤 교체할 포켓몬을 고를 수 있습니다. CPU도 상성과 특성을 보고 교체합니다.',
      ),
      (
        glyph: LabGlyph.bolt,
        title: '선공기와 특성',
        detail: '기습의 성공 조건과 그래스슬라이더의 우선도, 위협·재생력·피뢰침 등의 효과를 반영합니다.',
      ),
    ],
  ),
  (
    version: '1.2.0',
    date: '2026.11.11',
    entries: [
      (
        glyph: LabGlyph.spark,
        title: '설정 화면',
        detail: '언어, 테마, 글자 크기, 서버 주소, 데이터 갱신을 한곳에서 바꿀 수 있습니다.',
      ),
      (
        glyph: LabGlyph.meta,
        title: 'English · 日本語 지원',
        detail: '앱 화면과 포켓몬·기술·도구 이름을 영어와 일본어로 볼 수 있습니다.',
      ),
    ],
  ),
  (
    version: '1.1.0',
    date: '2026.11.11',
    entries: [
      (
        glyph: LabGlyph.archive,
        title: '공식 시즌 M8과 M-C 규정',
        detail: '메타에서 새 영입 라인업과 메가진화를 볼 수 있습니다. 랭킹에는 통계를 수집한 시즌이 표시됩니다.',
      ),
      (
        glyph: LabGlyph.controller,
        title: '마스터볼·챔피언 CPU',
        detail: '더블배틀에서 상대의 예상 행동을 바탕으로 집중 공격, 방어, 교체 조합을 비교합니다.',
      ),
      (
        glyph: LabGlyph.spark,
        title: '교체할 수 있는 경기장 테마',
        detail: '메타 화면의 화살표로 야간, 빗속, 결승전 경기장을 둘러보세요.',
      ),
    ],
  ),
  (
    version: '1.0.0',
    date: '2026.11.11',
    entries: [
      (
        glyph: LabGlyph.team,
        title: '팀 빌더와 자동 파티',
        detail: '포켓몬과 선호 전략을 고르고, 후보 파티의 시뮬레이션 결과를 비교할 수 있습니다.',
      ),
      (
        glyph: LabGlyph.versus,
        title: '실전 상대 분석과 가상 배틀',
        detail: '선출을 비교하고 직접 배틀하거나 반복 시뮬레이션으로 팀의 강점과 약점을 살펴보세요.',
      ),
    ],
  ),
];

class UpdatesButton extends ConsumerStatefulWidget {
  const UpdatesButton({super.key, this.compact = false});

  final bool compact;

  @override
  ConsumerState<UpdatesButton> createState() => _UpdatesButtonState();
}

class _UpdatesButtonState extends ConsumerState<UpdatesButton> {
  bool? _unread;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted && _unread == null) {
        setState(() =>
            _unread = prefs.getString(_seenKey) != _releases.first.version);
      }
    } catch (_) {}
  }

  Future<void> _open() async {
    setState(() => _unread = false);
    final latest = ref.read(latestAppProvider).valueOrNull;
    await showDialog<void>(
        context: context,
        builder: (_) => _UpdatesDialog(
            available: newerVersion(latest?['version'] as String?, appVersion) ? latest : null));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_seenKey, _releases.first.version);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final latest = ref.watch(latestAppProvider).valueOrNull;
    final newer = newerVersion(latest?['version'] as String?, appVersion);
    final unread = _unread == true || newer;
    final glyph = Badge(
      isLabelVisible: unread,
      smallSize: 8,
      backgroundColor: cs.tertiary,
      child: LabIcon(LabGlyph.note, size: 20, color: cs.primary),
    );
    if (widget.compact) {
      return IconButton(
        tooltip: tr(newer ? '새 버전이 나왔습니다' : unread ? '새 업데이트 보기' : '업데이트 내역'),
        onPressed: _open,
        icon: glyph,
      );
    }
    return Material(
      color: cs.primary.withOpacity(.07),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _open,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          child: Row(children: [
            glyph,
            const SizedBox(width: 10),
            const Expanded(
                child: Text('업데이트',
                    style: TextStyle(fontWeight: FontWeight.w600))),
            Text(newer ? tr('v{} 받기').replaceFirst('{}', '${latest!['version']}') : 'v${_releases.first.version}',
                style: TextStyle(color: newer ? cs.tertiary : cs.onSurfaceVariant, fontSize: 11,
                    fontWeight: newer ? FontWeight.w700 : null)),
          ]),
        ),
      ),
    );
  }
}

class _UpdatesDialog extends StatelessWidget {
  const _UpdatesDialog({this.available});
  final Json? available; // 지금보다 새 배포 버전 (없으면 null)

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final latest = _releases.first;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (available case final Json next) NewVersionBanner(next: next),
            Stack(children: [
              Positioned.fill(
                child: Image.asset('assets/arena.jpg',
                    fit: BoxFit.cover,
                    alignment: const Alignment(.85, -.29),
                    excludeFromSemantics: true),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [
                      const Color(0xFF081628),
                      const Color(0xFF081628).withOpacity(.30),
                    ]),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 24, 54, 24),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('v${latest.version}  ·  ${latest.date}',
                          style: const TextStyle(
                              color: Color(0xFFFFD37B),
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Semantics(
                        header: true,
                        child: const Text('업데이트 내역',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 27,
                                fontWeight: FontWeight.w700)),
                      ),
                    ]),
              ),
              Positioned(
                right: 9,
                top: 8,
                child: IconButton(
                  tooltip: tr('닫기'),
                  color: Colors.white,
                  style: IconButton.styleFrom(
                      backgroundColor: const Color(0xA8142035)),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const LabIcon(LabGlyph.cross, size: 19),
                ),
              ),
            ]),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 17),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final entry in latest.entries)
                        _UpdateEntry(
                            glyph: entry.glyph,
                            title: entry.title,
                            detail: entry.detail),
                      const SizedBox(height: 9),
                      const Divider(),
                      for (final release in _releases.skip(1))
                        LabExpansionTile(
                          tilePadding:
                              const EdgeInsets.symmetric(horizontal: 2),
                          expandedCrossAxisAlignment:
                              CrossAxisAlignment.stretch,
                          title: Text('v${release.version}',
                              style: TextStyle(
                                  color: cs.onSurface,
                                  fontWeight: FontWeight.w600)),
                          subtitle: Text(release.date),
                          children: [
                            for (final entry in release.entries)
                              _UpdateEntry(
                                  glyph: entry.glyph,
                                  title: entry.title,
                                  detail: entry.detail),
                          ],
                        ),
                    ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UpdateEntry extends StatelessWidget {
  const _UpdateEntry(
      {required this.glyph, required this.title, required this.detail});

  final LabGlyph glyph;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(10)),
          child: Center(child: LabIcon(glyph, size: 20, color: cs.primary)),
        ),
        const SizedBox(width: 11),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(detail, style: theme.textTheme.bodySmall),
          ]),
        ),
      ]),
    );
  }
}


/// 새 버전 안내 + 앱 안 업데이트 (받기 → 다시 시작해 적용). 배포판이 아니면 다운로드 페이지 링크만.
class NewVersionBanner extends StatefulWidget {
  const NewVersionBanner({super.key, required this.next});
  final Json next;

  @override
  State<NewVersionBanner> createState() => _NewVersionBannerState();
}

class _NewVersionBannerState extends State<NewVersionBanner> {
  Json _state = const {};
  Timer? _poll;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.next['inApp'] == true) _refresh();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final s = (await dio.get('/api/app/update')).data as Json;
      if (!mounted) return;
      setState(() => _state = s);
      final phase = s['phase'];
      _poll?.cancel();
      if (phase == 'checking' || phase == 'downloading' || phase == 'verifying') {
        _poll = Timer(const Duration(milliseconds: 500), _refresh);
      }
    } catch (_) {}
  }

  String _error(Object e) => e is DioException && e.response?.data is Map
      ? '${(e.response!.data as Map)['detail']}'
      : tr('업데이트 서버에 연결하지 못했습니다');

  Future<void> _download() async {
    setState(() => _busy = true);
    try {
      final s = (await dio.post('/api/app/update/download')).data as Json;
      if (mounted) setState(() => _state = s);
      await _refresh();
    } catch (e) {
      if (mounted) setState(() => _state = {'phase': 'error', 'error': _error(e)});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    setState(() => _busy = true);
    try {
      await dio.post('/api/app/update/apply', queryParameters: {'launch': true});
      exitForUpdate();
    } catch (e) {
      if (mounted) setState(() => _state = {'phase': 'error', 'error': _error(e)});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _mb(Object? bytes) => ((bytes as num? ?? 0) / 1e6).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final next = widget.next;
    final inApp = next['inApp'] == true;
    final phase = _state['phase'] as String? ?? 'idle';
    final fg = cs.onTertiaryContainer;
    final small = TextStyle(fontSize: 12, color: fg);
    final working = phase == 'checking' || phase == 'downloading' || phase == 'verifying';
    final total = (_state['total'] as num?)?.toDouble() ?? 0;
    final received = (_state['received'] as num?)?.toDouble() ?? 0;
    Widget? action;
    final lines = <Widget>[];
    if (!inApp) {
      lines.add(SelectableText('${next['url']}', style: small));
      action = IconButton(
        tooltip: tr('다운로드 페이지 링크 복사'),
        onPressed: () => Clipboard.setData(ClipboardData(text: '${next['url']}')),
        icon: LabIcon(LabGlyph.copy, size: 18, color: fg),
      );
    } else if (working) {
      final patch = _state['mode'] == 'patch';
      lines.add(Text(
          phase == 'downloading'
              ? '${tr(patch ? '바뀐 파일 받는 중' : '전체 파일 받는 중')}  ${_mb(received)} / ${_mb(total)} MB'
              : tr(phase == 'verifying' ? '받은 파일 확인 중' : '바뀐 파일 찾는 중'),
          style: small));
      lines.add(Padding(
        padding: const EdgeInsets.only(top: 6, right: 8),
        child: LinearProgressIndicator(value: phase == 'downloading' && total > 0 ? received / total : null),
      ));
    } else if (phase == 'ready' || phase == 'applying') {
      lines.add(Text(tr('준비됐습니다. 앱을 닫으면 적용되고, 지금 다시 시작해 바로 적용해도 됩니다'), style: small));
      action = FilledButton(
          onPressed: _busy || phase == 'applying' ? null : _apply, child: Text(tr('다시 시작해 적용')));
    } else {
      lines.add(Text(
          phase == 'error'
              ? '${tr('업데이트 실패')}: ${_state['error'] ?? ''}'
              : tr('바뀐 파일만 받아 적용합니다. 연구 기록과 받은 데이터는 그대로 남습니다'),
          style: small));
      action = FilledButton(
          onPressed: _busy ? null : _download, child: Text(tr(phase == 'error' ? '다시 시도' : '업데이트')));
    }
    return Container(
      color: cs.tertiaryContainer,
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('새 버전 v{}가 나왔습니다').replaceFirst('{}', '${next['version']}'),
                style: TextStyle(fontWeight: FontWeight.w800, color: fg)),
            const SizedBox(height: 2),
            ...lines,
          ]),
        ),
        if (action != null) ...[const SizedBox(width: 8), action],
      ]),
    );
  }
}
