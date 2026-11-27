import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Reconhecimento de fala nativo do Windows (Windows.Media.SpeechRecognition).
///
/// Roda num processo auxiliar do PowerShell que usa o microfone direto e
/// devolve cada frase reconhecida. Não precisa de chave nem de download:
/// usa o idioma de fala instalado no Windows.
class WindowsDictation {
  WindowsDictation(
      {this.language = 'pt-BR', this.onText, this.onError, this.onListening});

  static bool get supported => Platform.isWindows;

  final String language;
  final void Function(String text)? onText;
  final void Function(String message)? onError;

  /// Chamado quando o reconhecedor está pronto e ouvindo.
  final void Function()? onListening;

  Process? _proc;

  bool get isRunning => _proc != null;

  /// Começa a ouvir sem parar (uma frase depois da outra).
  Future<void> start() async {
    if (_proc != null) return;
    final p = await Process.start(
      'powershell',
      [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        script(language, once: false)
      ],
    );
    _proc = p;
    p.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_line);
    p.stderr.drain<void>();
    p.exitCode.then((_) {
      if (identical(_proc, p)) _proc = null;
    });
  }

  void stop() {
    _proc?.kill();
    _proc = null;
  }

  void _line(String raw) {
    final line = raw.trim();
    if (line == 'READY') {
      onListening?.call();
    } else if (line.startsWith('TEXT:')) {
      final t = line.substring(5).trim();
      if (t.isNotEmpty) onText?.call(t);
    } else if (line.startsWith('ERR:')) {
      onError?.call(explain(line.substring(4)));
      stop();
    }
  }

  /// Ouve uma única frase (para o botão "Testar microfone").
  static Future<String> listenOnce({String language = 'pt-BR'}) async {
    final r = await Process.run(
      'powershell',
      [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        script(language, once: true)
      ],
      stdoutEncoding: utf8,
    ).timeout(const Duration(seconds: 30));
    for (final raw in (r.stdout as String).split('\n')) {
      final line = raw.trim();
      if (line.startsWith('TEXT:')) return line.substring(5).trim();
      if (line.startsWith('ERR:')) throw StateError(explain(line.substring(4)));
    }
    return '';
  }

  /// Transforma o código de erro do Windows numa frase útil.
  static String explain(String err) {
    final e = err.toLowerCase();
    if (e.contains('80045509') || e.contains('privacy')) {
      return 'O Windows pede para ativar o reconhecimento de fala online: Configurações do '
          'Windows > Privacidade e segurança > Fala > Reconhecimento de fala online.';
    }
    if (e.contains('language') ||
        e.contains('8004503a') ||
        e.contains('idioma')) {
      return 'O idioma de fala não está instalado: Configurações do Windows > Hora e idioma > '
          'Fala > Adicionar o pacote de fala do português.';
    }
    if (e.contains('80070005') || e.contains('access')) {
      return 'O Windows bloqueou o microfone: Configurações > Privacidade e segurança > Microfone.';
    }
    return 'Reconhecimento de fala do Windows falhou: ${err.trim()}';
  }

  /// Script do PowerShell que usa a API de fala do Windows Runtime.
  static String script(String language, {required bool once}) {
    final lang = language.replaceAll(RegExp(r'[^A-Za-z-]'), '');
    return '''
\$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
try {
  Add-Type -AssemblyName System.Runtime.WindowsRuntime
  \$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    \$_.Name -eq 'AsTask' -and \$_.GetParameters().Count -eq 1 -and
    \$_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
  function Wait-Op(\$op, [Type]\$type) {
    \$t = \$asTask.MakeGenericMethod(\$type).Invoke(\$null, @(\$op)); \$t.Wait(-1) | Out-Null; \$t.Result
  }
  [void][Windows.Media.SpeechRecognition.SpeechRecognizer, Windows.Media.SpeechRecognition, ContentType = WindowsRuntime]
  [void][Windows.Globalization.Language, Windows.Globalization, ContentType = WindowsRuntime]
  \$r = [Windows.Media.SpeechRecognition.SpeechRecognizer]::new([Windows.Globalization.Language]::new('$lang'))
  # Sem restrições, o reconhecedor já usa o ditado livre do idioma.
  \$r.Timeouts.EndSilenceTimeout = [TimeSpan]::FromSeconds(0.9)
  \$r.Timeouts.InitialSilenceTimeout = [TimeSpan]::FromSeconds(${once ? 8 : 60})
  \$comp = Wait-Op (\$r.CompileConstraintsAsync()) ([Windows.Media.SpeechRecognition.SpeechRecognitionCompilationResult])
  if (\$comp.Status -ne 'Success') { Write-Output ("ERR:language " + \$comp.Status); exit 1 }
  Write-Output 'READY'
  do {
    \$res = Wait-Op (\$r.RecognizeAsync()) ([Windows.Media.SpeechRecognition.SpeechRecognitionResult])
    if (\$res.Status -eq 'Success' -and \$res.Text) { Write-Output ("TEXT:" + \$res.Text) }
    elseif (\$res.Status -ne 'Success' -and \$res.Status -ne 'TimeoutExceeded') { Write-Output ("ERR:" + \$res.Status) ; exit 1 }
  } while (${once ? '\$false' : '\$true'})
} catch {
  \$h = '{0:X8}' -f \$_.Exception.InnerException.HResult
  Write-Output ("ERR:" + \$h + " " + \$_.Exception.Message)
  exit 1
}
''';
  }
}
