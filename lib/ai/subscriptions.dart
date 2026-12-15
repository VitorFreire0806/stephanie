import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../app_state.dart';

/// Conversar pela assinatura da própria pessoa (Claude Pro/Max, ChatGPT Plus/Pro,
/// Gemini, GitHub Copilot), sem chave de API.
///
/// Quem responde é o programa oficial de cada empresa, instalado e com login
/// feito uma vez pela pessoa: Claude Code, Codex CLI, Gemini CLI ou Copilot CLI.
/// A Stephanie não lê senha, chave nem token, e não fala com esses serviços
/// por conta própria: só roda o programa escondido, entrega a pergunta e lê a
/// resposta.
///
/// Cada execução fica separada do trabalho da pessoa: numa pasta vazia da
/// Stephanie, em modo de só responder (sem rodar comandos nem editar arquivos),
/// sem carregar as configurações, plugins ou servidores MCP de quem usa, e sem
/// guardar a conversa no programa.
///
/// A ideia de usar os programas oficiais veio do Coucou (MIT, ver NOTICE);
/// o código é da Stephanie.
enum SubTool { claude, codex, gemini, copilot }

extension SubToolInfo on SubTool {
  /// Nome do programa.
  String get tool => switch (this) {
        SubTool.claude => 'Claude Code',
        SubTool.codex => 'Codex CLI',
        SubTool.gemini => 'Gemini CLI',
        SubTool.copilot => 'Copilot CLI',
      };

  /// A assinatura que ele usa.
  String get plan => switch (this) {
        SubTool.claude => 'Claude Pro / Max',
        SubTool.codex => 'ChatGPT Plus / Pro',
        SubTool.gemini => 'Google / Gemini',
        SubTool.copilot => 'GitHub Copilot',
      };

  /// Nome curto do modelo na lista de modelos conectados.
  String get modelName => switch (this) {
        SubTool.claude => 'Claude (assinatura)',
        SubTool.codex => 'ChatGPT (assinatura)',
        SubTool.gemini => 'Gemini (assinatura)',
        SubTool.copilot => 'Copilot (assinatura)',
      };

  /// Nomes do executável.
  List<String> get binaries => switch (this) {
        SubTool.claude => const ['claude'],
        SubTool.codex => const ['codex'],
        SubTool.gemini => const ['gemini'],
        SubTool.copilot => const ['copilot'],
      };

  /// O que digitar uma vez num terminal para entrar com a conta.
  String get signIn => switch (this) {
        SubTool.claude => 'claude auth login',
        SubTool.codex => 'codex login',
        SubTool.gemini => 'gemini',
        SubTool.copilot => 'copilot login',
      };

  /// Comando de instalação oficial (precisa do Node.js, menos o Claude Code no Windows).
  String get install => switch (this) {
        SubTool.claude => Platform.isWindows
            ? 'irm https://claude.ai/install.ps1 | iex'
            : 'curl -fsSL https://claude.ai/install.sh | bash',
        SubTool.codex => 'npm install -g @openai/codex',
        SubTool.gemini => 'npm install -g @google/gemini-cli',
        SubTool.copilot => 'npm install -g @github/copilot',
      };

  String get installUrl => switch (this) {
        SubTool.claude => 'https://code.claude.com/docs/en/setup',
        SubTool.codex => 'https://developers.openai.com/codex/cli',
        SubTool.gemini => 'https://geminicli.com',
        SubTool.copilot => 'https://docs.github.com/copilot/how-tos/copilot-cli',
      };
}

/// A origem de um modelo de assinatura na lista de modelos (para não voltar
/// sozinho depois que a pessoa desligar).
String subscriptionSource(SubTool t) => 'sub:${t.name}';

SubTool? subToolByName(String name) {
  for (final t in SubTool.values) {
    if (t.name == name) return t;
  }
  return null;
}

/// Um programa encontrado: onde está e se é um atalho .cmd/.bat do npm.
class FoundTool {
  const FoundTool(this.path);

  final String path;

  bool get isShim {
    final p = path.toLowerCase();
    return p.endsWith('.cmd') || p.endsWith('.bat');
  }
}

