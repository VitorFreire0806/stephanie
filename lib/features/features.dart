import 'dart:async';
import 'dart:io';

import '../actions/budget.dart';
import '../ai/agent.dart';
import '../ai/ai_models.dart';
import '../ai/chat_session.dart';
import '../ai/tools.dart';
import '../app_state.dart';
import '../knowledge/knowledge_base.dart';
import '../services/server_probe.dart';
import '../system/secret_store.dart';
import '../voice/neural_voices.dart';
import 'action_log.dart';
import 'agenda.dart';
import 'clients.dart';
import 'email.dart';
import 'memory.dart';
import 'memory_connectors.dart';
import 'routines.dart';
import 'screen.dart';
import 'sites.dart';

export 'action_log.dart';
export 'agenda.dart';
export 'clients.dart';
export 'email.dart';
export 'memory.dart';
export 'memory_connectors.dart';
export 'routines.dart';
export 'sites.dart';

/// Recursos da versão 1.1: memória, sites, e-mail, agenda própria, clientes,
/// rotinas, registro de ações, resumo do dia e opções da área de trabalho.
class Features {
  Features(this.app);

  final AppController app;
  void _changed() => app.changed();

  late final MemoryStore memory = MemoryStore(_changed)
    ..onFact = (f) => connectors.onFact(f.text, [for (final x in memory.facts) x.text], memory.instructions);

  /// Obsidian, Graphiti e Code Graph.
  late final connectors = MemoryConnectors(_changed);
  late final agenda = LocalAgenda(_changed);
  late final clients = ClientBook(_changed);

  final sites = <SiteConfig>[];
  late final siteMonitor = SiteMonitor(() => sites);

  final emailAccounts = <EmailAccount>[];

  /// Não lidos por conta, da última leitura (para o card e o resumo).
  final unreadCount = <String, int>{};

  final routines = <Routine>[];
  late final scheduler = RoutineScheduler(() => routines, runRoutine);

  final actionLog = ActionLog();

  /// Instalador das vozes neurais locais (Kokoro e Piper).
  final neuralVoices = NeuralVoiceInstaller();

  // ---- Resumo do dia
  bool briefingEnabled = true;
  bool briefingSpeak = true;
  int briefingHour = 8;
  int briefingMinute = 30;

  /// Como a assistente chama a pessoa no resumo ("Bom dia, Vitor").
  String userName = '';
  String lastBriefingDay = '';

  // ---- Área de trabalho (Windows)
  bool trayEnabled = true;
  bool closeToTray = true;
  String hotkey = 'ctrl+space';

  /// Ao apertar o atalho, já começa a ouvir.
  bool hotkeyListens = false;
  bool trayHintShown = false;

  // ---- Voz
  /// Falar por cima interrompe a assistente (no modo conversa).
  bool bargeIn = true;

  // ---- Papel da assistente
  /// 'auto', 'coordinator' (conversa e delega) ou 'full' (faz tudo sozinha).
  String assistantRole = 'auto';

  /// Modelo forte (normalmente na nuvem) para o trabalho pesado: é o padrão
  /// dos projetos e do projeto embutido "Geral".
  String? heavyModelId;

  AiModelConfig? get heavyModel =>
      app.models.where((m) => m.id == heavyModelId).firstOrNull;

  /// O modelo roda neste computador (Ollama, LM Studio…)?
  static bool isLocalModel(AiModelConfig m) {
    final u = m.url.toLowerCase();
    return u.contains('localhost') || u.contains('127.0.0.1') || u.contains('[::1]');
  }

  /// Modelo pequeno (até ~4 bilhões de parâmetros), pelo nome: llama3.2:1b,
  /// qwen2.5:3b, gemma3:270m, phi-mini…
  static bool isSmallModel(AiModelConfig m) {
    final n = m.model.toLowerCase();
    final b = RegExp(r'(?:^|[:\-_ ])(\d+(?:\.\d+)?)\s*b\b').firstMatch(n);
    if (b != null) return double.parse(b[1]!) <= 4;
    return RegExp(r'(?:^|[:\-_ ])\d+m\b|mini|tiny|small').hasMatch(n);
  }

  /// A assistente está como coordenadora agora? No automático, sim quando o
  /// modelo dela é local (leve) e há um modelo mais forte para delegar.
  bool get coordinatorMode {
    if (assistantRole == 'coordinator') return true;
    if (assistantRole == 'full') return false;
    final main = app.activeModel;
    if (main == null || !isLocalModel(main)) return false;
    // Modelo pequeno (1b, 3b…) se perde com dezenas de ferramentas: fica
    // com o conjunto enxuto mesmo sem modelo forte para delegar.
    if (isSmallModel(main)) return true;
    final heavy = heavyModel;
    final strongerProject = app.chat.projects.any((p) => p.modelId != null && p.modelId != main.id);
    return (heavy != null && heavy.id != main.id) || strongerProject;
  }

  /// Projeto embutido para delegar sem precisar criar projetos.
  late final generalProject = Project(
      id: kGeneralProjectId,
      name: 'Geral',
      notes: 'Tarefas gerais da Tech Lab que pedem um modelo forte: escrever, analisar, calcular, '
          'pesquisar nos documentos, cuidar de e-mails, servidores e orçamentos.');

  /// Projetos para onde dá para delegar (os criados e, com modelo pesado, o Geral).
  List<Project> get delegationTargets => [
        if (heavyModel != null) generalProject,
        ...app.chat.projects,
      ];

  // ---- Conhecimento
  bool semanticSearch = false;
  String embedModel = 'embeddinggemma';

