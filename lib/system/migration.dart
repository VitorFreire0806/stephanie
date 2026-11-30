import 'dart:convert';
import 'dart:io';

import '../app_state.dart';

/// Leva a Stephanie para outro computador: configurações, projetos,
/// conversas, memória, rotinas e o registro de ações num arquivo só.
///
/// As chaves de API e senhas NÃO vão junto: aqui elas são protegidas pelo
/// Windows (só este usuário, neste computador, consegue ler), então no outro
/// computador é preciso digitá-las de novo. Os caminhos da pasta do usuário
/// viram marcadores e se ajustam ao usuário do outro computador.
class Migration {
  static const format = 'stephanie-backup';
  static const _secretKeys = {'apiKey', 'password', 'token', 'sshPassword', 'sshPassphrase'};

  /// Só para testes: outra pasta no lugar de %APPDATA%\TechLab\Stephanie.
  static Directory? baseOverride;

  static String get _base => baseOverride?.path ?? AppController.settingsFile.parent.path;
  static File _file(String name) => File('$_base${Platform.pathSeparator}$name');

  static Map<String, String> get _tokens => {
        if ((Platform.environment['APPDATA'] ?? '').isNotEmpty) '%APPDATA%': Platform.environment['APPDATA']!,
        if ((Platform.environment['LOCALAPPDATA'] ?? '').isNotEmpty)
          '%LOCALAPPDATA%': Platform.environment['LOCALAPPDATA']!,
        if ((Platform.environment['USERPROFILE'] ?? '').isNotEmpty)
          '%USERPROFILE%': Platform.environment['USERPROFILE']!,
        // Linux/macOS: a pasta do usuário (/home/fulano) vira $HOME.
        if (!Platform.isWindows && (Platform.environment['HOME'] ?? '').length > 1)
          r'$HOME': Platform.environment['HOME']!,
      };

  /// Tira segredos e troca os caminhos do usuário por marcadores.
  static Object? _clean(Object? v, {bool export = true}) {
    if (v is Map) {
      return {
        for (final e in v.entries)
          e.key: _secretKeys.contains(e.key) && export ? '' : _clean(e.value, export: export),
      };
    }
    if (v is List) return [for (final x in v) _clean(x, export: export)];
    if (v is String) {
      var s = v;
      // Do mais longo para o mais curto (APPDATA fica dentro de USERPROFILE).
      final t = _tokens.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length));
      for (final e in t) {
        // No Linux os nomes diferenciam maiúsculas, e /home/ana não pode pegar
        // o começo de /home/anabela.
        final pattern = Platform.isWindows
            ? RegExp(RegExp.escape(e.value), caseSensitive: false)
            : RegExp('${RegExp.escape(e.value)}(?=/|\$)');
        s = export ? s.replaceAll(pattern, e.key) : s.replaceAll(e.key, e.value);
      }
      return s;
    }
    return v;
  }

  static Future<Object?> _read(String name) async {
    final f = _file(name);
    if (!f.existsSync()) return null;
    try {
      return jsonDecode(await f.readAsString());
    } catch (_) {
      return null;
    }
  }

  /// Gera o arquivo de transporte em Documentos e devolve o caminho.
  static Future<File> export(AppController app, {Directory? into}) async {
    // Garante que o arquivo de configurações está em dia.
    final settings = app.toJson();
    final bundle = {
      'format': format,
      'version': kAppVersion,
      'created': DateTime.now().toIso8601String(),
      'computer': Platform.localHostname,
      'settings': _clean(jsonDecode(jsonEncode(settings))),
      'conversations': _clean(await _read('conversations.json')),
      'actions': _clean(await _read('actions.json')),
    };
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '.';
    final dir = into ?? Directory('$home${Platform.pathSeparator}Documents');
    await dir.create(recursive: true);
    final d = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final out = File('${dir.path}${Platform.pathSeparator}'
        'Stephanie - para outro computador ${d.year}-${two(d.month)}-${two(d.day)}.json');
    await out.writeAsString(const JsonEncoder.withIndent(' ').convert(bundle));
    return out;
  }

  /// Confere o arquivo e devolve um resumo do que tem nele (ou lança erro).
  static Future<Map<String, dynamic>> inspect(File f) async {
    final j = jsonDecode(await f.readAsString());
    if (j is! Map<String, dynamic> || j['format'] != format) {
      throw const FormatException('Este arquivo não é um transporte da Stephanie.');
    }
    return j;
  }

  /// Substitui as configurações e conversas deste computador pelas do
  /// arquivo. Guarda uma cópia do que havia antes (.antes-da-importacao).
  static Future<void> import(File f) async {
    final j = await inspect(f);
    await Directory(_base).create(recursive: true);
    for (final (key, name) in [
      ('settings', 'settings.json'),
      ('conversations', 'conversations.json'),
      ('actions', 'actions.json'),
    ]) {
      final value = j[key];
      if (value == null) continue;
      final target = _file(name);
      if (target.existsSync()) await target.copy('${target.path}.antes-da-importacao');
      await target.writeAsString(jsonEncode(_clean(value, export: false)));
    }
  }

  /// Fecha e abre a Stephanie de novo (para carregar o que foi importado).
  static Future<void> restartApp() async {
    final exe = Platform.resolvedExecutable.replaceAll("'", "''");
    await Process.start('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      "Wait-Process -Id $pid -Timeout 60; Start-Sleep -Milliseconds 400; Start-Process '$exe'",
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }
}

/// Escolher um arquivo .json (diálogo do Windows). Null se cancelar.
/// Escolhe um ou mais arquivos quaisquer (para anexar à conversa).
Future<List<String>> pickFiles(String title) async {
  try {
    if (Platform.isWindows) {
      final r = await Process.run(
          'powershell',
          [
            '-NoProfile',
            '-STA',
            '-Command',
            "Add-Type -AssemblyName System.Windows.Forms; "
                "\$f = New-Object System.Windows.Forms.OpenFileDialog; "
                "\$f.Title = '${title.replaceAll("'", "''")}'; "
                "\$f.Multiselect = \$true; "
                "if (\$f.ShowDialog() -eq 'OK') { [Console]::OutputEncoding = [Text.Encoding]::UTF8; \$f.FileNames -join \"`n\" }",
          ],
          stdoutEncoding: utf8);
      return (r.stdout as String).split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    }
    final r = await Process.run('zenity', ['--file-selection', '--multiple', '--separator=\n', '--title=$title']);
    return (r.stdout as String).split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  } catch (_) {
    return const [];
  }
}

Future<String?> pickJsonFile(String title) async {
  try {
    if (Platform.isWindows) {
      final r = await Process.run(
          'powershell',
          [
            '-NoProfile',
            '-STA',
            '-Command',
            "Add-Type -AssemblyName System.Windows.Forms; "
                "\$f = New-Object System.Windows.Forms.OpenFileDialog; "
                "\$f.Title = '${title.replaceAll("'", "''")}'; "
                "\$f.Filter = 'Transporte da Stephanie (*.json)|*.json'; "
                "if (\$f.ShowDialog() -eq 'OK') { [Console]::OutputEncoding = [Text.Encoding]::UTF8; \$f.FileName }",
          ],
          stdoutEncoding: utf8);
      final out = (r.stdout as String).trim();
      return out.isEmpty ? null : out;
    }
    final r = await Process.run('zenity', ['--file-selection', '--file-filter=*.json', '--title=$title']);
    final out = (r.stdout as String).trim();
    return out.isEmpty ? null : out;
  } catch (_) {
    return null;
  }
}