/// Procura os programas no PATH e nos lugares onde os instaladores oficiais
/// costumam deixar (npm global, ~/.local/bin).
class ToolFinder {
  ToolFinder({Map<String, String>? env}) : env = env ?? Platform.environment;

  final Map<String, String> env;

  /// Para os testes: um programa falso no lugar do de verdade.
  static FoundTool? Function(SubTool tool)? override;

  FoundTool? find(SubTool tool) {
    if (override != null) return override!(tool);
    for (final dir in _dirs()) {
      for (final name in tool.binaries) {
        for (final file in _candidates(dir, name)) {
          // O "copilot-shim" do VS Code só oferece instalar o Copilot CLI: não conta.
          if (file.toLowerCase().contains('copilot-shim')) continue;
          if (File(file).existsSync()) return FoundTool(file);
        }
      }
    }
    return null;
  }

  List<String> _dirs() {
    final sep = Platform.isWindows ? ';' : ':';
    final path = env['PATH'] ?? env['Path'] ?? '';
    final home = env['USERPROFILE'] ?? env['HOME'] ?? '';
    return [
      for (final d in path.split(sep))
        if (d.trim().isNotEmpty) d.trim(),
      if (Platform.isWindows) ...[
        '${env['APPDATA'] ?? ''}\\npm',
        '$home\\.local\\bin',
        '${env['LOCALAPPDATA'] ?? ''}\\Programs\\claude',
      ] else ...[
        '$home/.local/bin',
        '$home/.npm-global/bin',
        '/usr/local/bin',
        '/opt/homebrew/bin',
      ],
    ];
  }

  Iterable<String> _candidates(String dir, String name) sync* {
    final s = Platform.isWindows ? '\\' : '/';
    if (Platform.isWindows) {
      // O .exe primeiro: o atalho .cmd do npm é o plano B.
      for (final ext in const ['.exe', '.cmd', '.bat']) {
        yield '$dir$s$name$ext';
      }
    } else {
      yield '$dir$s$name';
    }
  }
}

/// A pasta vazia onde cada execução roda.
Directory subscriptionWorkdir() {
  final d = Directory(
      '${AppController.settingsFile.parent.path}${Platform.pathSeparator}assinaturas');
  d.createSync(recursive: true);
  return d;
}

/// O texto entregue ao programa: as instruções em cima, depois a conversa.
String subscriptionPrompt(String? system, List<(String, String)> turns) {
  final b = StringBuffer();
  if (system != null && system.trim().isNotEmpty) {
    b
      ..writeln('<instructions>')
      ..writeln(system.trim())
      ..writeln('</instructions>')
      ..writeln();
  }
  if (turns.length > 1) {
    b.writeln('<conversation>');
    for (final (role, text) in turns.take(turns.length - 1)) {
      b.writeln(role == 'assistant' ? 'Assistant: $text' : 'User: $text');
    }
    b
      ..writeln('</conversation>')
      ..writeln();
  }
  if (turns.isNotEmpty) b.write(turns.last.$2);
  return b.toString();
}

/// Os argumentos de uma execução. A pergunta vai sempre pela entrada padrão
/// (stdin): os atalhos .cmd do npm não aceitam texto de várias linhas.
List<String> subscriptionArgs(SubTool tool, {String model = ''}) {
  final out = <String>[];
  switch (tool) {
    case SubTool.claude:
      // Sem ferramentas, sem configurações nem MCP de quem usa, sem guardar a sessão.
      out.addAll([
        '-p',
        '--output-format',
        'json',
        '--tools',
        '',
        '--setting-sources',
        '',
        '--strict-mcp-config',
        '--no-session-persistence',
        '--disable-slash-commands',
      ]);
    case SubTool.codex:
      // Só leitura e sem terminal.
      out.addAll([
        'exec',
        '--json',
        '--skip-git-repo-check',
        '--ephemeral',
        '--ignore-user-config',
        '--ignore-rules',
        '--sandbox',
        'read-only',
        '--color',
        'never',
        for (final f in const ['shell_tool', 'unified_exec', 'apps', 'plugins', 'hooks']) ...[
          '--disable',
          f,
        ],
      ]);
    case SubTool.gemini:
      // Modo plano: só ferramentas de leitura, sem extensões nem MCP.
      out.addAll([
        '--output-format',
        'json',
        '--approval-mode',
        'plan',
        '--skip-trust',
        '--extensions',
        'none',
        '--allowed-mcp-server-names',
        'stephanie-nenhum',
      ]);
    case SubTool.copilot:
      out.addAll([
        '--silent',
        '--no-custom-instructions',
        '--disable-builtin-mcps',
        '--no-ask-user',
        '--no-auto-update',
        '--no-color',
        '--available-tools',
        'view',
      ]);
  }
  if (model.trim().isNotEmpty) out.addAll(['--model', model.trim()]);
  if (tool == SubTool.codex) out.add('-');
  return out;
}

