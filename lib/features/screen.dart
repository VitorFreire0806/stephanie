import 'dart:io';
import 'dart:typed_data';

import '../system/desktop_shell.dart';

/// Tira um print da tela (todos os monitores) e devolve um JPEG reduzido,
/// do tamanho que os modelos de visão leem bem.
///
/// No Windows a captura é feita pelo programa nativo do app (GDI+), que
/// também tira a janela da assistente da frente durante o print. (Um script
/// do PowerShell que captura a tela é bloqueado pelo antivírus do Windows.)
Future<Uint8List> captureScreen({int maxWidth = 1600}) async {
  if (Platform.isWindows) {
    final img = await DesktopShell.captureScreen(maxWidth: maxWidth);
    if (img == null || img.isEmpty) {
      throw StateError('Não consegui capturar a tela.');
    }
    return img;
  }
  return _captureLinux();
}

Future<Uint8List> _captureLinux() async {
  final out = File('${Directory.systemTemp.path}/stephanie_tela.png');
  for (final cmd in [
    ['gnome-screenshot', '-f', out.path],
    ['scrot', '-o', out.path],
    ['import', '-window', 'root', out.path],
  ]) {
    try {
      final r = await Process.run(cmd.first, cmd.sublist(1));
      if (r.exitCode == 0 && out.existsSync()) return await out.readAsBytes();
    } on ProcessException {
      continue;
    }
  }
  throw StateError('Instale o gnome-screenshot ou o scrot para capturar a tela.');
}
