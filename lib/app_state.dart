import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'ai/agent.dart';
import 'ai/ai_models.dart';
import 'ai/chat_session.dart';
import 'ai/discovery.dart';
import 'ai/ollama_manager.dart';
import 'ai/subscriptions.dart';
import 'ai/tools.dart';
import 'features/features.dart';
import 'i18n/i18n.dart';
import 'system/secret_store.dart';
import 'services/alerts.dart';
import 'services/server_monitor.dart';
import 'services/updates.dart';
import 'knowledge/knowledge_base.dart';
import 'features/self_config.dart';
import 'features/time_tools.dart';
import 'features/usage.dart';
import 'system/desktop_shell.dart';
import 'system/phone_server.dart';
import 'theme.dart';
import 'voice/speech_to_text.dart';
import 'voice/voice_loop.dart';
import 'features/desktop_widgets_host.dart';
import 'voice/dictation.dart';
import 'widgets/desktop_widgets.dart';
import 'voice/wake_listener.dart';
import 'voice/whisper_installer.dart';
import 'voice/voice_pulse.dart';
import 'voice/voices.dart';

/// Versão mostrada em Configurações > Atualizações. Manter igual ao pubspec.yaml.
const kAppVersion = '1.6.0';
const kRepoOwner = 'VitorFreire0806';
const kRepoName = 'stephanie';
const kDefaultAssistantName = 'Stephanie';

/// Os cards disponíveis na tela.
enum CardKind { status, pc, server, agenda, tasks, actions, sites, email, time }

extension CardKindInfo on CardKind {
  String get title => titleFor(kDefaultAssistantName);

  String titleFor(String assistant) => switch (this) {
        CardKind.status => tr('Status da {0}', [assistant]),
        CardKind.pc => tr('Este computador'),
        CardKind.server => tr('Servidores'),
        CardKind.agenda => tr('Agenda de hoje'),
        CardKind.tasks => tr('Tarefas'),
        CardKind.actions => tr('Ações rápidas'),
        CardKind.sites => tr('Sites'),
        CardKind.email => tr('E-mail'),
        CardKind.time => tr('Tempo'),
      };

  IconData get icon => switch (this) {
        CardKind.status => Icons.graphic_eq_rounded,
        CardKind.pc => Icons.memory_rounded,
        CardKind.server => Icons.dns_rounded,
        CardKind.agenda => Icons.event_rounded,
        CardKind.tasks => Icons.checklist_rounded,
        CardKind.actions => Icons.bolt_rounded,
        CardKind.sites => Icons.language_rounded,
        CardKind.email => Icons.mail_outline_rounded,
        CardKind.time => Icons.schedule_rounded,
      };
}

String newId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
    math.Random().nextInt(1 << 20).toRadixString(36);

/// Painel aberto à esquerda da rede.
enum LeftPanel { none, activity, projects, agents }

/// Como a Stephanie conversa com o servidor.
enum ServerConnection { ssh, http }

/// Um servidor qualquer que o usuário quer acompanhar.
class ServerConfig {
  ServerConfig({
    required this.id,
    required this.name,
    this.connection = ServerConnection.ssh,
    this.url = '',
    this.metricsUrl = '',
    this.token = '',
    this.sshHost = '',
    this.sshPort = 22,
    this.sshUser = '',
    this.sshKeyPath = '',
    this.sshPassword = '',
    this.sshPassphrase = '',
    this.hostKey = '',
    this.publishCommand = '',
    this.backupCommand = '',
  });

  final String id;
  final String name;
  final ServerConnection connection;

  // ---- HTTP
  /// Endereço testado para saber se está no ar (qualquer URL HTTP/HTTPS).
  final String url;

  /// Opcional: endereço que devolve métricas em JSON (ver agent/ no repositório).
  final String metricsUrl;

  /// Opcional: enviado como "Authorization: Bearer" ao pedir as métricas.
  final String token;

  // ---- SSH
  final String sshHost;
  final int sshPort;
  final String sshUser;

  /// Chave privada. Vazio = procura em ~/.ssh (id_ed25519, id_ecdsa, id_rsa).
  final String sshKeyPath;
  final String sshPassword;
  final String sshPassphrase;

  /// Impressão digital da chave do servidor, gravada na primeira conexão.
  /// Se mudar depois, a conexão é recusada (proteção contra servidor falso).
  String hostKey;

  /// Comando do botão "Publicar site" (ex.: cd /var/www/site && git pull).
  final String publishCommand;

  /// Comando do botão "Fazer backup" (ex.: /home/pi/backup.sh).
  final String backupCommand;

  bool get isSsh => connection == ServerConnection.ssh;

  /// Texto curto para listas ("vitor@192.168.1.50" ou o endereço HTTP).
  String get address => isSsh
      ? '${sshUser.isEmpty ? '' : '$sshUser@'}$sshHost${sshPort == 22 ? '' : ':$sshPort'}'
      : url;

  Map<String, dynamic> toJson(String Function(String) protect) => {
        'id': id,
        'name': name,
        'connection': connection.name,
        'url': url,
        'metricsUrl': metricsUrl,
        'token': protect(token),
        'sshHost': sshHost,
        'sshPort': sshPort,
        'sshUser': sshUser,
        'sshKeyPath': sshKeyPath,
        'sshPassword': protect(sshPassword),
        'sshPassphrase': protect(sshPassphrase),
        'hostKey': hostKey,
        'publishCommand': publishCommand,
        'backupCommand': backupCommand,
      };

  factory ServerConfig.fromJson(
          Map<String, dynamic> j, String Function(String) reveal) =>
      ServerConfig(
        id: j['id'] as String? ?? newId(),
        name: j['name'] as String? ?? 'Servidor',
        // Servidores antigos (sem o campo) eram HTTP.
        connection: j['connection'] == 'ssh'
            ? ServerConnection.ssh
            : ServerConnection.http,
        url: j['url'] as String? ?? '',
        metricsUrl: j['metricsUrl'] as String? ?? '',
        token: reveal(j['token'] as String? ?? ''),
        sshHost: j['sshHost'] as String? ?? '',
        sshPort: j['sshPort'] as int? ?? 22,
        sshUser: j['sshUser'] as String? ?? '',
        sshKeyPath: j['sshKeyPath'] as String? ?? '',
        sshPassword: reveal(j['sshPassword'] as String? ?? ''),
        sshPassphrase: reveal(j['sshPassphrase'] as String? ?? ''),
        hostKey: j['hostKey'] as String? ?? '',
        publishCommand: j['publishCommand'] as String? ?? '',
        backupCommand: j['backupCommand'] as String? ?? '',
      );
}

/// Provedores de agenda. Todos se conectam pelo link iCal (.ics) da agenda.
enum CalendarProvider { google, outlook, apple, ics }