  void load(Map<String, dynamic>? j) {
    if (j == null) return;
    memory.load(j['memory'] as Map<String, dynamic>?);
    connectors.load(j['memoryConnectors'] as Map<String, dynamic>?);
    agenda.load(j['agenda'] as Map<String, dynamic>?, SecretStore.reveal);
    clients.load(j['clients'] as Map<String, dynamic>?);
    sites
      ..clear()
      ..addAll([
        for (final s in (j['sites'] as List? ?? const []))
          SiteConfig.fromJson(s as Map<String, dynamic>)
      ]);
    emailAccounts
      ..clear()
      ..addAll([
        for (final e in (j['email'] as List? ?? const []))
          EmailAccount.fromJson(e as Map<String, dynamic>, SecretStore.reveal)
      ]);
    routines
      ..clear()
      ..addAll([
        for (final r in (j['routines'] as List? ?? const []))
          Routine.fromJson(r as Map<String, dynamic>)
      ]);
    final b = j['briefing'] as Map<String, dynamic>? ?? const {};
    briefingEnabled = b['enabled'] as bool? ?? true;
    briefingSpeak = b['speak'] as bool? ?? true;
    briefingHour = b['hour'] as int? ?? 8;
    briefingMinute = b['minute'] as int? ?? 30;
    userName = b['userName'] as String? ?? '';
    lastBriefingDay = b['last'] as String? ?? '';
    final d = j['desktop'] as Map<String, dynamic>? ?? const {};
    trayEnabled = d['tray'] as bool? ?? true;
    closeToTray = d['closeToTray'] as bool? ?? true;
    hotkey = d['hotkey'] as String? ?? 'ctrl+space';
    hotkeyListens = d['hotkeyListens'] as bool? ?? false;
    trayHintShown = d['trayHintShown'] as bool? ?? false;
    bargeIn = j['bargeIn'] as bool? ?? true;
    semanticSearch = j['semanticSearch'] as bool? ?? false;
    assistantRole = j['assistantRole'] as String? ?? 'auto';
    heavyModelId = j['heavyModel'] as String?;
    embedModel = j['embedModel'] as String? ?? 'embeddinggemma';
  }

  Map<String, dynamic> toJson() => {
        'memory': memory.toJson(),
        'memoryConnectors': connectors.toJson(),
        'agenda': agenda.toJson(SecretStore.protect),
        'clients': clients.toJson(),
        'sites': [for (final s in sites) s.toJson()],
        'email': [for (final e in emailAccounts) e.toJson(SecretStore.protect)],
        'routines': [for (final r in routines) r.toJson()],
        'briefing': {
          'enabled': briefingEnabled,
          'speak': briefingSpeak,
          'hour': briefingHour,
          'minute': briefingMinute,
          'userName': userName,
          'last': lastBriefingDay,
        },
        'desktop': {
          'tray': trayEnabled,
          'closeToTray': closeToTray,
          'hotkey': hotkey,
          'hotkeyListens': hotkeyListens,
          'trayHintShown': trayHintShown,
        },
        'bargeIn': bargeIn,
        'semanticSearch': semanticSearch,
        'assistantRole': assistantRole,
        'heavyModel': heavyModelId,
        'embedModel': embedModel,
      };

  void update(void Function(Features f) change) {
    change(this);
    _changed();
  }

  // -------------------------------------------------------------------------
  // Sites

  void addSite(SiteConfig s) {
    sites.add(s);
    _changed();
    if (app.live) siteMonitor.check(s);
  }

  void removeSite(String id) {
    sites.removeWhere((s) => s.id == id);
    siteMonitor.forget(id);
    _changed();
  }

  // -------------------------------------------------------------------------
  // E-mail

  void saveEmailAccount(EmailAccount a) {
    final i = emailAccounts.indexWhere((e) => e.id == a.id);
    if (i >= 0) {
      emailAccounts[i] = a;
    } else {
      emailAccounts.add(a);
    }
    _changed();
  }

  void removeEmailAccount(String id) {
    emailAccounts.removeWhere((e) => e.id == id);
    unreadCount.remove(id);
    _changed();
  }

  EmailAccount? _account(String? name) {
    if (emailAccounts.isEmpty) return null;
    final n = (name ?? '').toLowerCase().trim();
    if (n.isEmpty) return emailAccounts.first;
    return emailAccounts
            .where((a) =>
                a.name.toLowerCase().contains(n) || a.user.toLowerCase().contains(n))
            .firstOrNull ??
        emailAccounts.first;
  }

  /// Lê os não lidos de todas as contas (para o resumo e o card).
  Future<Map<String, List<EmailSummary>>> unreadMail({int limit = 5}) async {
    final out = <String, List<EmailSummary>>{};
    await Future.wait(emailAccounts.map((a) async {
      try {
        final list = await EmailService(a)
            .recent(limit: limit, unreadOnly: true, days: 7)
            .timeout(const Duration(seconds: 25));
        out[a.name.isEmpty ? a.user : a.name] = list;
        unreadCount[a.id] = list.length;
      } catch (_) {}
    }));
    return out;
  }

  // -------------------------------------------------------------------------
  // Rotinas e comandos

  void saveRoutine(Routine r) {
    final i = routines.indexWhere((o) => o.id == r.id);
    if (i >= 0) {
      routines[i] = r;
    } else {
      routines.add(r);
    }
    _changed();
  }

  void removeRoutine(String id) {
    routines.removeWhere((r) => r.id == id);
    _changed();
  }

  /// Roda um comando no servidor e guarda no registro de ações.
  Future<(int, String)> runOnServer(ServerConfig s, String command,
      {String kind = 'servidor',
      String origin = 'conversa',
      Duration timeout = const Duration(minutes: 2)}) async {
    try {
      final (code, out) = await runSshCommand(s, command, timeout: timeout);
      actionLog.add(ActionEntry(
          time: DateTime.now(),
          kind: kind,
          target: s.name,
          command: command,
          ok: code == 0,
          exitCode: code,
          output: out,
          origin: origin));
      return (code, out);
    } catch (e) {
      actionLog.add(ActionEntry(
          time: DateTime.now(),
          kind: kind,
          target: s.name,
          command: command,
          ok: false,
          output: '$e',
          origin: origin));
      rethrow;
    }
  }

