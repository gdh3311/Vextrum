// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'dart:typed_data';

Future<String?> savePng(Uint8List bytes, String name) async {
  final url = html.Url.createObjectUrlFromBlob(html.Blob([bytes], 'image/png'));
  final file = '${name.replaceAll(RegExp(r'[\/:*?"<>|]+'), '_')}.png';
  html.AnchorElement(href: url)
    ..download = file
    ..click();
  html.Url.revokeObjectUrl(url);
  return file;
}

bool get canCopyImage => false;

Future<bool> copyPng(Uint8List bytes) async => false;

Future<void> revealFile(String path) async {}