extension CalendarProviderInfo on CalendarProvider {
  String get label => switch (this) {
        CalendarProvider.google => 'Google Agenda',
        CalendarProvider.outlook => 'Outlook / Microsoft 365',
        CalendarProvider.apple => 'Apple iCloud',
        CalendarProvider.ics => 'Outra agenda (link .ics)',
      };

  String get help => switch (this) {
        CalendarProvider.google =>
          'No Google Agenda (web): Configurações > clique na agenda > '
              '"Endereço secreto no formato iCal". Copie o link.',
        CalendarProvider.outlook =>
          'No Outlook (web): Configurações > Calendário > Calendários '
              'compartilhados > Publicar um calendário > copie o link ICS.',
        CalendarProvider.apple =>
          'No app Calendário do iPhone ou do Mac: toque no ⓘ da agenda > '
              'Agenda Pública > Compartilhar Link. O link webcal:// funciona.',
        CalendarProvider.ics =>
          'Qualquer agenda que ofereça um link de assinatura iCal (.ics), '
              'como Proton, Zoho, Nextcloud ou Fastmail.',
      };
}

class CalendarSource {
  CalendarSource({
    required this.id,
    required this.name,
    required this.provider,
    required this.url,
    required this.color,
  });

  final String id;
  final String name;
  final CalendarProvider provider;
  final String url;
  final int color;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'provider': provider.name,
        'url': url,
        'color': color,
      };

  factory CalendarSource.fromJson(Map<String, dynamic> j) => CalendarSource(
        id: j['id'] as String? ?? newId(),
        name: j['name'] as String? ?? 'Agenda',
        provider: CalendarProvider.values.firstWhere(
          (p) => p.name == j['provider'],
          orElse: () => CalendarProvider.ics,
        ),
        url: j['url'] as String? ?? '',
        color: j['color'] as int? ?? 0xFF2F6BFF,
      );
}

class TaskItem {
  TaskItem({required this.id, required this.text, this.done = false});

  final String id;
  final String text;
  bool done;

  Map<String, dynamic> toJson() => {'id': id, 'text': text, 'done': done};

  factory TaskItem.fromJson(Map<String, dynamic> j) => TaskItem(
        id: j['id'] as String? ?? newId(),
        text: j['text'] as String? ?? '',
        done: j['done'] as bool? ?? false,
      );
}

/// Tudo o que o usuário configura, salvo num JSON só deste computador.
class AppController extends ChangeNotifier {
  static const defaultLeft = [CardKind.status, CardKind.pc, CardKind.server];
  // Ações rápidas continua disponível em Configurações > Cards; no lugar
  // dela fica o card Tempo (relógios, cronômetro e timer).
  static const defaultRight = [
    CardKind.agenda,
    CardKind.tasks,
    CardKind.time
  ];

  /// Versão do arranjo dos cards (2 = card Tempo no lugar de Ações rápidas).
  static const layoutVersion = 2;

  /// Altura de cada card na coluna, como peso (1 = tamanho igual aos outros).
  /// Muda arrastando a alça entre dois cards.
  Map<CardKind, double> cardWeights = {};

  /// O Tempo começa um pouco maior (relógios, cronômetro e timer cabem sem rolar).
  static const _defaultWeights = {CardKind.time: 1.4};

  double cardWeight(CardKind k) => cardWeights[k] ?? _defaultWeights[k] ?? 1.0;

  /// Troca altura entre dois cards vizinhos (o total da coluna não muda).
  void resizeCards(CardKind upper, CardKind lower, double upperWeight, double lowerWeight) {
    cardWeights = {...cardWeights, upper: upperWeight, lower: lowerWeight};
    _changed();
  }

  /// Volta os cards de uma coluna ao mesmo tamanho.
  void resetCardSizes(List<CardKind> column) {
    cardWeights = {...cardWeights}..removeWhere((k, _) => column.contains(k));
    _changed();
  }

  /// Relógios mundiais do card Tempo (fusos IANA, ex.: "Europe/Lisbon").
  /// O relógio local sempre aparece e não entra nesta lista.
  List<String> worldClocks = [];

  void addWorldClock(String zone) {
    if (worldClocks.contains(zone)) return;
    worldClocks = [...worldClocks, zone];
    _changed();
  }

  void removeWorldClock(String zone) {
    worldClocks = [...worldClocks]..remove(zone);
    _changed();
  }

  /// Cronômetro e timer (continuam contando com o card escondido).
  final focusTimers = FocusTimers();

  StephanieTheme theme = StephanieTheme.limao;
  List<CardKind> left = [...defaultLeft];
  List<CardKind> right = [...defaultRight];
  List<ServerConfig> servers = [];
  List<CalendarSource> calendars = [];
  List<TaskItem> tasks = [];
  List<AiModelConfig> models = [];
  List<VoiceConfig> voices = [];
  String? activeModelId;

  /// Painel de histórico da conversa aberto ao lado da rede.
  bool showHistory = false;

  /// Guarda as conversas no computador para retomar depois.
  bool saveConversations = true;

  /// Acordar com "Ei, Stephanie" (precisa da transcrição local).
  bool wakeWord = false;

  /// Acordar com duas palmas.
  bool wakeClaps = false;

  /// Acordar com dois estalos de dedo.
  bool wakeSnaps = false;

  /// Sensibilidade das palmas/estalos (0 a 1).
  double wakeSensitivity = 0.5;

  late final WakeListener wake = WakeListener(this);

  void setWake({bool? word, bool? claps, bool? snaps, double? sensitivity}) {
    wakeWord = word ?? wakeWord;
    wakeClaps = claps ?? wakeClaps;
    wakeSnaps = snaps ?? wakeSnaps;
    wakeSensitivity = sensitivity ?? wakeSensitivity;
    _changed();
    wake.sync();
  }

  /// Avisos sem perguntar (servidor caiu, disco cheio, compromisso chegando).
  bool alertsEnabled = true;

  /// Falar os alertas em voz alta.
  bool speakAlerts = false;

  late final AlertCenter alertCenter = AlertCenter(this);

  /// Conecta sozinho as IAs encontradas neste computador ao abrir o app.
  bool autoConnectAi = true;

  /// Origens que o usuário removeu: a busca automática não as traz de volta.
  Set<String> dismissedSources = {};
  String? activeVoiceId;

  /// Idioma da interface, das respostas, da transcrição e da voz.
  AppLanguage language = AppLanguage.ptBR;

  void setLanguage(AppLanguage l) {
    language = l;
    I18n.set(l);
    stt = stt.copyWith(language: l.whisperCode);
    _changed();
  }

  /// Nome mostrado no título e nos textos. O padrão é Stephanie.
  String assistantName = kDefaultAssistantName;

  /// "STEPHANIE" vira "S.T.E.P.H.A.N.I.E".
  String get dottedName => assistantName
      .trim()
      .toUpperCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .split('')
      // Só letras e números ganham ponto: "Sexta-feira" vira S.E.X.T.A.F.E.I.R.A.
      .where((c) => RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(c))
      .join('.');

