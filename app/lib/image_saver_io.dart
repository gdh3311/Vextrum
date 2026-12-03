import 'dart:io';
import 'dart:typed_data';

String _safe(String name) => name.replaceAll(RegExp(r'[\/:*?"<>|]+'), '_').trim();

Directory _folder() {
  final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? Directory.systemTemp.path;
  final pictures = Directory('$home${Platform.pathSeparator}Pictures');
  final base = pictures.existsSync() ? pictures.path : home;
  return Directory('$base${Platform.pathSeparator}Vextrum');
}

Future<String?> savePng(Uint8List bytes, String name) async {
  try {
    final dir = _folder();
    await dir.create(recursive: true);
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-').substring(0, 19);
    final file = File('${dir.path}${Platform.pathSeparator}${_safe(name)}-$stamp.png');
    await file.writeAsBytes(bytes);
    return file.path;
  } catch (_) {
    return null;
  }
}

bool get canCopyImage => Platform.isWindows;

/// 윈도우 클립보드에 이미지로 넣는다 (디스코드·카톡에 바로 붙여 넣기).
Future<bool> copyPng(Uint8List bytes) async {
  if (!Platform.isWindows) return false;
  try {
    final tmp = File('${Directory.systemTemp.path}${Platform.pathSeparator}vextrum-card.png');
    await tmp.writeAsBytes(bytes);
    final path = tmp.path.replaceAll("'", "''");
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-STA',
      '-Command',
      "Add-Type -AssemblyName System.Windows.Forms; Add-Type -AssemblyName System.Drawing; "
          "\$img = [System.Drawing.Image]::FromFile('$path'); "
          "[System.Windows.Forms.Clipboard]::SetImage(\$img); \$img.Dispose()",
    ]);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}

Future<void> revealFile(String path) async {
  if (Platform.isWindows) await Process.run('explorer', ['/select,', path]);
}