  /// Executa uma rotina (chamado pelo relógio ou pelo botão "Rodar agora").
  Future<(bool, String)> runRoutine(Routine r) async {
    (bool, String) result;
    try {
      switch (r.action) {
        case RoutineAction.briefing:
          await onBriefing?.call(await briefingText(), true);
          result = (true, 'Resumo apresentado.');
        case RoutineAction.checkSites:
          await siteMonitor.checkAll();
          final down = sites
              .where((s) => siteMonitor.statusOf(s.id)?.online == false)
              .map((s) => s.name)
              .toList();
          result = down.isEmpty
              ? (true, 'Todos os ${sites.length} sites no ar.')
              : (false, 'Fora do ar: ${down.join(', ')}');
        case RoutineAction.command:
        case RoutineAction.publish:
        case RoutineAction.backup:
          final s = app.servers.where((x) => x.id == r.serverId).firstOrNull;
          if (s == null) {
            result = (false, 'O servidor da rotina não existe mais.');
            break;
          }
          final cmd = switch (r.action) {
            RoutineAction.publish => s.publishCommand,
            RoutineAction.backup => s.backupCommand,
            _ => r.command,
          };
          if (cmd.trim().isEmpty) {
            result = (false, 'O servidor ${s.name} não tem esse comando configurado.');
            break;
          }
          final (code, out) = await runOnServer(s, cmd,
              kind: r.action == RoutineAction.command ? 'rotina' : r.action.name,
              origin: 'rotina: ${r.name}',
              timeout: const Duration(minutes: 30));
          final last = out.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull ?? '';
          result = (code == 0, code == 0 ? 'Concluída. $last' : 'Falhou (código $code). $last');
      }
    } catch (e) {
      result = (false, 'Erro: $e');
    }
    r
      ..lastRun = DateTime.now()
      ..lastOk = result.$1
      ..lastMessage = result.$2;
    _changed();
    onRoutineDone?.call(r, result.$1, result.$2);
    return result;
  }

  /// A tela mostra o resultado (e avisa falhas).
  void Function(Routine r, bool ok, String message)? onRoutineDone;

  /// A tela apresenta o resumo (mostra na conversa e, se pedir, fala).
  Future<void> Function(String text, bool speak)? onBriefing;

  // -------------------------------------------------------------------------
  // Resumo do dia

  static const _weekdays = ['segunda-feira', 'terça-feira', 'quarta-feira', 'quinta-feira', 'sexta-feira', 'sábado', 'domingo'];
  static const _months = ['janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro'];