  AiModelConfig? get activeModel {
    for (final m in models) {
      if (m.id == activeModelId) return m;
    }
    return null;
  }

  VoiceConfig? get activeVoice {
    for (final v in voices) {
      if (v.id == activeVoiceId) return v;
    }
    return null;
  }

  AppController({ChatSession? chat}) : chat = chat ?? ChatSession() {
    this.chat.tools = () => buildTools(this);
    this.chat.extraContext = conversationContext;
    this.chat.onUsage = (m, i, o) => usage.record(m.model, i, o, local: Features.isLocalModel(m));
  }

  /// Memória, sites, e-mail, agenda própria, rotinas e afins (v1.1).
  late final Features features = Features(this);

  /// Salva e avisa a tela (usado pelos módulos de [features]).
  void changed() => _changed();

  /// A assistente principal sabe quais projetos comanda e com que modelo.
  String? _projectsContext() {
    final targets = features.delegationTargets;
    if (targets.isEmpty || chat.current.projectId != null) return null;
    final role = features.coordinatorMode
        ? 'Você é a COORDENADORA: roda num modelo leve, então converse, entenda o pedido e organize '
            '(tarefas, agenda, memória). Todo o resto — escrever textos longos, analisar, calcular, código, '
            'documentos, e-mails, servidores, sites — você DELEGA ao projeto certo (ou ao "Geral"). '
            'Responda à pessoa de forma curta.\n'
        : '';
    return '${role}Você é a assistente principal e comanda estes projetos, cada um com a sua IA:\n'
        '${targets.map((p) => '- ${p.name} (modelo: ${features.projectModel(p)?.name ?? 'nenhum'})${p.notes.isEmpty ? '' : ': ${p.notes}'}').join('\n')}\n'
        'Quando um pedido for de um projeto, mande a tarefa com delegar_ao_projeto (vários projetos podem '
        'trabalhar ao mesmo tempo: chame a ferramenta várias vezes na mesma resposta). CONFIRA o que eles '
        'devolverem antes de passar adiante: refaça contas, veja se a resposta atende ao pedido e, se algo '
        'estiver errado ou fora do assunto, corrija você mesma ou diga claramente que o projeto errou.';
  }

  /// Memória de longo prazo + trechos dos documentos da pessoa.
  Future<String?> conversationContext(String question) async {
    final parts = [
      // O idioma escolhido manda, venha a pergunta ou o documento em qualquer língua.
      'Always answer in ${language.promptName}.',
      if (chat.current.projectId == null)
        'Você pode mudar o próprio software quando a pessoa pedir: idioma, tema, cor, nome, modelos, '
            'voz, avisos e o resto (alterar_configuracao, ver_configuracoes), e criar projetos com '
            'agentes que trabalham ao mesmo tempo (criar_projeto e várias chamadas de criar_agente '
            'na mesma resposta).',
      features.context(),
      _projectsContext(),
      await knowledgeContext(question),
    ].whereType<String>().toList();
    return parts.isEmpty ? null : parts.join('\n\n');
  }

  /// Documentos da pessoa que a assistente consulta.
  final knowledge = KnowledgeBase();

  /// Ferramentas a mais, de outros módulos (ex.: documentos da pessoa).
  List<ToolSpec> extraTools({Project? project}) => [
        ...features.tools(project: project),
        ...knowledgeTools(),
      ];

  List<ToolSpec> knowledgeTools() => knowledge.folders.isEmpty
      ? const []
      : [
          ToolSpec(
            name: 'buscar_documentos',
            description:
                'Procura nos documentos da pessoa (propostas, preços, manuais, '
                'procedimentos) e devolve os trechos mais relevantes, com o nome do arquivo.',
            parameters: {
              'type': 'object',
              'properties': {
                'consulta': {
                  'type': 'string',
                  'description': 'O que procurar, em poucas palavras.'
                },
              },
              'required': ['consulta'],
            },
            run: (a) async => knowledge.formatHits(
                await knowledge.searchSmart('${a['consulta']}')),
          ),
        ];

  /// Trechos relevantes entram sozinhos no contexto (ajuda modelos sem ferramentas).
  Future<String?> knowledgeContext(String question) async {
    if (knowledge.isEmpty) return null;
    final hits = (await knowledge.searchSmart(question, limit: 3))
        .where((h) => h.relevant)
        .toList();
    if (hits.isEmpty) return null;
    return 'Trechos dos documentos da pessoa que podem ajudar. Use-os se forem relevantes e '
        'diga de qual arquivo veio a informação:\n\n${knowledge.formatHits(hits)}';
  }

  void addKnowledgeFolder(String path) {
    final p = path.trim();
    if (p.isEmpty || knowledge.folders.contains(p)) return;
    knowledge.folders = [...knowledge.folders, p];
    _changed();
    knowledge.rebuild();
  }

  void removeKnowledgeFolder(String path) {
    knowledge.folders = knowledge.folders.where((f) => f != path).toList();
    _changed();
    knowledge.rebuild();
  }

  /// Como a fala do microfone vira texto.
  SttConfig stt = const SttConfig();

  /// Modo conversa: a assistente responde também falando.
  bool voiceConversation = false;

  /// Loja de modelos locais (Ollama): baixa e já conecta.
  late final OllamaManager ollama = OllamaManager()
    ..onModelReady = connectOllamaModel;

  /// Conecta um modelo do Ollama recém-baixado (se ainda não estiver conectado).
  void connectOllamaModel(String model) {
    // Modelos de vetores (busca por significado) não conversam.
    if (model.contains('embed')) return;
    final exists =
        models.any((m) => m.provider == AiProvider.ollama && m.model == model);
    if (!exists) {
      final cfg = AiModelConfig(
        id: newId(),
        name: 'Ollama · $model',
        provider: AiProvider.ollama,
        baseUrl: 'http://localhost:11434',
        model: model,
        sourceId: 'ollama:$model',
        lastOk: true,
      );
      models.add(cfg);
      activeModelId ??= cfg.id;
    }
    _changed();
  }

  /// Usa um modelo local como o ativo.
  void useOllamaModel(String model) {
    connectOllamaModel(model);
    final m = models
        .firstWhere((m) => m.provider == AiProvider.ollama && m.model == model);
    activeModelId = m.id;
    _changed();
  }

  /// Depois de apagar o modelo do disco, tira também as conexões dele.
  void forgetOllamaModel(String model) {
    models.removeWhere(
        (m) => m.provider == AiProvider.ollama && m.model == model);
    if (activeModel == null) {
      activeModelId = models.isEmpty ? null : models.first.id;
    }
    _changed();
  }

  /// Instala o whisper.cpp para transcrever no próprio computador.
  final whisper = WhisperInstaller();

  /// Microfone → transcrição → conversa.
  /// Volume da voz (a pessoa ou a assistente falando): a rede pulsa junto.
  late final VoicePulse voicePulse =
      VoicePulse(micLevel: voice.level, listening: () => voice.listening, speaking: chat.speaking);

