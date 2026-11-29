@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/services/updates.dart';

/// Atualização de verdade (STEPHANIE_LIVE=update): copia o app compilado para
/// uma pasta "instalada", abre, roda o script de troca como o app faz e
/// confere que copiou, reabriu e que nenhuma janela nova apareceu na tela.
void main() {
  final on = (Platform.environment['STEPHANIE_LIVE'] ?? '').split(',').contains('update');

  Future<Set<String>> visibleWindows() async {
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      r'Get-Process | Where-Object { $_.MainWindowHandle -ne 0 } | ForEach-Object { "$($_.Id)|$($_.ProcessName)|$($_.MainWindowTitle)" }'
    ]);
    return '${r.stdout}'.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toSet();
  }

  test('troca os arquivos, reabre e não abre janelas', () async {
    final build = Directory('build/windows/x64/runner/Release');
    final root = await Directory.systemTemp.createTemp('stephanie_upd_test');
    final installed = Directory('${root.path}\\instalada (João)');
    final novo = Directory('${root.path}\\novo');
    for (final d in [installed, novo]) {
      final r = await Process.run('robocopy', [build.absolute.path, d.path, '/E', '/NFL', '/NDL', '/NJH', '/NJS']);
      expect(r.exitCode, lessThan(8));
    }
    File('${novo.path}\\VERSAO_NOVA.txt').writeAsStringSync('1.1.1');
    final app = await Process.start('${installed.path}\\stephanie.exe', [], mode: ProcessStartMode.detached);
    await Future<void>.delayed(const Duration(seconds: 6));
    final before = await visibleWindows();

    final script = File('${root.path}\\atualizar.ps1');
    await writeUpdateScript(script, pid: app.pid, source: novo.path, target: installed.path, exeName: 'stephanie.exe');
    await launchUpdateScript(script);
    await Future<void>.delayed(const Duration(seconds: 2));
    Process.killPid(app.pid); // o app fecha para atualizar

    final marker = File('${installed.path}\\VERSAO_NOVA.txt');
    var reopened = false;
    final newWindows = <String>{};
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final now = await visibleWindows();
      // Só janelas de console contam (o Chrome do usuário muda de título sozinho).
      newWindows.addAll(now.difference(before).where((w) =>
          RegExp(r'\|(cmd|powershell|conhost|OpenConsole|WindowsTerminal|find|tasklist|timeout|robocopy)\|', caseSensitive: false).hasMatch(w)));
      reopened = now.any((w) => w.contains('|stephanie|') && !w.startsWith('${app.pid}|'));
      if (marker.existsSync() && reopened) break;
    }
    stdout.writeln('    → copiou: ${marker.existsSync()} · reabriu: $reopened · janelas novas: ${newWindows.isEmpty ? 'nenhuma' : newWindows}');
    stdout.writeln('    → log: ${File('${root.path}\\atualizar.log').existsSync() ? File('${root.path}\\atualizar.log').readAsStringSync().trim().replaceAll('\n', ' | ') : '(sem log)'}');
    final copied = marker.existsSync();
    await Process.run('taskkill', ['/IM', 'stephanie.exe', '/F']);
    await Future<void>.delayed(const Duration(seconds: 1));
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
    expect(copied, isTrue);
    expect(reopened, isTrue);
    expect(newWindows, isEmpty);
  }, skip: !on, timeout: const Timeout(Duration(minutes: 3)));
}