  static String todayKey([DateTime? d]) {
    final n = d ?? DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  /// Já está na hora do resumo de hoje e ele ainda não foi dado?
  bool briefingDue(DateTime now, {bool atStartup = false}) {
    if (!briefingEnabled || lastBriefingDay == todayKey(now)) return false;
    final minutes = now.hour * 60 + now.minute;
    final target = briefingHour * 60 + briefingMinute;
    // Ao abrir o app: qualquer hora entre as 5h e o meio-dia, depois do horário.
    if (atStartup) return now.hour >= 5 && now.hour < 12 && minutes >= target - 180;
    return minutes == target;
  }

  void markBriefingDone() {
    lastBriefingDay = todayKey();
    _changed();
  }

  /// Monta o resumo do dia, sem precisar do modelo de IA (rápido e offline).
  Future<String> briefingText({DateTime? now}) async {
    final n = now ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final greeting = n.hour < 12 ? 'Bom dia' : (n.hour < 19 ? 'Boa tarde' : 'Boa noite');
    final who = userName.trim().isEmpty ? '' : ', ${userName.trim()}';
    final parts = <String>[
      '$greeting$who! Hoje é ${_weekdays[n.weekday - 1]}, ${n.day} de ${_months[n.month - 1]}.',
    ];

    // Agenda
    final failed = <String>[];
    final events = app.live || app.calendars.isEmpty
        ? await agendaForDay(app, n, failed: failed)
            .timeout(const Duration(seconds: 25), onTimeout: () => const [])
        : agenda.forDay(n);
    final upcoming = events.where((e) => e.allDay || e.start.isAfter(n.subtract(const Duration(minutes: 30)))).toList();
    if (app.calendars.isEmpty && agenda.events.isEmpty) {
      // sem agenda conectada: não fala nada
    } else if (upcoming.isEmpty) {
      parts.add('Você não tem compromissos hoje.');
    } else {
      final list = upcoming.take(4).map((e) =>
          e.allDay ? e.title : '${e.title} às ${two(e.start.hour)}:${two(e.start.minute)}');
      parts.add(upcoming.length == 1
          ? 'Você tem um compromisso: ${list.first}.'
          : 'Você tem ${upcoming.length} compromissos: ${list.join('; ')}.');
    }

    // Tarefas
    final pending = app.tasks.where((t) => !t.done).toList();
    if (pending.isNotEmpty) {
      final top = pending.take(3).map((t) => t.text).join('; ');
      parts.add(pending.length == 1
          ? 'Uma tarefa pendente: $top.'
          : '${pending.length} tarefas pendentes${pending.length > 3 ? ', entre elas' : ''}: $top.');
    }

    // Servidores
    if (app.servers.isNotEmpty) {
      final down = <String>[], warn = <String>[];
      for (final s in app.servers) {
        final st = app.serverMonitor.statusOf(s.id);
        if (st == null) continue;
        if (!st.online) {
          down.add(s.name);
        } else if ((st.diskFraction ?? 0) >= 0.9) {
          warn.add('${s.name} com o disco em ${((st.diskFraction ?? 0) * 100).round()}%');
        }
      }
      if (down.isNotEmpty) {
        parts.add('Atenção: fora do ar: ${down.join(', ')}.');
      } else {
        parts.add(app.servers.length == 1
            ? 'O servidor está no ar.'
            : 'Os ${app.servers.length} servidores estão no ar.');
      }
      if (warn.isNotEmpty) parts.add('${warn.join('; ')}.');
    }

    // Sites
    if (sites.isNotEmpty) {
      final issues = <String>[];
      for (final s in sites) {
        final st = siteMonitor.statusOf(s.id);
        if (st == null) continue;
        final name = s.name.isEmpty ? s.host : s.name;
        if (!st.online) issues.add('$name está fora do ar');
        if ((st.sslDays ?? 999) <= 14) issues.add('o certificado de $name vence em ${st.sslDays} dias');
        if ((st.domainDays ?? 999) <= 30) issues.add('o domínio de $name vence em ${st.domainDays} dias');
      }
      parts.add(issues.isEmpty
          ? (sites.length == 1 ? 'O site está no ar.' : 'Os ${sites.length} sites estão no ar.')
          : 'Sites: ${issues.join('; ')}.');
    }

    // E-mails
    if (emailAccounts.isNotEmpty && app.live) {
      final mail = await unreadMail(limit: 20);
      final total = mail.values.fold(0, (a, l) => a + l.length);
      if (total == 0) {
        parts.add('Nenhum e-mail novo.');
      } else {
        final senders = mail.values
            .expand((l) => l)
            .take(3)
            .map((m) => m.from.replaceAll(RegExp(r'\s*<[^>]*>'), '').replaceAll('"', '').trim())
            .toSet()
            .join(', ');
        parts.add(total == 1
            ? 'Um e-mail novo, de $senders.'
            : '$total e-mails não lidos nos últimos dias, de $senders e outros.');
      }
    }

    // Rotinas de hoje
    final todayRoutines = routines
        .where((r) => r.enabled && r.days.contains(n.weekday) && (r.hour * 60 + r.minute) > n.hour * 60 + n.minute)
        .toList();
    if (todayRoutines.isNotEmpty) {
      parts.add('Mais tarde rodam: ${todayRoutines.map((r) => '${r.name} às ${r.time}').join('; ')}.');
    }
    final failedRoutines = routines.where((r) => r.lastOk == false && r.lastRun != null && n.difference(r.lastRun!).inHours < 24).toList();
    if (failedRoutines.isNotEmpty) {
      parts.add('Falharam nas últimas 24 horas: ${failedRoutines.map((r) => r.name).join(', ')}.');
    }
    if (failed.isNotEmpty) parts.add('(Não consegui abrir a agenda ${failed.join(', ')}.)');
    return parts.join(' ');
  }

  // -------------------------------------------------------------------------
  // Contexto e ferramentas

  /// Texto que entra no começo de cada conversa (memória).
  String? context() => memory.context();

  /// Caminho dentro da pasta do projeto aberto; null se tentar sair dela
  /// (ex.: "..\\..\\Windows").
  String? _projectPath(String relative, String folder) {
    final base = Directory(folder).absolute.path;
    final rel = relative.trim().replaceAll('/', Platform.pathSeparator);
    if (rel.isEmpty) return base;
    if (File(rel).isAbsolute || rel.contains(':')) return null;
    final full = File('$base${Platform.pathSeparator}$rel').absolute.path;
    final parts = <String>[];
    for (final p in full.split(Platform.pathSeparator)) {
      if (p == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else if (p != '.') {
        parts.add(p);
      }
    }
    final norm = parts.join(Platform.pathSeparator);
    final root = base.endsWith(Platform.pathSeparator) ? base : '$base${Platform.pathSeparator}';
    return norm.toLowerCase().startsWith(root.toLowerCase()) || norm.toLowerCase() == base.toLowerCase()
        ? norm
        : null;
  }

  /// Modelo de IA de um projeto: o escolhido nele, senão o da assistente.
  AiModelConfig? projectModel(Project p) =>
      app.models.where((m) => m.id == p.modelId).firstOrNull ?? heavyModel ?? app.activeModel;

  /// O modelo ativo roda neste computador (Ollama ou servidor local)?
  bool get _localModel {
    final m = app.activeModel;
    if (m == null) return true;
    final u = m.url.toLowerCase();
    return u.contains('localhost') || u.contains('127.0.0.1') || u.contains('[::1]');
  }

  /// Ferramentas. Com [project], são as do trabalhador daquele projeto: a
  /// pasta é a dele e não há como delegar (só a assistente principal delega).
  List<ToolSpec> tools({Project? project}) {
    final folder = project == null
        ? app.chat.workFolder
        : (project.folder.trim().isEmpty ? centralFolder() : project.folder.trim());
    Map<String, dynamic> obj(Map<String, dynamic> props, [List<String> req = const []]) =>
        {'type': 'object', 'properties': props, if (req.isNotEmpty) 'required': req};
    Map<String, dynamic> str(String d) => {'type': 'string', 'description': d};
    Map<String, dynamic> intg(String d) => {'type': 'integer', 'description': d};
    String two(int v) => v.toString().padLeft(2, '0');
    String fmt(DateTime d) => '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';

    return [
      // ---- Conectores de memória
      if (connectors.obsidian.configured) ...[
        ToolSpec(
          name: 'buscar_obsidian',
          description: 'Procura nas notas do Obsidian da pessoa (cofre conectado) e devolve os trechos mais relevantes.',
          parameters: obj({'consulta': str('O que procurar.')}, ['consulta']),
          run: (a) => connectors.obsidian.search('${a['consulta']}'),
        ),
        ToolSpec(
          name: 'criar_nota_obsidian',
          description: 'Cria (ou substitui) uma nota Markdown na pasta Stephanie do cofre do Obsidian. A pessoa aprova antes.',
          parameters: obj({'titulo': str('Título da nota.'), 'conteudo': str('Texto em Markdown.')}, ['titulo', 'conteudo']),
          confirm: (a) => 'Criar a nota "${a['titulo']}" no Obsidian:\n\n${a['conteudo']}',
          run: (a) async => 'Nota salva: ${await connectors.obsidian.writeNote('${a['titulo']}', '${a['conteudo']}')}',
        ),
      ],
      if (connectors.logseq.configured)
        ToolSpec(
          name: 'buscar_logseq',
          description: 'Procura nas notas do Logseq da pessoa (grafo conectado) e devolve os trechos mais relevantes.',
          parameters: obj({'consulta': str('O que procurar.')}, ['consulta']),
          run: (a) => connectors.logseq.search('${a['consulta']}'),
        ),
      if (connectors.mem0.configured)
        ToolSpec(
          name: 'buscar_mem0',
          description: 'Busca na memória de longo prazo guardada no Mem0 (fatos sobre a pessoa, clientes e decisões).',
          parameters: obj({'consulta': str('O que procurar.')}, ['consulta']),
          run: (a) => connectors.mem0.search('${a['consulta']}'),
        ),
      if (connectors.notion.configured)
        ToolSpec(
          name: 'buscar_notion',
          description: 'Procura nas páginas do Notion da pessoa (as compartilhadas com a integração) e devolve título, link e o começo do texto.',
          parameters: obj({'consulta': str('O que procurar.')}, ['consulta']),
          run: (a) => connectors.notion.search('${a['consulta']}'),
        ),
      if (connectors.graphiti.configured)
        ToolSpec(
          name: 'buscar_grafo',
          description: 'Busca fatos no grafo de conhecimento (Graphiti): pessoas, empresas, decisões e como se relacionam ao longo do tempo.',
          parameters: obj({'consulta': str('O que procurar.')}, ['consulta']),
          run: (a) => connectors.graphiti.search('${a['consulta']}'),
        ),
      if (connectors.codeGraph.configured)
        ToolSpec(
          name: 'buscar_no_codigo',
          description: 'Procura no código indexado (Code Graph): onde uma função, classe ou tipo é definido e em quais arquivos aparece.',
          parameters: obj({'simbolo': str('Nome (ou parte do nome) da função, classe ou tipo.')}, ['simbolo']),
          run: (a) => connectors.codeGraph.search('${a['simbolo']}'),
        ),

      // ---- Memória
      if (memory.enabled && memory.autoSave) ...[
        ToolSpec(
          name: 'lembrar',
          description:
              'Guarda um fato duradouro que a pessoa contou e que vale lembrar em conversas futuras '
              '(preferências, clientes, equipamentos, como ela trabalha). Uma frase curta e completa. '
              'Não guarde senhas nem dados sensíveis.',
          parameters: obj({'fato': str('Ex.: "O cliente Padaria Sol prefere contato por WhatsApp."')}, ['fato']),
          run: (a) async {
            final t = '${a['fato']}';
            if (RegExp(r'senha|password|cart[aã]o de cr[eé]dito|\bcvv\b', caseSensitive: false).hasMatch(t)) {
              return 'Não guardo senhas nem dados de cartão na memória.';
            }
            final f = memory.remember(t);
            return f == null ? 'Nada para guardar.' : 'Guardado na memória: ${f.text}';
          },
        ),
        ToolSpec(
          name: 'esquecer',
          description: 'Apaga da memória os fatos que contêm o trecho informado.',
          parameters: obj({'trecho': str('Parte do texto do fato.')}, ['trecho']),
          run: (a) async {
            final n = memory.forget('${a['trecho']}');
            return n == 0 ? 'Nada na memória com "${a['trecho']}".' : 'Esqueci $n fato(s).';
          },
        ),
        ToolSpec(
          name: 'listar_memorias',
          description: 'Lista tudo o que está guardado na memória de longo prazo.',
          parameters: obj({}),
          run: (_) async => memory.facts.isEmpty
              ? 'A memória está vazia.'
              : memory.facts.map((f) => '- ${f.text}').join('\n'),
        ),
      ],

      // ---- Tela
      ToolSpec(
        name: 'ver_tela',
        // Com modelo da nuvem, o print sai do computador: pede licença.
        confirm: _localModel
            ? null
            : (_) => 'Tirar um print da tela e enviar para ${app.activeModel?.name ?? 'o modelo'}?\n\n'
                'Tudo o que estiver visível vai junto (e-mails, conversas, documentos).',
        description:
            'Tira um print da tela do computador e anexa a imagem para você analisar '
            '(ex.: "o que é esse erro?", "o que está aberto?"). Só funciona com modelos que enxergam imagens.',
        parameters: obj({}),
        run: (_) async {
          final img = await captureScreen();
          app.chat.attachImage(img);
          return 'Captura feita. A imagem da tela segue anexada na próxima mensagem.';
        },
      ),

      // ---- Sites
      ToolSpec(
        name: 'ver_sites',
        description:
            'Verifica agora os sites acompanhados: se estão no ar, tempo de resposta, '
            'vencimento do certificado SSL e do domínio.',
        parameters: obj({'site': str('Nome ou endereço de um site (opcional; sem ele, todos).')}),
        run: (a) async {
          if (sites.isEmpty) return 'Nenhum site cadastrado (Configurações > Sites).';
          final q = '${a['site'] ?? ''}'.toLowerCase().trim();
          final list = q.isEmpty
              ? sites
              : sites.where((s) => s.name.toLowerCase().contains(q) || s.url.toLowerCase().contains(q)).toList();
          if (list.isEmpty) return 'Site não encontrado. Cadastrados: ${sites.map((s) => s.name).join(', ')}.';
          final out = <String>[];
          for (final s in list) {
            out.add((await siteMonitor.check(s)).describe(s));
          }
          return out.join('\n');
        },
      ),

      // ---- E-mail
      if (emailAccounts.isNotEmpty) ...[
        ToolSpec(
          name: 'ler_emails',
          description:
              'Lista os e-mails recentes da caixa de entrada (remetente, assunto, data e um número '
              'para abrir). Não marca nada como lido.',
          parameters: obj({
            'quantos': intg('Quantos e-mails (padrão 10, máximo 30).'),
            'so_nao_lidos': {'type': 'boolean', 'description': 'Só os não lidos (padrão: sim).'},
            'conta': str('Nome da conta, se houver mais de uma (opcional).'),
          }),
          run: (a) async {
            final acc = _account(a['conta'] as String?)!;
            final n = ((a['quantos'] as num?)?.toInt() ?? 10).clamp(1, 30);
            final list = await EmailService(acc).recent(limit: n, unreadOnly: a['so_nao_lidos'] != false);
            if (list.isEmpty) return 'Nenhum e-mail ${a['so_nao_lidos'] != false ? 'não lido ' : ''}nos últimos 14 dias.';
            return [
              for (final m in list)
                '#${m.uid} ${m.unread ? '[não lido] ' : ''}${m.date == null ? '' : fmt(m.date!)} · ${m.from} · ${m.subject}'
            ].join('\n');
          },
        ),
        ToolSpec(
          name: 'ler_email',
          description: 'Abre um e-mail pelo número (da lista de ler_emails) e devolve o texto.',
          parameters: obj({'numero': intg('Número do e-mail (#).'), 'conta': str('Conta (opcional).')}, ['numero']),
          run: (a) async {
            final acc = _account(a['conta'] as String?)!;
            final t = await EmailService(acc).read((a['numero'] as num).toInt());
            return t.length > 8000 ? '${t.substring(0, 8000)}…' : t;
          },
        ),
        ToolSpec(
          name: 'criar_rascunho',
          description:
              'Grava um RASCUNHO de e-mail na pasta Rascunhos da conta. Nunca envia: a pessoa revisa e '
              'envia ela mesma pelo programa de e-mail.',
          parameters: obj({
            'para': str('Destinatário.'),
            'assunto': str('Assunto.'),
            'texto': str('Corpo do e-mail.'),
            'responder_numero': intg('Número do e-mail que está sendo respondido (opcional).'),
            'conta': str('Conta (opcional).'),
          }, ['para', 'assunto', 'texto']),
          confirm: (a) => 'Gravar este rascunho (não será enviado):\n\n'
              'Para: ${a['para']}\nAssunto: ${a['assunto']}\n\n${a['texto']}',
          run: (a) async {
            final acc = _account(a['conta'] as String?)!;
            var replyId = '';
            final n = (a['responder_numero'] as num?)?.toInt();
            if (n != null) {
              final list = await EmailService(acc).recent(limit: 50, days: 30);
              replyId = list.where((m) => m.uid == n).firstOrNull?.messageId ?? '';
            }
            final folder = await EmailService(acc).saveDraft(
                to: '${a['para']}', subject: '${a['assunto']}', body: '${a['texto']}', inReplyTo: replyId);
            return 'Rascunho gravado na pasta "$folder" de ${acc.user}. Não foi enviado.';
          },
        ),
      ],

      // ---- Agenda própria
      ToolSpec(
        name: 'criar_compromisso',
        description:
            'Marca um compromisso na agenda (na da Stephanie e, se configurada, na agenda online). '
            'Use a data e hora exatas; confira a data atual com data_hora_atual se precisar.',
        parameters: obj({
          'titulo': str('O que é (ex.: "Reunião com a Padaria Sol").'),
          'inicio': str('Data e hora: "AAAA-MM-DD HH:MM", ou "amanhã 15h", "quinta 9:30".'),
          'duracao_minutos': intg('Duração (padrão 60).'),
          'notas': str('Detalhes (opcional).'),
        }, ['titulo', 'inicio']),
        run: (a) async {
          final when = parseWhen('${a['inicio']}');
          if (when == null) return 'Não entendi a data "${a['inicio']}". Use AAAA-MM-DD HH:MM.';
          final allDay = when.hour == 0 && when.minute == 0 && !'${a['inicio']}'.contains(':');
          final e = LocalEvent(
              id: newId(),
              title: '${a['titulo']}',
              start: when,
              minutes: (a['duracao_minutos'] as num?)?.toInt() ?? 60,
              allDay: allDay,
              notes: '${a['notas'] ?? ''}');
          final warn = await agenda.add(e);
          return 'Compromisso marcado: ${e.title}, ${allDay ? '${two(when.day)}/${two(when.month)} (dia todo)' : fmt(when)}.'
              '${agenda.caldav.configured ? (warn == null ? ' Enviado para a agenda online.' : ' Aviso: $warn') : ''}';
        },
      ),
      ToolSpec(
        name: 'apagar_compromisso',
        description: 'Desmarca um compromisso criado pela Stephanie (pelo trecho do título).',
        parameters: obj({'trecho': str('Parte do título.')}, ['trecho']),
        confirm: (a) => 'Desmarcar o compromisso que contém "${a['trecho']}"?',
        run: (a) async {
          final q = '${a['trecho']}'.toLowerCase();
          final e = agenda.events.where((x) => x.title.toLowerCase().contains(q)).firstOrNull;
          if (e == null) return 'Nenhum compromisso da Stephanie com "${a['trecho']}". (Os das agendas conectadas só se apagam nelas.)';
          final warn = await agenda.remove(e.id);
          return 'Desmarcado: ${e.title} (${fmt(e.start)}).${warn == null ? '' : ' Aviso: $warn'}';
        },
      ),

      // ---- Clientes e documentos
      ToolSpec(
        name: 'listar_clientes',
        description: 'Lista os clientes salvos (ou procura um) com contatos e documentos emitidos.',
        parameters: obj({'busca': str('Nome ou parte do nome (opcional).')}),
        run: (a) async {
          final q = '${a['busca'] ?? ''}'.toLowerCase().trim();
          final list = clients.clients.where((c) => q.isEmpty || c.name.toLowerCase().contains(q)).toList();
          if (list.isEmpty) return q.isEmpty ? 'Nenhum cliente salvo.' : 'Nenhum cliente com "$q".';
          return [
            for (final c in list.take(30))
              '${c.describe()}. Documentos: ${clients.docsOf(c.name).map((d) => '${d.code} (${d.kind.label.toLowerCase()}, ${d.status.label.toLowerCase()})').join(', ').ifEmpty('nenhum')}'
          ].join('\n');
        },
      ),
      ToolSpec(
        name: 'salvar_cliente',
        description: 'Cadastra ou atualiza um cliente (o que não for informado continua como estava).',
        parameters: obj({
          'nome': str('Nome do cliente ou da empresa.'),
          'email': str('E-mail.'),
          'telefone': str('Telefone ou WhatsApp.'),
          'nif': str('NIF, CPF ou CNPJ.'),
          'morada': str('Endereço.'),
          'notas': str('Observações.'),
        }, ['nome']),
        run: (a) async {
          final c = clients.save(ClientInfo(
            id: newId(),
            name: '${a['nome']}'.trim(),
            email: '${a['email'] ?? ''}'.trim(),
            phone: '${a['telefone'] ?? ''}'.trim(),
            taxId: '${a['nif'] ?? ''}'.trim(),
            address: '${a['morada'] ?? ''}'.trim(),
            notes: '${a['notas'] ?? ''}'.trim(),
          ));
          return 'Cliente salvo: ${c.describe()}.';
        },
      ),
      ToolSpec(
        name: 'listar_documentos',
        description: 'Orçamentos e recibos emitidos, com código, cliente, total e situação.',
        parameters: obj({'cliente': str('Filtrar por cliente (opcional).')}),
        run: (a) async {
          final q = '${a['cliente'] ?? ''}'.toLowerCase().trim();
          final list = clients.docs.where((d) => q.isEmpty || d.client.toLowerCase().contains(q)).take(30).toList();
          if (list.isEmpty) return 'Nenhum documento emitido.';
          return [
            for (final d in list)
              '${d.code} · ${d.kind.label} · ${d.client} · ${d.currency} ${d.total.toStringAsFixed(2)} · ${d.status.label}'
                  '${d.reference.isEmpty ? '' : ' · ref. ${d.reference}'} · ${two(d.date.day)}/${two(d.date.month)}/${d.date.year}'
          ].join('\n');
        },
      ),
      ToolSpec(
        name: 'marcar_orcamento',
        description: 'Muda a situação de um orçamento: em_aberto, aceito, pago ou recusado.',
        parameters: obj({
          'codigo': str('Código, ex.: ORC-2026-0003.'),
          'situacao': {'type': 'string', 'enum': ['em_aberto', 'aceito', 'pago', 'recusado']},
        }, ['codigo', 'situacao']),
        run: (a) async {
          final d = clients.doc('${a['codigo']}');
          if (d == null) return 'Não achei o documento ${a['codigo']}.';
          final s = switch ('${a['situacao']}') {
            'aceito' => DocStatus.accepted,
            'pago' => DocStatus.paid,
            'recusado' => DocStatus.declined,
            _ => DocStatus.open,
          };
          clients.setStatus(d.code, s);
          return '${d.code} agora está: ${s.label}.';
        },
      ),
      ToolSpec(
        name: 'emitir_recibo',
        description:
            'Gera o recibo em PDF de um orçamento pago (marca o orçamento como pago) e abre o arquivo.',
        parameters: obj({'codigo_orcamento': str('Ex.: ORC-2026-0003.')}, ['codigo_orcamento']),
        run: (a) async {
          final f = await receiptFromBudget(app, '${a['codigo_orcamento']}');
          await openUrl(f.path);
          return 'Recibo gerado e aberto: ${f.path}';
        },
      ),

      // ---- Rotinas e registro
      ToolSpec(
        name: 'listar_rotinas',
        description: 'Rotinas agendadas (backup, publicação, comandos, resumo) e o último resultado.',
        parameters: obj({}),
        run: (_) async => routines.isEmpty
            ? 'Nenhuma rotina. Crie em Configurações > Rotinas.'
            : [
                for (final r in routines)
                  '${r.name}: ${r.action.label} às ${r.time}, ${r.daysLabel}${r.enabled ? '' : ' (desligada)'}'
                      '${r.lastRun == null ? '' : '. Última: ${fmt(r.lastRun!)} ${r.lastOk == true ? 'OK' : 'FALHOU'} ${r.lastMessage}'}'
              ].join('\n'),
      ),
      ToolSpec(
        name: 'criar_rotina',
        description:
            'Agenda uma rotina que roda sozinha todo dia (ou em dias escolhidos). A pessoa aprova antes.',
        parameters: obj({
          'nome': str('Ex.: "Backup da noite".'),
          'acao': {'type': 'string', 'enum': ['comando', 'publicar', 'backup', 'resumo', 'verificar_sites']},
          'horario': str('HH:MM.'),
          'dias': str('"todos", "uteis", "fim_de_semana" ou números 1-7 separados por vírgula (1 = segunda).'),
          'servidor': str('Nome do servidor (para comando, publicar e backup).'),
          'comando': str('Comando exato (só para a ação "comando").'),
        }, ['nome', 'acao', 'horario']),
        confirm: (a) => 'Criar a rotina "${a['nome']}": ${a['acao']} às ${a['horario']} (${a['dias'] ?? 'todos os dias'})'
            '${a['servidor'] == null ? '' : '\nServidor: ${a['servidor']}'}${a['comando'] == null ? '' : '\nComando: ${a['comando']}'}',
        run: (a) async {
          final hm = RegExp(r'(\d{1,2})[:h](\d{2})?').firstMatch('${a['horario']}');
          if (hm == null) return 'Horário inválido: ${a['horario']}.';
          final action = switch ('${a['acao']}') {
            'comando' => RoutineAction.command,
            'publicar' => RoutineAction.publish,
            'backup' => RoutineAction.backup,
            'verificar_sites' => RoutineAction.checkSites,
            _ => RoutineAction.briefing,
          };
          final d = '${a['dias'] ?? 'todos'}'.toLowerCase();
          final days = d.contains('ute') || d.contains('úte')
              ? [1, 2, 3, 4, 5]
              : d.contains('fim')
                  ? [6, 7]
                  : RegExp(r'[1-7]').allMatches(d).map((m) => int.parse(m[0]!)).toSet().toList();
          String serverId = '';
          if (action.needsServer) {
            final n = '${a['servidor'] ?? ''}'.toLowerCase();
            final s = app.servers.where((x) => n.isNotEmpty && x.name.toLowerCase().contains(n)).firstOrNull ??
                (app.servers.length == 1 ? app.servers.first : null);
            if (s == null) return 'Diga em qual servidor (salvos: ${app.servers.map((s) => s.name).join(', ')}).';
            serverId = s.id;
          }
          final r = Routine(
            id: newId(),
            name: '${a['nome']}',
            action: action,
            hour: int.parse(hm[1]!).clamp(0, 23),
            minute: int.tryParse(hm[2] ?? '0')?.clamp(0, 59) ?? 0,
            days: days.isEmpty ? const [1, 2, 3, 4, 5, 6, 7] : days,
            serverId: serverId,
            command: '${a['comando'] ?? ''}',
          );
          saveRoutine(r);
          return 'Rotina criada: ${r.name}, ${r.action.label.toLowerCase()} às ${r.time}, ${r.daysLabel}.';
        },
      ),
      ToolSpec(
        name: 'ver_registro_acoes',
        description: 'Últimas ações executadas (comandos nos servidores, rotinas, backups), com resultado.',
        parameters: obj({'quantas': intg('Padrão 15.')}),
        run: (a) async => actionLog.describe(limit: ((a['quantas'] as num?)?.toInt() ?? 15).clamp(1, 60)),
      ),
      // ---- Comandar os projetos (só a assistente principal, fora dos projetos)
      if (project == null && delegationTargets.isNotEmpty && app.chat.current.projectId == null) ...[
        ToolSpec(
          name: 'listar_projetos',
          description: 'Lista os projetos, o modelo de IA de cada um, a pasta e as instruções.',
          parameters: obj({}),
          run: (_) async => [
            for (final p in delegationTargets)
              '${p.name} · modelo: ${projectModel(p)?.name ?? 'nenhum'} · pasta: ${p.folder.isEmpty ? centralFolder() : p.folder}'
                  '${p.notes.isEmpty ? '' : ' · instruções: ${p.notes}'}'
                  '${app.chat.working.value.containsKey(p.name) ? ' · TRABALHANDO AGORA' : ''}',
          ].join('\n'),
        ),
        ToolSpec(
          name: 'delegar_ao_projeto',
          description:
              'Manda uma tarefa para um projeto. A IA daquele projeto (cada projeto pode ter um modelo '
              'diferente) trabalha na tarefa com as ferramentas e a pasta do projeto, e devolve o resultado '
              'para você analisar. Para vários projetos trabalharem AO MESMO TEMPO, chame esta ferramenta '
              'várias vezes na mesma resposta. Escreva a tarefa completa: o projeto não vê esta conversa.',
          parameters: obj({
            'projeto': str('Nome do projeto.'),
            'tarefa': str('O que o projeto deve fazer, com todo o contexto necessário.'),
          }, ['projeto', 'tarefa']),
          timeout: const Duration(minutes: 20),
          run: (a) async {
            final q = '${a['projeto']}'.toLowerCase().trim();
            final targets = delegationTargets;
            final p = targets.where((x) => x.name.toLowerCase() == q).firstOrNull ??
                targets.where((x) => x.name.toLowerCase().contains(q) || q.contains(x.name.toLowerCase())).firstOrNull;
            if (p == null) {
              return 'Projeto "${a['projeto']}" não existe. Projetos: ${targets.map((x) => x.name).join(', ')}.';
            }
            final model = projectModel(p);
            if (model == null) return 'Nenhum modelo de IA conectado para o projeto ${p.name}.';
            final answer = await app.chat.delegate(
              p,
              '${a['tarefa']}',
              model: model,
              assistantName: app.assistantName,
              workerTools: () => buildTools(app, project: p),
              workerContext: app.conversationContext,
            );
            return 'Resposta do projeto ${p.name} (modelo ${model.name}):\n$answer';
          },
        ),
      ],

      // ---- Arquivos do projeto (só dentro da pasta do projeto aberto)
      ToolSpec(
        name: 'listar_arquivos_projeto',
        description:
            'Lista os arquivos da pasta do projeto aberto (ou da pasta central, sem projeto).',
        parameters: obj({'subpasta': str('Subpasta dentro da pasta do projeto (opcional).')}),
        run: (a) async {
          final dir = _projectPath('${a['subpasta'] ?? ''}', folder);
          if (dir == null) return 'Caminho fora da pasta do projeto.';
          final d = Directory(dir);
          if (!d.existsSync()) return 'A pasta ${d.path} ainda não existe (nada salvo nela).';
          final items = d.listSync()..sort((x, y) => x.path.compareTo(y.path));
          if (items.isEmpty) return 'A pasta ${d.path} está vazia.';
          return [
            'Pasta: ${d.path}',
            for (final e in items.take(200))
              e is Directory
                  ? '[pasta] ${e.uri.pathSegments.where((s) => s.isNotEmpty).last}'
                  : '${e.uri.pathSegments.last} (${((e as File).lengthSync() / 1024).toStringAsFixed(1)} KB)',
          ].join('\n');
        },
      ),
      ToolSpec(
        name: 'ler_arquivo_projeto',
        description:
            'Lê um arquivo da pasta do projeto (txt, md, csv, json, html, docx ou pdf) e devolve o texto.',
        parameters: obj({'arquivo': str('Nome do arquivo (ou subpasta/arquivo).')}, ['arquivo']),
        run: (a) async {
          final path = _projectPath('${a['arquivo']}', folder);
          if (path == null) return 'Caminho fora da pasta do projeto.';
          final f = File(path);
          if (!f.existsSync()) return 'Arquivo não encontrado: ${a['arquivo']}.';
          final lower = path.toLowerCase();
          final ext = lower.contains('.') ? lower.substring(lower.lastIndexOf('.')) : '';
          final text = await KnowledgeBase.extractText(f, ext);
          return text.length > 15000 ? '${text.substring(0, 15000)}…(cortado)' : text;
        },
      ),
      ToolSpec(
        name: 'salvar_arquivo_projeto',
        description:
            'Salva um arquivo de texto (anotações, roteiro, proposta em Markdown…) na pasta do projeto. '
            'A pessoa aprova antes.',
        parameters: obj({
          'arquivo': str('Nome do arquivo, ex.: "proposta.md".'),
          'conteudo': str('Texto completo do arquivo.'),
        }, ['arquivo', 'conteudo']),
        confirm: (a) {
          final path = _projectPath('${a['arquivo']}', folder) ?? '(fora da pasta do projeto)';
          final exists = File(path).existsSync();
          final c = '${a['conteudo']}';
          return '${exists ? 'SUBSTITUIR' : 'Criar'} o arquivo:\n$path\n\n'
              '${c.length > 800 ? '${c.substring(0, 800)}…' : c}';
        },
        run: (a) async {
          final path = _projectPath('${a['arquivo']}', folder);
          if (path == null) return 'Caminho fora da pasta do projeto.';
          final f = File(path);
          await f.parent.create(recursive: true);
          await f.writeAsString('${a['conteudo']}');
          return 'Salvo: ${f.path}';
        },
      ),
      ToolSpec(
        name: 'resumo_do_dia',
        description: 'Resumo do dia: agenda, tarefas, servidores, sites, e-mails e rotinas.',
        parameters: obj({}),
        run: (_) => briefingText(),
      ),
    ];
  }

  void dispose() {
    neuralVoices.dispose();
    siteMonitor.dispose();
    scheduler.dispose();
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// Arquivo do registro de ações (ao lado das configurações).
File actionLogFile() => File(
    '${AppController.settingsFile.parent.path}${Platform.pathSeparator}actions.json');