  /// Ditado em qualquer programa (segurar uma tecla e falar).
  late final Dictation dictation =
      Dictation(resolveEngine: () => SttEngine.resolve(stt, models), onHold: (on) => voice.hold(on));

  late final VoiceLoop voice = VoiceLoop(
    chat: chat,
    resolveEngine: () => SttEngine.resolve(stt, models),
    send: sendMessage,
  );

  /// Voz usada no modo conversa: a escolhida em Configurações ou, se não
  /// houver, a voz padrão do Windows.
  VoiceConfig? get conversationVoice =>
      activeVoice ??
      (Platform.isWindows || Platform.isLinux
          ? VoiceConfig(
              id: 'windows-default',
              name: 'Voz do Windows',
              provider: VoiceProvider.system)
          : null);

  /// Conversa atual com a assistente (não é salva em disco).
  final ChatSession chat;

  /// Envia uma mensagem para o modelo ativo. No modo conversa, a resposta
  /// também é falada.
  Future<void> sendMessage(String text) async {
    // Ordens claras de configuração ("muda para inglês", "tema claro") são
    // resolvidas direto no código: funcionam com qualquer modelo, até sem.
    if (chat.current.projectId == null && !chat.thinking.value) {
      final quick = await quickSelfCommand(this, text);
      if (quick != null) {
        chat.addLocalExchange(text, quick, voice: voiceConversation ? conversationVoice : null);
        return;
      }
    }
    return chat.send(
        text,
        // No chat de um projeto, responde o modelo do projeto (ou do chat).
        model: chat.modelFor(chat.current, activeModel, models),
        assistantName: assistantName,
        voice: voiceConversation ? conversationVoice : null,
      );
  }

  void toggleConversation() {
    voiceConversation = !voiceConversation;
    _changed();
  }

  void setStt(SttConfig c) {
    stt = c;
    _changed();
  }

  final DateTime startedAt = DateTime.now();

  /// Em testes não lemos nem gravamos nada em disco.
  bool persist = true;

  /// Em testes os cards não leem sensores nem acessam a rede.
  bool live = true;

  StephaniePalette get palette => StephaniePalette.of(effectiveTheme, custom: customColor);

  // ---- Interface (v1.3)
  /// Já passou pelos primeiros passos (instalação nova = false).
  bool onboarded = false;

  /// O tema segue o Windows: claro de dia (modo claro), o escolhido à noite.
  bool followSystemTheme = false;
  Brightness systemBrightness = Brightness.dark;

  /// Tema em uso agora (com "seguir o Windows", o claro ou o escuro escolhido).
  StephanieTheme get effectiveTheme {
    if (!followSystemTheme) return theme;
    if (systemBrightness == Brightness.light) return StephanieTheme.claro;
    return theme == StephanieTheme.claro ? StephanieTheme.personalizado : theme;
  }

  void setSystemBrightness(Brightness b) {
    if (b == systemBrightness) return;
    systemBrightness = b;
    if (followSystemTheme) notifyListeners();
  }

  /// Tamanho da letra (1 = normal) e modo compacto (menos espaço entre as coisas).
  double textScale = 1.0;
  bool compact = false;

  /// Avisos no canto da tela do Windows (agente terminou, servidor caiu…).
  bool desktopNotifications = true;

  /// Acesso pelo celular (rede local, com código).
  bool phoneAccess = false;
  String phoneToken = '';
  int phonePort = 8765;

  /// Tokens e custo por modelo.
  late final usage = UsageTracker(_changed);

  /// Acesso pelo celular (servidor na rede local).
  late final phone = PhoneServer(this);

  /// A cada quantos minutos procurar versão nova no GitHub (0 = nunca).
  int updateCheckMinutes = 60;

  /// Procura atualizações sozinho; o selo "Atualização" do topo lê daqui.
  late final updates = UpdateWatcher(minutes: () => updateCheckMinutes);

  void setUpdateCheckMinutes(int minutes) {
    updateCheckMinutes = minutes;
    if (live) updates.start(firstDelay: const Duration(seconds: 2));
    _changed();
  }

  /// Modo mini: janelinha sempre por cima, só com a rede e a conversa.
  bool mini = false;

  void setMini(bool on) {
    if (on == mini) return;
    if (on && notch) setNotch(false);
    mini = on;
    DesktopShell.setMini(on);
    notifyListeners();
  }

  /// Modo notch (beta, só no Windows): a Stephanie vira uma ilha no topo da
  /// tela, sempre por cima; cresce para conversar e volta a encolher.
  bool notch = false;
  bool notchExpanded = false;

  /// Abrir já no modo notch (o padrão). Desligado, abre a janela normal.
  bool startInNotch = true;

  void setStartInNotch(bool v) {
    startInNotch = v;
    _changed();
  }

  // ---- Widgets na área de trabalho (Windows)
  bool desktopWidgetsOn = false;

  /// Os escolhidos e onde cada um está (null: o app acha uma vaga).
  Map<DesktopWidgetKind, Offset?> desktopWidgets = {for (final k in DesktopWidgetKind.values) k: null};
  late final DesktopWidgetsHost widgetsHost = DesktopWidgetsHost(this);

  void setDesktopWidgetsOn(bool v) {
    desktopWidgetsOn = v;
    // Ligar sem nenhum escolhido: volta com todos.
    if (v && desktopWidgets.isEmpty) desktopWidgets = {for (final k in DesktopWidgetKind.values) k: null};
    _changed();
    widgetsHost.sync();
  }

  void toggleDesktopWidget(DesktopWidgetKind k, bool on) {
    if (on == desktopWidgets.containsKey(k)) return;
    desktopWidgets = {...desktopWidgets};
    on ? desktopWidgets[k] = null : desktopWidgets.remove(k);
    if (desktopWidgets.isEmpty) desktopWidgetsOn = false;
    _changed();
    widgetsHost.sync();
  }

  void setDesktopWidgetLayout(Map<DesktopWidgetKind, Offset?> at) {
    desktopWidgets = {for (final e in desktopWidgets.entries) e.key: at[e.key] ?? e.value};
    _changed();
  }

  /// Volta todos para os lugares automáticos.
  void resetDesktopWidgetLayout() {
    desktopWidgets = {for (final k in desktopWidgets.keys) k: null};
    _changed();
  }

  /// Página da ilha aberta: 0 conversa, 1 painel, 2 relógios.
  int notchPage = 0;

  /// Aviso que abre a ilha por alguns segundos (timer, agente, resposta).
  final notchAlert = ValueNotifier<NotchAlert?>(null);

  // ---- Assinaturas (Claude Code, Codex, Gemini CLI, Copilot CLI)

  /// As assinaturas ligadas, na ordem da lista.
  List<SubTool> get subscriptionTools => [
        for (final t in SubTool.values)
          if (models.any((m) => m.provider == AiProvider.subscription && m.model == t.name)) t,
      ];