/// Erro de uma execução, já explicado para a pessoa.
class SubscriptionFailure implements Exception {
  const SubscriptionFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Lê a resposta de cada formato.
String parseSubscriptionReply(SubTool tool, String stdout, String stderr, bool ok) {
  final detail = _lastLine(stderr.isNotEmpty ? stderr : stdout);
  String? text;
  String? error;
  switch (tool) {
    case SubTool.claude:
      final j = _lastJson(stdout);
      if (j != null) {
        if (j['is_error'] == true) {
          error = (j['result'] ?? j['error'] ?? detail).toString();
        } else {
          text = j['result']?.toString();
        }
      }
    case SubTool.gemini:
      final j = _lastJson(stdout);
      if (j != null) {
        final e = j['error'];
        if (e != null) {
          error = e is Map ? (e['message'] ?? '$e').toString() : '$e';
        } else {
          text = j['response']?.toString();
        }
      }
    case SubTool.codex:
      // Um evento por linha; a resposta é a última mensagem completa do agente.
      for (final line in const LineSplitter().convert(stdout)) {
        final Object? e;
        try {
          e = jsonDecode(line);
        } catch (_) {
          continue;
        }
        if (e is! Map) continue;
        final item = e['item'] ?? e['msg'];
        if (e['type'] == 'item.completed' && item is Map) {
          if (item['type'] == 'agent_message' || item['item_type'] == 'assistant_message') {
            text = (item['text'] ?? item['message'])?.toString() ?? text;
          }
        } else if (e['type'] == 'error' || e['type'] == 'turn.failed') {
          final m = e['message'] ?? (e['error'] is Map ? e['error']['message'] : e['error']);
          error = m?.toString() ?? error;
        }
      }
    case SubTool.copilot:
      if (ok) text = stdout.trim();
  }
  if (text != null && text.trim().isNotEmpty) return text.trim();
  final why = error ?? (detail.isEmpty ? 'o programa não respondeu' : detail);
  if (tool == SubTool.gemini && '$why $stderr'.toLowerCase().contains('no longer supported')) {
    throw const SubscriptionFailure(geminiDiscontinued);
  }
  if (_needsSignIn(why)) {
    throw SubscriptionFailure(
        'O ${tool.tool} pede login. Abra um terminal, digite "${tool.signIn}" e entre com a sua conta uma vez.');
  }
  throw SubscriptionFailure('${tool.tool}: $why');
}

/// O Google parou de aceitar o Gemini CLI em contas pessoais (manda usar o Antigravity).
const geminiDiscontinued =
    'O Google não aceita mais o Gemini CLI em contas pessoais gratuitas. Use uma chave de API do Gemini em Configurações > Modelos de IA.';

bool _needsSignIn(String text) {
  final t = text.toLowerCase();
  return t.contains('login') ||
      t.contains('log in') ||
      t.contains('sign in') ||
      t.contains('not authenticated') ||
      t.contains('unauthorized') ||
      t.contains('authentication') ||
      t.contains('api key');
}

Map<String, dynamic>? _lastJson(String out) {
  final s = out.trim();
  if (s.isEmpty) return null;
  try {
    final j = jsonDecode(s);
    if (j is Map<String, dynamic>) return j;
  } catch (_) {}
  // Algumas versões escrevem avisos antes do JSON: pega o último objeto inteiro.
  final start = s.lastIndexOf('\n{');
  if (start >= 0) {
    try {
      final j = jsonDecode(s.substring(start + 1));
      if (j is Map<String, dynamic>) return j;
    } catch (_) {}
  }
  return null;
}

String _lastLine(String s) {
  final lines = [
    for (final l in const LineSplitter().convert(s))
      if (l.trim().isNotEmpty) l.trim(),
  ];
  if (lines.isEmpty) return '';
  final l = lines.last;
  return l.length > 300 ? '${l.substring(0, 300)}…' : l;
}

/// Roda um programa escondido, com a entrada padrão e um tempo máximo.
/// No Windows, um atalho .cmd do npm roda pelo cmd e a árvore toda é encerrada no fim.
Future<Process> _start(FoundTool exe, List<String> args) {
  final env = <String, String>{'NO_COLOR': '1', 'CLAUDECODE': ''};
  // O Node do npm fica na mesma pasta do atalho: ela vai primeiro no PATH.
  final dir = File(exe.path).parent.path;
  final sep = Platform.isWindows ? ';' : ':';
  final path = Platform.environment['PATH'] ?? Platform.environment['Path'] ?? '';
  env[Platform.isWindows ? 'Path' : 'PATH'] = '$dir$sep$path';
  return Process.start(exe.path, args,
      workingDirectory: subscriptionWorkdir().path,
      environment: env,
      runInShell: exe.isShim);
}

Future<void> _killTree(Process p) async {
  if (Platform.isWindows) {
    try {
      await Process.run('taskkill', ['/T', '/F', '/PID', '${p.pid}']);
    } catch (_) {}
  }
  p.kill();
}

/// Uma resposta pela assinatura.
Future<String> askSubscription(SubTool tool, String prompt,
    {String model = '', Duration timeout = const Duration(minutes: 3)}) async {
  final exe = ToolFinder().find(tool);
  if (exe == null) {
    throw SubscriptionFailure(
        'O ${tool.tool} não está instalado. Instale com: ${tool.install}');
  }
  final Process p;
  try {
    p = await _start(exe, subscriptionArgs(tool, model: model));
  } catch (e) {
    throw SubscriptionFailure('Não foi possível abrir o ${tool.tool}: $e');
  }
  final out = p.stdout.transform(utf8.decoder).join();
  final err = p.stderr.transform(utf8.decoder).join();
  p.stdin.add(utf8.encode(prompt));
  await p.stdin.close();
  final int code;
  try {
    code = await p.exitCode.timeout(timeout);
  } on TimeoutException {
    await _killTree(p);
    throw SubscriptionFailure('O ${tool.tool} demorou demais para responder.');
  }
  return parseSubscriptionReply(tool, await out, await err, code == 0);
}

// ---------------------------------------------------------------------------
// Uso do plano do Codex (o mesmo dado do /status do Codex)

/// Uma janela de uso: quanto já foi gasto e quando zera.
class PlanWindow {
  const PlanWindow(this.usedPct, this.resetsAt, {this.days});

