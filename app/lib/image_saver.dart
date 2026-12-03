// 팀 카드 같은 PNG 를 저장한다. 데스크톱은 사진 폴더에 파일로 (클립보드 복사도), 웹은 내려받기로.
export 'image_saver_stub.dart' if (dart.library.io) 'image_saver_io.dart' if (dart.library.html) 'image_saver_web.dart';