  /// O último uso do plano lido de cada assinatura (hoje só o Codex informa).
  final subscriptionUsage = ValueNotifier<Map<SubTool, PlanUsage>>({});
  bool _readingUsage = false;

  /// Um problema que impede a assinatura de funcionar (aparece no anel).
  final subscriptionProblem = ValueNotifier<Map<SubTool, String>>({});
  bool _geminiChecked = false;

  /// Se cada assinatura ligada já entrou com a conta (null: não dá para saber).
  final subscriptionLogin = ValueNotifier<Map<SubTool, bool?>>({});

  /// Vê o login de cada assinatura ligada e pergunta o uso do plano às que
  /// informam. Devolve false quando o Codex não respondeu.
  Future<bool> refreshSubscriptionUsage() async {
    if (_readingUsage) return true;
    _readingUsage = true;
    try {
      final tools = subscriptionTools;
      final login = <SubTool, bool?>{};
      await Future.wait([
        for (final t in tools) subscriptionLoggedIn(t).then((v) => login[t] = v),
      ]);
      subscriptionLogin.value = login;
      var ok = true;
      await Future.wait([
        if (tools.contains(SubTool.codex) && login[SubTool.codex] != false)
          readCodexUsage().then((u) {
            if (u == null) {
              ok = false;
            } else {
              subscriptionUsage.value = {...subscriptionUsage.value, SubTool.codex: u};
            }
          }),
        // O Gemini: uma vez por abertura, vê se o Google ainda aceita a conta.
        if (tools.contains(SubTool.gemini) && !_geminiChecked)
          () async {
            _geminiChecked = true;
            try {
              await askSubscription(SubTool.gemini, 'ok', timeout: const Duration(seconds: 60));
              subscriptionProblem.value = {...subscriptionProblem.value}..remove(SubTool.gemini);
            } on SubscriptionFailure catch (e) {
              if (e.message == geminiDiscontinued) {
                subscriptionProblem.value = {...subscriptionProblem.value, SubTool.gemini: e.message};
              }
            } catch (_) {}
          }(),
        if (tools.contains(SubTool.claude) && login[SubTool.claude] != false)
          readClaudeUsage().then((u) {
            if (u != null) subscriptionUsage.value = {...subscriptionUsage.value, SubTool.claude: u};
          }),
      ]);
      return ok;
    } finally {
      _readingUsage = false;
    }
  }

  /// Os programas sendo instalados agora, e o que está acontecendo.
  final subscriptionInstalling = ValueNotifier<Map<SubTool, String>>({});

  /// Instala os programas de assinatura que a pessoa escolheu (escondido, pelo
  /// instalador oficial) e liga cada um. Devolve o motivo dos que falharam.
  Future<Map<SubTool, String>> installSubscriptions(Iterable<SubTool> tools) async {
    final failed = <SubTool, String>{};
    for (final t in tools) {
      if (subscriptionInstalling.value.containsKey(t)) continue;
      if (ToolFinder().find(t) == null) {
        subscriptionInstalling.value = {...subscriptionInstalling.value, t: 'Instalando o ${t.tool}…'};
        final why = await installSubscriptionTool(t, (m) {
          subscriptionInstalling.value = {...subscriptionInstalling.value, t: m};
        });
        subscriptionInstalling.value = {...subscriptionInstalling.value}..remove(t);
        if (why != null || ToolFinder().find(t) == null) {
          failed[t] = why ?? '';
          continue;
        }
      }
      enableSubscription(t);
    }
    return failed;
  }

  Timer? _signInWatch;

