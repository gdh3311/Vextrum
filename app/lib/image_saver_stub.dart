import 'dart:typed_data';

/// 저장한 위치(웹은 파일 이름). 실패하면 null.
Future<String?> savePng(Uint8List bytes, String name) async => null;

bool get canCopyImage => false;

Future<bool> copyPng(Uint8List bytes) async => false;

Future<void> revealFile(String path) async {}
