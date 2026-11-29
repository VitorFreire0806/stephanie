import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/services/updates.dart';

/// O script de atualização roda de verdade (sem abrir o app): espera um
/// processo que já fechou, copia a pasta nova (com acento no caminho) e
/// registra no log.
void main() {
  test('script de atualização copia a versão nova (caminho com acento)', () async {
    if (!Platform.isWindows) return;
    final root = await Directory.systemTemp.createTemp('stephanie_script');
    final source = Directory('${root.path}\\novo')..createSync();
    final target = Directory('${root.path}\\Programas da Conceição')..createSync();
    File('${source.path}\\stephanie.exe').writeAsStringSync('novo');
    Directory('${source.path}\\data').createSync();
    File('${source.path}\\data\\app.so').writeAsStringSync('dados novos');
    File('${target.path}\\stephanie.exe').writeAsStringSync('velho');
    final script = File('${root.path}\\atualizar.ps1');
    // PID que não existe: o Wait-Process passa direto.
    await writeUpdateScript(script, pid: 999999, source: source.path, target: target.path, exeName: 'nao-abrir.exe');
    final r = await Process.run('powershell',
        ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', script.path]);
    final log = File('${root.path}\\atualizar.log');
    expect('${r.stderr}'.trim(), isEmpty, reason: '${r.stderr}');
    expect(File('${target.path}\\stephanie.exe').readAsStringSync(), 'novo');
    expect(File('${target.path}\\data\\app.so').readAsStringSync(), 'dados novos');
    expect(log.readAsStringSync(), contains('copiado: True'));
    root.deleteSync(recursive: true);
  });
}