  /// Abre o login do programa e confere a cada 5 segundos, por até 5 minutos,
  /// se a pessoa já entrou (aí os anéis se atualizam).
  Future<bool> signInSubscription(SubTool t) async {
    final ok = await openSubscriptionSignIn(t);
    _signInWatch?.cancel();
    if (!ok || !live) return ok;
    var n = 0;
    _signInWatch = Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (++n > 60) return timer.cancel();
      await refreshSubscriptionUsage();
      if (subscriptionLogin.value[t] == true) timer.cancel();
    });
    return ok;
  }

  /// Liga uma assinatura (o programa já instalado).
  void enableSubscription(SubTool t) {
    if (subscriptionTools.contains(t)) return;
    dismissedSources.remove(subscriptionSource(t));
    final cfg = AiModelConfig(
        id: newId(),
        name: t.modelName,
        provider: AiProvider.subscription,
        baseUrl: '',
        model: t.name,
        sourceId: subscriptionSource(t));
    models.add(cfg);
    activeModelId ??= cfg.id;
    _changed();
  }

  /// Desliga: sai da lista e não volta sozinha na próxima busca.
  void disableSubscription(SubTool t) {
    for (final m in [...models]) {
      if (m.provider == AiProvider.subscription && m.model == t.name) removeModel(m.id);
    }
    dismissedSources.add(subscriptionSource(t));
    subscriptionUsage.value = {...subscriptionUsage.value}..remove(t);
    _changed();
  }

  void showNotchAlert(String title, String body, {IconData icon = Icons.notifications_rounded, int page = 0}) {
    if (!notch) return;
    notchAlert.value = NotchAlert(title, body, icon, page, DateTime.now());
  }

  void setNotchPage(int page) {
    if (page == notchPage) return;
    notchPage = page;
    notifyListeners();
  }

  void setNotch(bool on) {
    if (on == notch) return;
    if (on && mini) {
      mini = false;
      DesktopShell.setMini(false);
    }
    notch = on;
    notchExpanded = false;
    DesktopShell.setNotch(on);
    notifyListeners();
  }

  void setNotchExpanded(bool expanded) {
    if (!notch || expanded == notchExpanded) return;
    notchExpanded = expanded;
    // A janela da ilha não muda de tamanho: quem cresce é a ilha, desenhada
    // dentro dela (por isso a animação é fluida).
    notifyListeners();
  }

  /// A tela abre os primeiros passos quando isto muda.
  final onboardingRequest = ValueNotifier<int>(0);
  void requestOnboarding() => onboardingRequest.value++;

  void setUi({bool? onboarded, bool? followSystemTheme, double? textScale, bool? compact,
      bool? desktopNotifications, bool? phoneAccess}) {
    this.onboarded = onboarded ?? this.onboarded;
    this.followSystemTheme = followSystemTheme ?? this.followSystemTheme;
    this.textScale = (textScale ?? this.textScale).clamp(0.8, 1.5);
    this.compact = compact ?? this.compact;
    this.desktopNotifications = desktopNotifications ?? this.desktopNotifications;
    this.phoneAccess = phoneAccess ?? this.phoneAccess;
    _changed();
  }

  /// Cor do tema personalizável (rosa por padrão).
  Color customColor = const Color(0xFFFF4FA3);

  void setCustomColor(Color c, {bool select = true}) {
    customColor = c;
    if (select) theme = StephanieTheme.personalizado;
    _changed();
  }

  List<CardKind> get hidden => CardKind.values
      .where((k) => !left.contains(k) && !right.contains(k))
      .toList();

  /// Só para testes: outro arquivo de configurações.
  static File? settingsFileOverride;

  static File get settingsFile {
    if (settingsFileOverride != null) return settingsFileOverride!;
    final env = Platform.environment;
    final String base;
    if (Platform.isWindows) {
      base = '${env['APPDATA'] ?? '.'}\\TechLab\\Stephanie';
    } else if (Platform.isMacOS) {
      base = '${env['HOME']}/Library/Application Support/Stephanie';
    } else {
      base = '${env['XDG_CONFIG_HOME'] ?? '${env['HOME']}/.config'}/stephanie';
    }
    return File('$base${Platform.pathSeparator}settings.json');
  }

  Future<void> load() async {
    if (!persist) return;
    try {
      final f = settingsFile;
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      customColor = Color(j['customColor'] as int? ?? 0xFFFF4FA3);
      // Quem já tinha configurações não passa pelos primeiros passos.
      onboarded = j['onboarded'] as bool? ?? true;
      startInNotch = j['startInNotch'] as bool? ?? true;
      desktopWidgetsOn = j['desktopWidgetsOn'] as bool? ?? false;
      if (j['desktopWidgets'] is List) desktopWidgets = WidgetBoardData({'items': j['desktopWidgets']}).items;
      followSystemTheme = j['followSystemTheme'] as bool? ?? false;
      textScale = (j['textScale'] as num?)?.toDouble() ?? 1.0;
      compact = j['compact'] as bool? ?? false;
      desktopNotifications = j['desktopNotifications'] as bool? ?? true;
      phoneAccess = j['phoneAccess'] as bool? ?? false;
      updateCheckMinutes = j['updateCheckMinutes'] as int? ?? 60;
      phoneToken = j['phoneToken'] as String? ?? '';
      phonePort = j['phonePort'] as int? ?? 8765;
      usage.load(j['usage'] as Map<String, dynamic>?);
      theme = StephanieTheme.values.firstWhere(
        (t) => t.name == j['theme'],
        orElse: () => StephanieTheme.limao,
      );
      List<CardKind> cards(Object? v) => [
            for (final n in (v as List? ?? const []))
              ...CardKind.values.where((k) => k.name == n),
          ];
      if (j.containsKey('left')) left = cards(j['left']);
      if (j.containsKey('right')) right = cards(j['right']);
      right.removeWhere(left.contains);
      // Quem vem de uma versão antiga ganha o card Tempo no lugar de Ações
      // rápidas, uma vez só (Ações rápidas volta em Configurações > Cards).
      if ((j['layoutVersion'] as int? ?? 1) < 2 && !left.contains(CardKind.time) && !right.contains(CardKind.time)) {
        final col = left.contains(CardKind.actions) ? left : right;
        final i = col.indexOf(CardKind.actions);
        if (i >= 0) {
          col[i] = CardKind.time;
        } else {
          right.add(CardKind.time);
        }
      }
      worldClocks = [for (final z in (j['worldClocks'] as List? ?? const [])) '$z'];
      cardWeights = {
        for (final e in ((j['cardSizes'] as Map?) ?? const {}).entries)
          for (final k in CardKind.values.where((k) => k.name == e.key))
            k: ((e.value as num?)?.toDouble() ?? 1.0).clamp(0.2, 5.0),
      };
      servers = [
        for (final s in (j['servers'] as List? ?? const []))
          ServerConfig.fromJson(s as Map<String, dynamic>, SecretStore.reveal),
      ];
      calendars = [
        for (final c in (j['calendars'] as List? ?? const []))
          CalendarSource.fromJson(c as Map<String, dynamic>),
      ];
      tasks = [
        for (final t in (j['tasks'] as List? ?? const []))
          TaskItem.fromJson(t as Map<String, dynamic>),
      ];
      models = [
        for (final m in (j['models'] as List? ?? const []))
          AiModelConfig.fromJson(m as Map<String, dynamic>, SecretStore.reveal),
      ];
      voices = [
        for (final v in (j['voices'] as List? ?? const []))
          VoiceConfig.fromJson(v as Map<String, dynamic>, SecretStore.reveal),
      ];
      activeModelId = j['activeModel'] as String?;
      autoConnectAi = j['autoConnectAi'] as bool? ?? true;
      showHistory = j['showHistory'] as bool? ?? false;
      // 'terminal' era o nome antigo dos Bastidores.
      final lp = j['leftPanel'] == 'terminal' ? 'activity' : j['leftPanel'];
      leftPanel = LeftPanel.values.firstWhere((v) => v.name == lp,
          orElse: () => LeftPanel.none);
      saveConversations = j['saveConversations'] as bool? ?? true;
      alertsEnabled = j['alertsEnabled'] as bool? ?? true;
      wakeWord = j['wakeWord'] as bool? ?? false;
      knowledge.folders = [
        for (final f in (j['knowledgeFolders'] as List? ?? const []))
          f as String
      ];
      wakeClaps = j['wakeClaps'] as bool? ?? false;
      wakeSnaps = j['wakeSnaps'] as bool? ?? false;
      wakeSensitivity = (j['wakeSensitivity'] as num?)?.toDouble() ?? 0.5;
      speakAlerts = j['speakAlerts'] as bool? ?? false;
      selectedServerId = j['selectedServer'] as String?;
      voiceConversation = j['voiceConversation'] as bool? ?? false;
      if (j['stt'] is Map) {
        stt = SttConfig.fromJson(
            j['stt'] as Map<String, dynamic>, SecretStore.reveal);
      }
      dismissedSources = {
        for (final d in (j['dismissedSources'] as List? ?? const []))
          d as String,
      };
      activeVoiceId = j['activeVoice'] as String?;
      features.load(j['features'] as Map<String, dynamic>?);
      knowledge.embedder = features.semanticSearch
          ? OllamaEmbedder(model: features.embedModel)
          : null;
      final before = voices.length;
      dedupeVoices();
      _repairNames();
      if (voices.length != before) _changed();
      language = AppLanguage.values.firstWhere((l) => l.name == j['language'],
          orElse: () => AppLanguage.ptBR);
      I18n.set(language);
      final name = (j['assistantName'] as String? ?? '').trim();
      assistantName = name.isEmpty ? kDefaultAssistantName : name;
      _syncVocabulary();
      notifyListeners();
    } catch (e) {
      debugPrint('Stephanie: não foi possível ler as configurações: $e');
    }
  }

  Map<String, dynamic> toJson() => {
        'version': kAppVersion,
        'theme': theme.name,
        'customColor': customColor.toARGB32(),
        'onboarded': onboarded,
        'startInNotch': startInNotch,
        'desktopWidgetsOn': desktopWidgetsOn,
        'desktopWidgets': [
          for (final e in desktopWidgets.entries)
            {'k': e.key.name, if (e.value != null) 'x': e.value!.dx, if (e.value != null) 'y': e.value!.dy},
        ],
        'followSystemTheme': followSystemTheme,
        'textScale': textScale,
        'compact': compact,
        'desktopNotifications': desktopNotifications,
        'phoneAccess': phoneAccess,
        'updateCheckMinutes': updateCheckMinutes,
        'phoneToken': phoneToken,
        'phonePort': phonePort,
        'usage': usage.toJson(),
        'layoutVersion': layoutVersion,
        'worldClocks': worldClocks,
        'cardSizes': {for (final e in cardWeights.entries) e.key.name: e.value},
        'left': [for (final k in left) k.name],
        'right': [for (final k in right) k.name],
        'servers': [for (final s in servers) s.toJson(SecretStore.protect)],
        'calendars': [for (final c in calendars) c.toJson()],
        'tasks': [for (final t in tasks) t.toJson()],
        'assistantName': assistantName,
        'language': language.name,
        'activeModel': activeModelId,
        'autoConnectAi': autoConnectAi,
        'showHistory': showHistory,
        'leftPanel': leftPanel.name,
        'saveConversations': saveConversations,
        'alertsEnabled': alertsEnabled,
        'wakeWord': wakeWord,
        'knowledgeFolders': knowledge.folders,
        'wakeClaps': wakeClaps,
        'wakeSnaps': wakeSnaps,
        'wakeSensitivity': wakeSensitivity,
        'speakAlerts': speakAlerts,
        'selectedServer': selectedServerId,
        'voiceConversation': voiceConversation,
        'stt': stt.toJson(SecretStore.protect),
        'dismissedSources': dismissedSources.toList(),
        'activeVoice': activeVoiceId,
        'models': [for (final m in models) m.toJson(SecretStore.protect)],
        'voices': [for (final v in voices) v.toJson(SecretStore.protect)],
        'features': features.toJson(),
      };

  /// O nome da assistente vira dica de vocabulário para a transcrição.
  void _syncVocabulary() {
    final ascii = assistantName.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    SttEngine.vocabulary = '${ascii.isEmpty ? kDefaultAssistantName : ascii}.';
  }

  /// Nomes salvos com "Â·" (texto convertido duas vezes numa versão antiga).
  void _repairNames() {
    String fix(String s) => s.replaceAll('Ã‚Â·', '·').replaceAll('Â·', '·');
    for (var i = 0; i < models.length; i++) {
      final m = models[i];
      if (fix(m.name) != m.name) models[i] = m.copyWith(name: fix(m.name));
    }
  }

  Timer? _saveTimer;

  /// Rodando em `flutter test`: nunca grava no arquivo real de configurações.
  static final bool _isTest = Platform.environment.containsKey('FLUTTER_TEST');

  void _changed() {
    notifyListeners();
    if (!persist) return;
    _saveTimer?.cancel();
    // O arquivo é escolhido agora, não daqui a 400 ms: assim um teste que troca
    // o arquivo e depois o devolve nunca grava no arquivo de quem usa o app.
    final f = settingsFile;
    if (_isTest && settingsFileOverride == null) return;
    _saveTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        await f.parent.create(recursive: true);
        await f.writeAsString(
            const JsonEncoder.withIndent('  ').convert(toJson()));
      } catch (e) {
        debugPrint('Stephanie: não foi possível salvar: $e');
      }
    });
  }

  // ---- Tema
  void setTheme(StephanieTheme t) {
    theme = t;
    _changed();
  }

  // ---- Disposição dos cards
  /// Move [card] para a coluna indicada, na posição de [onto] (ou no fim).
  void moveCard(CardKind card, {required bool toLeft, CardKind? onto}) {
    if (card == onto) return;
    final from =
        left.contains(card) ? left : (right.contains(card) ? right : null);
    final target = toLeft ? left : right;
    final fromIndex = from?.indexOf(card) ?? -1;
    final ontoIndex = onto == null ? -1 : target.indexOf(onto);
    from?.remove(card);
    if (onto == null || ontoIndex < 0) {
      target.add(card);
    } else {
      var i = target.indexOf(onto);
      if (identical(from, target) && fromIndex < ontoIndex) i += 1;
      target.insert(i, card);
    }
    _changed();
  }

  void hideCard(CardKind card) {
    left.remove(card);
    right.remove(card);
    _changed();
  }

  void showCard(CardKind card) {
    if (!hidden.contains(card)) return;
    (left.length <= right.length ? left : right).add(card);
    _changed();
  }

  void resetLayout() {
    left = [...defaultLeft];
    right = [...defaultRight];
    _changed();
  }

  // ---- Servidores
  /// Status de todos os servidores salvos (compartilhado entre card e Configurações).
  late final ServerMonitor serverMonitor =
      ServerMonitor(() => servers, onHostKey: rememberHostKey);

  /// Servidor que o card está mostrando.
  String? selectedServerId;

  ServerConfig? get selectedServer {
    for (final s in servers) {
      if (s.id == selectedServerId) return s;
    }
    return servers.isEmpty ? null : servers.first;
  }

  void selectServer(String id) {
    selectedServerId = id;
    serverMonitor.focusId = id;
    _changed();
    final s = selectedServer;
    // Ao trocar, mostra dados frescos se os últimos forem antigos.
    final last = s == null ? null : serverMonitor.lastCheck(s.id);
    if (s != null &&
        live &&
        (last == null || DateTime.now().difference(last).inSeconds > 20)) {
      serverMonitor.check(s);
    }
  }

  /// Salva um servidor novo e já passa a mostrá-lo.
  void addServer(ServerConfig s) {
    servers.add(s);
    selectedServerId = s.id;
    serverMonitor.focusId = s.id;
    _changed();
  }

  /// Troca os dados de um servidor salvo (mesmo id). Se o endereço mudou,
  /// a impressão digital antiga não vale mais.
  void updateServer(ServerConfig updated) {
    final i = servers.indexWhere((s) => s.id == updated.id);
    if (i < 0) return;
    final old = servers[i];
    if (updated.hostKey.isEmpty &&
        old.sshHost == updated.sshHost &&
        old.sshPort == updated.sshPort) {
      updated.hostKey = old.hostKey;
    }
    servers[i] = updated;
    serverMonitor.forget(updated.id);
    _changed();
  }

  /// Grava a impressão digital do servidor na primeira conexão SSH.
  void rememberHostKey(String id, String fingerprint) {
    for (final s in servers) {
      if (s.id == id && s.hostKey.isEmpty) s.hostKey = fingerprint;
    }
    _changed();
  }

  void removeServer(String id) {
    servers.removeWhere((s) => s.id == id);
    serverMonitor.forget(id);
    if (selectedServerId == id) {
      selectedServerId = servers.isEmpty ? null : servers.first.id;
    }
    serverMonitor.focusId = selectedServer?.id;
    _changed();
  }

  // ---- Agendas
  void addCalendar(CalendarSource c) {
    calendars.add(c);
    _changed();
  }

  void removeCalendar(String id) {
    calendars.removeWhere((c) => c.id == id);
    _changed();
  }

  // ---- Nome
  void setAssistantName(String name) {
    final n = name.trim();
    assistantName = n.isEmpty ? kDefaultAssistantName : n;
    _syncVocabulary();
    _changed();
  }

  // ---- Modelos de IA
  void addModel(AiModelConfig m) {
    models.add(m);
    activeModelId ??= m.id;
    _changed();
  }

  void removeModel(String id) {
    for (final m in models) {
      if (m.id == id && m.sourceId != null) dismissedSources.add(m.sourceId!);
    }
    models.removeWhere((m) => m.id == id);
    if (activeModelId == id) {
      activeModelId = models.isEmpty ? null : models.first.id;
    }
    _changed();
  }

  static File get conversationsFile => File(
      '${settingsFile.parent.path}${Platform.pathSeparator}conversations.json');

  /// Liga as conversas salvas (chamado depois de carregar as configurações).
  Future<void> setupConversations() async {
    if (!persist || !saveConversations) return;
    chat.storage = conversationsFile;
    await chat.loadSaved();
  }

  void setSaveConversations(bool v) {
    saveConversations = v;
    chat.storage = (persist && v) ? conversationsFile : null;
    if (!v) {
      try {
        if (conversationsFile.existsSync()) conversationsFile.deleteSync();
      } catch (_) {}
      chat.saved.clear();
    }
    _changed();
  }

  void setAlertsEnabled(bool v) {
    alertsEnabled = v;
    _changed();
  }

  void setSpeakAlerts(bool v) {
    speakAlerts = v;
    _changed();
  }

  /// Bastidores ou projetos, à esquerda da rede (um de cada vez).
  LeftPanel leftPanel = LeftPanel.none;

  void toggleLeftPanel(LeftPanel panel) {
    leftPanel = leftPanel == panel ? LeftPanel.none : panel;
    _changed();
  }

  void toggleHistory() {
    showHistory = !showHistory;
    _changed();
  }

  void setAutoConnectAi(bool v) {
    autoConnectAi = v;
    _changed();
  }

  bool hasSource(String sourceId) => models.any((m) => m.sourceId == sourceId);

  /// Adiciona as IAs encontradas que estão prontas e ainda não estão na lista.
  /// Devolve os nomes das que foram conectadas agora.
  List<String> applyDiscovery(List<DiscoveredAi> found,
      {bool includeDismissed = false}) {
    final added = <AiModelConfig>[];
    for (final d in found) {
      if (!d.ready || hasSource(d.sourceId)) continue;
      if (!includeDismissed && dismissedSources.contains(d.sourceId)) continue;
      final cfg = d.toConfig();
      models.add(cfg);
      added.add(cfg);
    }
    if (activeModel == null && models.isNotEmpty) {
      final sorted = [...models]..sort((a, b) =>
          providerRank(a.provider).compareTo(providerRank(b.provider)));
      activeModelId = sorted.first.id;
    }
    if (added.isNotEmpty) _changed();
    return [for (final m in added) m.name];
  }

  /// Conecta uma IA encontrada, mesmo que tenha sido removida antes.
  void connectDiscovered(DiscoveredAi d, {String? model}) {
    dismissedSources.remove(d.sourceId);
    final cfg = d.toConfig(model: model);
    models.add(cfg);
    activeModelId ??= cfg.id;
    _changed();
  }

  void setActiveModel(String id) {
    activeModelId = id;
    _changed();
  }

  void setModelStatus(String id, bool ok) {
    for (final m in models) {
      if (m.id == id) m.lastOk = ok;
    }
    _changed();
  }

  // ---- Vozes
  /// Junta vozes repetidas (mesma voz salva mais de uma vez), mantendo a ativa.
  void dedupeVoices() {
    String key(VoiceConfig v) =>
        '${v.provider.name}|${v.voice}|${v.piperModel}|${v.region}|${v.model}';
    final active = activeVoice;
    final seen = <String, VoiceConfig>{};
    if (active != null) seen[key(active)] = active;
    for (final v in voices) {
      seen.putIfAbsent(key(v), () => v);
    }
    voices = [
      for (final v in voices)
        if (identical(seen[key(v)], v)) v
    ];
  }

  /// Adiciona uma voz. Se a mesma voz já existe, só passa a usá-la.
  void addVoice(VoiceConfig v) {
    final same = voices.where((o) =>
        o.provider == v.provider &&
        o.voice == v.voice &&
        o.piperModel == v.piperModel &&
        o.region == v.region &&
        o.model == v.model);
    if (same.isNotEmpty) {
      activeVoiceId = same.first.id;
      _changed();
      return;
    }
    voices.add(v);
    activeVoiceId ??= v.id;
    _changed();
  }

  void removeVoice(String id) {
    voices.removeWhere((v) => v.id == id);
    if (activeVoiceId == id) {
      activeVoiceId = voices.isEmpty ? null : voices.first.id;
    }
    _changed();
  }

  void setActiveVoice(String id) {
    activeVoiceId = id;
    _changed();
  }

  // ---- Tarefas
  void addTask(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    tasks.add(TaskItem(id: newId(), text: t));
    _changed();
  }

  void toggleTask(String id) {
    for (final t in tasks) {
      if (t.id == id) t.done = !t.done;
    }
    _changed();
  }

  void removeTask(String id) {
    tasks.removeWhere((t) => t.id == id);
    _changed();
  }

  @override
  void dispose() {
    updates.dispose();
    focusTimers.dispose();
    notchAlert.dispose();
    _signInWatch?.cancel();
    subscriptionUsage.dispose();
    subscriptionInstalling.dispose();
    subscriptionLogin.dispose();
    subscriptionProblem.dispose();
    features.dispose();
    wake.dispose();
    dictation.dispose();
    widgetsHost.stop();
    alertCenter.dispose();
    serverMonitor.dispose();
    whisper.dispose();
    ollama.dispose();
    voice.dispose();
    chat.dispose();
    _saveTimer?.cancel();
    super.dispose();
  }
}

/// Dá acesso ao [AppController] em qualquer ponto da árvore.
class AppScope extends InheritedNotifier<AppController> {
  const AppScope({
    super.key,
    required AppController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  static AppController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

/// Abre um link no navegador padrão, sem depender de plugins.
Future<void> openUrl(String url) async {
  try {
    if (Platform.isWindows && url.startsWith('ms-settings:')) {
      await Process.start('explorer', [url]);
    } else if (Platform.isWindows) {
      await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
    } else if (Platform.isMacOS) {
      await Process.start('open', [url]);
    } else {
      await Process.start('xdg-open', [url]);
    }
  } catch (_) {}
}

/// Um aviso da ilha do modo notch.
class NotchAlert {
  const NotchAlert(this.title, this.body, this.icon, this.page, this.at);
  final String title, body;
  final IconData icon;

  /// Página que abre com um clique no aviso.
  final int page;
  final DateTime at;
}