  final double usedPct;
  final DateTime resetsAt;

  /// Duração da janela em dias, quando o programa informa (7 = semana, 30 = mês).
  final int? days;
}

class PlanUsage {
  const PlanUsage({this.fiveHour, this.week, this.planType, required this.at});

  final PlanWindow? fiveHour;
  final PlanWindow? week;
  final String? planType;
  final DateTime at;
}

/// Lê a resposta de `account/rateLimits/read`. As duas janelas não vêm com
/// nome: a de até um dia é a de 5 horas, a outra é a da semana.
PlanUsage? parseCodexLimits(Object? result, {DateTime? now}) {
  if (result is! Map) return null;
  final limits = result['rateLimits'];
  if (limits is! Map) return null;
  PlanWindow? five, week;
  for (final key in const ['primary', 'secondary']) {
    final w = limits[key];
    if (w is! Map) continue;
    final used = w['usedPercent'], resets = w['resetsAt'];
    if (used is! num || resets is! num) continue;
    final mins = w['windowDurationMins'];
    final win = PlanWindow(used.toDouble().clamp(0, 100).toDouble(),
        DateTime.fromMillisecondsSinceEpoch((resets * 1000).round()),
        days: mins is int && mins > 24 * 60 ? (mins / (24 * 60)).round() : null);
    if (mins is int && mins <= 24 * 60) {
      five = win;
    } else {
      week = win;
    }
  }
  if (five == null && week == null) return null;
  final plan = limits['planType'];
  return PlanUsage(
      fiveHour: five,
      week: week,
      planType: plan is String && plan.isNotEmpty ? plan : null,
      at: now ?? DateTime.now());
}

/// Pergunta ao próprio Codex quanto do plano já foi usado: abre o
/// `codex app-server` por no máximo 15 segundos, faz uma pergunta e fecha.
/// Nada é instalado nem gravado. Null quando o Codex não está instalado, não
/// tem login ou não respondeu.
Future<PlanUsage?> readCodexUsage({Duration timeout = const Duration(seconds: 15)}) async {
  final exe = ToolFinder().find(SubTool.codex);
  if (exe == null) return null;
  final Process p;
  try {
    p = await _start(exe, const ['app-server']);
  } catch (_) {
    return null;
  }
  final answer = Completer<Object?>();
  var read = 0;
  final sub = p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
    read += line.length;
    if (read > 2 * 1024 * 1024 && !answer.isCompleted) answer.complete(null);
    try {
      final m = jsonDecode(line);
      if (m is Map && m['id'] == 2 && !answer.isCompleted) answer.complete(m['result']);
    } catch (_) {}
  }, onDone: () {
    if (!answer.isCompleted) answer.complete(null);
  });
  p.stderr.drain<void>();
  try {
    p.stdin.writeln(jsonEncode({
      'id': 1,
      'method': 'initialize',
      'params': {
        'clientInfo': {'name': 'stephanie', 'version': kAppVersion}
      }
    }));
    p.stdin.writeln(jsonEncode({'method': 'initialized'}));
    p.stdin.writeln(jsonEncode({'id': 2, 'method': 'account/rateLimits/read'}));
    await p.stdin.flush();
    final result = await answer.future.timeout(timeout, onTimeout: () => null);
    return parseCodexLimits(result);
  } catch (_) {
    return null;
  } finally {
    await sub.cancel();
    try {
      await p.stdin.close();
    } catch (_) {}
    await _killTree(p);
  }
}

// ---------------------------------------------------------------------------
// Instalar e entrar com a conta, com um clique

/// O npm do Node.js, se houver.
String? _npm() {
  final dirs = [
    ...?(Platform.environment['PATH'] ?? Platform.environment['Path'])?.split(Platform.isWindows ? ';' : ':'),
    if (Platform.isWindows) ...[
      '${Platform.environment['ProgramFiles'] ?? r'C:\Program Files'}\\nodejs',
    ] else ...['/usr/local/bin', '/usr/bin'],
  ];
  for (final d in dirs) {
    if (d.trim().isEmpty) continue;
    final c = Platform.isWindows ? '${d.trim()}\\npm.cmd' : '${d.trim()}/npm';
    if (File(c).existsSync()) return c;
  }
  return null;
}

/// Para os testes: troca a instalação de verdade.
Future<String?> Function(SubTool tool, void Function(String) status)? subscriptionInstallOverride;

/// Instala o programa oficial pelo instalador da própria empresa, escondido.
/// Sem o Node.js, instala o Node.js antes (winget, no Windows). Devolve null
/// quando deu certo, ou o motivo.
Future<String?> installSubscriptionTool(SubTool tool, void Function(String) status) async {
  if (subscriptionInstallOverride != null) return subscriptionInstallOverride!(tool, status);
  try {
    if (tool == SubTool.claude) {
      status('Baixando o Claude Code…');
      final r = Platform.isWindows
          ? await Process.run('powershell',
              ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', 'irm https://claude.ai/install.ps1 | iex'])
          : await Process.run('bash', ['-c', 'curl -fsSL https://claude.ai/install.sh | bash']);
      if (r.exitCode != 0) return _why(r);
    } else {
      var npm = _npm();
      if (npm == null) {
        if (!Platform.isWindows) return 'Instale o Node.js primeiro (nodejs.org).';
        status('Instalando o Node.js… O Windows pode pedir permissão.');
        final r = await Process.run('winget', [
          'install', '--id', 'OpenJS.NodeJS.LTS', '-e', '--silent',
          '--accept-package-agreements', '--accept-source-agreements',
        ]);
        npm = _npm();
        if (npm == null) return r.exitCode == 0 ? 'Reinicie a Stephanie para terminar.' : _why(r);
      }
      status('Instalando o ${tool.tool}…');
      final pkg = tool.install.split(' ').last;
      final r = await Process.run(npm, ['install', '-g', pkg], runInShell: Platform.isWindows);
      if (r.exitCode != 0) return _why(r);
    }
  } catch (e) {
    return '$e';
  }
  return ToolFinder().find(tool) == null ? 'A instalação terminou, mas o ${tool.tool} não foi encontrado.' : null;
}

String _why(ProcessResult r) {
  final t = _lastLine('${r.stderr}'.trim().isNotEmpty ? '${r.stderr}' : '${r.stdout}');
  return t.isEmpty ? 'código ${r.exitCode}' : t;
}

/// Para os testes: não abre janela nenhuma.
Future<bool> Function(SubTool tool)? subscriptionSignInOverride;

/// Abre um terminal com o login do programa (a pessoa entra no navegador uma vez).
Future<bool> openSubscriptionSignIn(SubTool tool) async {
  if (subscriptionSignInOverride != null) return subscriptionSignInOverride!(tool);
  final exe = ToolFinder().find(tool);
  if (exe == null) return false;
  final cmd = tool.signIn.split(' ');
  final args = [exe.path, ...cmd.skip(1)];
  try {
    if (Platform.isWindows) {
      // Start-Process abre uma janela de terminal própria para o login.
      String q(String v) => "'${v.replaceAll("'", "''")}'";
      final argList = args.skip(1).toList();
      await Process.run('powershell', [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-Command',
        'Start-Process -FilePath ${q(exe.path)} -WorkingDirectory ${q(subscriptionWorkdir().path)}'
            '${argList.isEmpty ? '' : ' -ArgumentList ${argList.map(q).join(',')}'}',
      ]);
    } else {
      final line = args.map((a) => "'${a.replaceAll("'", "'\\''")}'").join(' ');
      for (final term in const ['x-terminal-emulator', 'gnome-terminal', 'konsole', 'xterm']) {
        try {
          await Process.start(term, term == 'gnome-terminal' ? ['--', 'sh', '-c', line] : ['-e', 'sh', '-c', line],
              mode: ProcessStartMode.detached);
          return true;
        } catch (_) {}
      }
      return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

// ---------------------------------------------------------------------------
// Já entrou com a conta?

/// Para os testes: troca a verificação de verdade.
Future<bool?> Function(SubTool tool)? subscriptionLoginOverride;

/// Pergunta ao programa se já entrou com a conta. true/false, ou null quando
/// ele não sabe dizer (aí a Stephanie não marca nada). Não lê senha nem token:
/// usa o comando de status do próprio programa ou só vê se o arquivo de login existe.
Future<bool?> subscriptionLoggedIn(SubTool tool) async {
  if (subscriptionLoginOverride != null) return subscriptionLoginOverride!(tool);
  final exe = ToolFinder().find(tool);
  if (exe == null) return null;
  final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
  switch (tool) {
    case SubTool.claude:
    case SubTool.codex:
      try {
        final p = await _start(exe, tool == SubTool.claude ? const ['auth', 'status'] : const ['login', 'status']);
        p.stdin.close();
        final out = StringBuffer();
        final a = p.stdout.transform(const SystemEncoding().decoder).forEach(out.write);
        final b = p.stderr.transform(const SystemEncoding().decoder).forEach(out.write);
        final code = await p.exitCode.timeout(const Duration(seconds: 20), onTimeout: () async {
          await _killTree(p);
          return -1;
        });
        await Future.wait([a, b]).timeout(const Duration(seconds: 2), onTimeout: () => const []);
        if (code == -1) return null;
        final t = out.toString().toLowerCase();
        if (tool == SubTool.claude) {
          if (t.contains('"loggedin": true') || t.contains('"loggedin":true')) return true;
          if (t.contains('"loggedin": false') || t.contains('"loggedin":false')) return false;
          return null;
        }
        if (t.contains('not logged in')) return false;
        if (t.contains('logged in')) return true;
        return null;
      } catch (_) {
        return null;
      }
    case SubTool.gemini:
      if ((Platform.environment['GEMINI_API_KEY'] ?? '').isNotEmpty) return true;
      return File('$home${Platform.pathSeparator}.gemini${Platform.pathSeparator}oauth_creds.json').existsSync() ? true : null;
    case SubTool.copilot:
      if ((Platform.environment['COPILOT_GITHUB_TOKEN'] ?? '').isNotEmpty ||
          (Platform.environment['GH_TOKEN'] ?? '').isNotEmpty ||
          (Platform.environment['GITHUB_TOKEN'] ?? '').isNotEmpty) {
        return true;
      }
      return null;
  }
}

// ---------------------------------------------------------------------------
// Uso do plano do Claude: o próprio Claude Code responde "/usage"

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// "resets Dec 16, 3am" / "resets 3:30pm" / "resets Dec 19, 10am (Europe/London)".
DateTime? _claudeReset(String line, DateTime now) {
  final m = RegExp(r'resets\s+(?:([A-Za-z]{3})[a-z]*\s+(\d{1,2}),?\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)', caseSensitive: false)
      .firstMatch(line);
  if (m == null) return null;
  var h = int.parse(m.group(3)!) % 12;
  if (m.group(5)!.toLowerCase() == 'pm') h += 12;
  final min = int.tryParse(m.group(4) ?? '') ?? 0;
  final mon = m.group(1) == null ? null : _months[m.group(1)!.toLowerCase()];
  final day = int.tryParse(m.group(2) ?? '');
  if (mon == null || day == null) {
    var d = DateTime(now.year, now.month, now.day, h, min);
    if (d.isBefore(now)) d = d.add(const Duration(days: 1));
    return d;
  }
  var d = DateTime(now.year, mon, day, h, min);
  if (d.isBefore(now.subtract(const Duration(days: 2)))) d = DateTime(now.year + 1, mon, day, h, min);
  return d;
}

/// Lê o texto do "/usage" do Claude Code: "Current session: 30% used … resets …"
/// e "Current week (all models): 64% used … resets …".
PlanUsage? parseClaudeUsage(String text, {DateTime? now}) {
  final at = now ?? DateTime.now();
  PlanWindow? five, week;
  for (final line in text.split('\n')) {
    final l = line.trim();
    final pct = RegExp(r'(\d{1,3}(?:\.\d+)?)%\s*used', caseSensitive: false).firstMatch(l);
    if (pct == null) continue;
    final used = double.parse(pct.group(1)!).clamp(0, 100).toDouble();
    final reset = _claudeReset(l, at) ?? at;
    final low = l.toLowerCase();
    if (low.startsWith('current session')) {
      five = PlanWindow(used, reset);
    } else if (low.startsWith('current week (all') || (week == null && low.startsWith('current week'))) {
      week = PlanWindow(used, reset, days: 7);
    }
  }
  if (five == null && week == null) return null;
  final plan = RegExp(r'\b(Max|Pro|Team|Enterprise)\b').firstMatch(text)?.group(1);
  return PlanUsage(fiveHour: five, week: week, planType: plan, at: at);
}

/// Pergunta ao próprio Claude Code o uso do plano ("/usage"). Não gasta o
/// plano, não lê token e não muda configuração. Null quando não deu.
Future<PlanUsage?> readClaudeUsage({Duration timeout = const Duration(seconds: 60)}) async {
  final exe = ToolFinder().find(SubTool.claude);
  if (exe == null) return null;
  Process p;
  try {
    p = await _start(exe, const [
      '-p', '--output-format', 'json', '--setting-sources', '', '--strict-mcp-config',
      '--no-session-persistence', '--tools', '',
    ]);
  } catch (_) {
    return null;
  }
  try {
    p.stdin.write('/usage');
    await p.stdin.close();
    final out = StringBuffer();
    final a = p.stdout.transform(utf8.decoder).forEach(out.write);
    final b = p.stderr.drain<void>();
    await p.exitCode.timeout(timeout);
    await Future.wait([a, b]).timeout(const Duration(seconds: 2), onTimeout: () => const []);
    final t = out.toString();
    final j = jsonDecode(t.substring(t.indexOf('{')));
    if (j is! Map || j['is_error'] == true) return null;
    return parseClaudeUsage('${j['result'] ?? ''}');
  } catch (_) {
    await _killTree(p);
    return null;
  }
}
