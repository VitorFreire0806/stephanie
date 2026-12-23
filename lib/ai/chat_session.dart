import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../voice/voices.dart';
import '../i18n/i18n.dart';
import '../knowledge/knowledge_base.dart';
import 'agent.dart';
import 'trace.dart';
import 'ai_models.dart';
import 'http_json.dart';

export 'trace.dart';

/// Uma mensagem da conversa.
class ChatMessage {
  const ChatMessage(this.role, this.text,
      {this.error = false, this.model, this.tools = const []});

  /// 'user' ou 'assistant'.
  final String role;
  final String text;
  final bool error;

  /// Modelo que respondeu (só nas respostas).
  final String? model;

  /// Ferramentas usadas para chegar à resposta (ex.: "ler_servidor").
  final List<String> tools;

  bool get fromUser => role == 'user';

  Map<String, dynamic> toJson() => {
        'role': role,
        'text': text,
        if (error) 'error': true,
        if (model != null) 'model': model,
        if (tools.isNotEmpty) 'tools': tools,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        j['role'] as String? ?? 'user',
        j['text'] as String? ?? '',
        error: j['error'] as bool? ?? false,
        model: j['model'] as String?,
        tools: [for (final t in (j['tools'] as List? ?? const [])) t as String],
      );
}

/// Um projeto: agrupa conversas e pode ter uma pasta própria.
class Project {
  Project({
    required this.id,
    required this.name,
    this.folder = '',
    this.notes = '',
    this.modelId,
    DateTime? created,
  }) : created = created ?? DateTime.now();

  final String id;
  String name;

  /// Modelo de IA do projeto (null = o mesmo da assistente).
  String? modelId;

  /// O projeto pode usar ferramentas (arquivos, servidores…). Modelos
  /// pequenos rendem mais sem elas: só escrevem a resposta.
  bool useTools = true;

  /// Pasta do projeto. Vazia = a pasta central (Documentos\Stephanie).
  String folder;

  /// Instruções do projeto, lembradas em toda conversa dele.
  String notes;
  final DateTime created;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'folder': folder,
        'notes': notes,
        if (modelId != null) 'model': modelId,
        if (!useTools) 'useTools': false,
        'created': created.toIso8601String(),
      };

  factory Project.fromJson(Map<String, dynamic> j) => _project(j)
    ..useTools = j['useTools'] as bool? ?? true;

  static Project _project(Map<String, dynamic> j) => Project(
        id: j['id'] as String? ?? ChatSession._newId(),
        name: j['name'] as String? ?? 'Projeto',
        folder: j['folder'] as String? ?? '',
        notes: j['notes'] as String? ?? '',
        modelId: j['model'] as String?,
        created: DateTime.tryParse(j['created'] as String? ?? ''),
      );
}

/// Projeto embutido "Geral" (trabalho pesado, sem precisar criar projeto).
const kGeneralProjectId = '__geral';

/// Pasta central, usada pelos projetos sem pasta própria.
String centralFolder() {
  final home = Platform.environment['USERPROFILE'] ??
      Platform.environment['HOME'] ??
      '.';
  final sep = Platform.pathSeparator;
  // Instalações antigas já têm arquivos em Documentos\TechLab\Stephanie: continuam lá.
  final old = '$home${sep}Documents${sep}TechLab${sep}Stephanie';
  if (Directory(old).existsSync()) return old;
  return '$home${sep}Documents${sep}Stephanie';
}

/// Arquivo arrastado para a conversa.
class ChatAttachment {
  ChatAttachment(this.name, {this.text, this.image});
  final String name;
  final String? text;
  final List<int>? image;
}

/// Uma conversa salva.
class Conversation {
  Conversation(
      {required this.id,
      required this.created,
      List<ChatMessage>? messages,
      this.projectId})
      : messages = messages ?? [];

  final String id;
  final DateTime created;

  /// Projeto da conversa (null = sem projeto).
  String? projectId;

  /// Modelo escolhido só para este chat (null = o do projeto ou o da assistente).
  String? modelId;

  /// Conversa onde a assistente principal manda tarefas para o projeto.
  bool delegated = false;

  /// Agente: um chat com nome e missão próprios dentro de um projeto
  /// (criado pela assistente). Vários agentes trabalham ao mesmo tempo.
  String? agentName;
  String? mission;
  DateTime updated = DateTime.now();
  final List<ChatMessage> messages;

  /// Fixada no topo da lista de chats.
  bool pinned = false;

  String get title {
    if (agentName != null) return 'Agente $agentName';
    if (delegated) return 'Tarefas da assistente';
    final first =
        messages.where((m) => m.fromUser).firstOrNull?.text ?? 'Nova conversa';
    return first.length > 48 ? '${first.substring(0, 48)}…' : first;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'created': created.toIso8601String(),
        'updated': updated.toIso8601String(),
        if (projectId != null) 'project': projectId,
        if (modelId != null) 'model': modelId,
        if (delegated) 'delegated': true,
        if (agentName != null) 'agent': agentName,
        if (mission != null) 'mission': mission,
        if (pinned) 'pinned': true,
        'messages': [for (final m in messages) m.toJson()],
      };

  factory Conversation.fromJson(Map<String, dynamic> j) => Conversation(
        id: j['id'] as String,
        created:
            DateTime.tryParse(j['created'] as String? ?? '') ?? DateTime.now(),
        messages: [
          for (final m in (j['messages'] as List? ?? const []))
            ChatMessage.fromJson(m as Map<String, dynamic>),
        ],
        projectId: j['project'] as String?,
      )
        ..modelId = j['model'] as String?
        ..delegated = j['delegated'] as bool? ?? false
        ..agentName = j['agent'] as String?
        ..mission = j['mission'] as String?
        ..pinned = j['pinned'] as bool? ?? false
        ..updated =
            DateTime.tryParse(j['updated'] as String? ?? '') ?? DateTime.now();
}

/// Resposta simples, sem streaming (usada nos testes).
typedef ChatSender = Future<AiReply> Function(
    AiModelConfig model, List<ChatTurn> turns, String system);

/// Pergunta à pessoa se uma ação pode ser feita.
typedef ConfirmAction = Future<bool> Function(String title, String detail);

/// Conversa com o modelo ativo: streaming, ferramentas, voz e histórico salvo.
class ChatSession extends ChangeNotifier {
  ChatSession({ChatSender? sender}) : _sender = sender;

  final ChatSender? _sender;

  /// Conversa aberta.
  Conversation current = Conversation(id: _newId(), created: DateTime.now());

  /// Conversas salvas, mais recentes primeiro (inclui a aberta, se tiver mensagens).
  final List<Conversation> saved = [];

  List<ChatMessage> get messages => current.messages;

  /// true enquanto espera a resposta. A rede de partículas acelera nesse tempo.
  final thinking = ValueNotifier<bool>(false);

  /// Texto da resposta enquanto está sendo escrito (null quando não há).
  final streaming = ValueNotifier<String?>(null);

  /// O que ela está fazendo agora ("Lendo o servidor…").
  final activity = ValueNotifier<String?>(null);

  /// true enquanto a resposta está sendo falada.
  final speaking = ValueNotifier<bool>(false);

  /// Erro da última tentativa de falar (a tela mostra um aviso).
  final voiceError = ValueNotifier<String?>(null);

  /// Ferramentas disponíveis nesta conversa.
  List<ToolSpec> Function() tools = () => const [];

  /// Pede aprovação para ações que mudam algo.
  ConfirmAction? confirm;

  /// Contexto extra para o sistema (ex.: trechos de documentos).
  Future<String?> Function(String question)? extraContext;

  /// Tokens gastos em cada volta do modelo (painel de custo).
  void Function(AiModelConfig model, int input, int output)? onUsage;

  /// Bastidores: o que a assistente está fazendo, passo a passo.
  final trace = ActivityTrace();

  /// Projetos (salvos junto com as conversas).
  final List<Project> projects = [];

  Project? projectById(String? id) =>
      id == null ? null : projects.where((p) => p.id == id).firstOrNull;

  /// Projeto da conversa aberta.
  Project? get currentProject => projectById(current.projectId);

  /// Pasta em uso: a do projeto aberto, ou a central.
  String get workFolder {
    final f = currentProject?.folder.trim() ?? '';
    return f.isEmpty ? centralFolder() : f;
  }

  Project addProject(String name, {String folder = '', String notes = ''}) {
    final p = Project(
        id: _newId(), name: name.trim().isEmpty ? 'Projeto' : name.trim(),
        folder: folder.trim(), notes: notes.trim());
    projects.add(p);
    notifyListeners();
    unawaited(_save());
    return p;
  }

  void updateProject(Project p) {
    notifyListeners();
    unawaited(_save());
  }

  /// Apaga o projeto. As conversas dele ficam, sem projeto.
  void deleteProject(String id) {
    projects.removeWhere((p) => p.id == id);
    for (final c in [...saved, current]) {
      if (c.projectId == id) c.projectId = null;
    }
    notifyListeners();
    unawaited(_save());
  }

  /// Escolhe o modelo de um chat (null = o do projeto ou o da assistente).
  void setConversationModel(String conversationId, String? modelId) {
    for (final c in [...saved, current]) {
      if (c.id == conversationId) c.modelId = modelId;
    }
    notifyListeners();
    unawaited(_save());
  }

  /// Modelo que responde numa conversa: o do chat, senão o do projeto,
  /// senão o principal (o da assistente).
  AiModelConfig? modelFor(Conversation c, AiModelConfig? main,
      List<AiModelConfig> all) {
    AiModelConfig? byId(String? id) =>
        id == null ? null : all.where((m) => m.id == id).firstOrNull;
    return byId(c.modelId) ?? byId(projectById(c.projectId)?.modelId) ?? main;
  }

  /// Projetos trabalhando agora numa tarefa da assistente (nome → modelo).
  final working = ValueNotifier<Map<String, String>>({});

  /// Quem está trabalhando agora (rótulo → sessão), para poder parar.
  final _workers = <String, ChatSession>{};
  bool _stopRequested = false;

  /// Para um projeto ou agente no meio do trabalho (o rótulo de [working]).
  void stopWorker(String label) {
    _workers[label]?._stopRequested = true;
    trace.add(TraceKind.info, tr('parado pela pessoa: {0}', [label]));
  }

  /// Chamado quando um projeto ou agente termina (rótulo, deu certo?).
  void Function(String label, bool ok)? onWorkerDone;
  final _projectQueue = <String, Future<void>>{};

  /// A assistente principal manda uma tarefa para um projeto. O modelo do
  /// projeto trabalha nela (com as ferramentas e a pasta do projeto) e a
  /// resposta volta para a assistente. Vários projetos rodam ao mesmo
  /// tempo; dois pedidos ao mesmo projeto entram na fila.
  Future<String> delegate(
    Project project,
    String task, {
    required AiModelConfig model,
    required String assistantName,
    required List<ToolSpec> Function() workerTools,
    Future<String?> Function(String question)? workerContext,
    Conversation? agent,
  }) async {
    // Cada agente tem a própria fila: agentes do mesmo projeto rodam juntos.
    final key = agent?.id ?? project.id;
    final previous = _projectQueue[key] ?? Future.value();
    final done = Completer<void>();
    _projectQueue[key] = done.future;
    await previous;
    var conv = agent ??
        [...saved, current]
            .where((c) => c.projectId == project.id && c.delegated && c.agentName == null)
            .firstOrNull;
    if (conv == null) {
      conv = Conversation(id: _newId(), created: DateTime.now(), projectId: project.id)
        ..delegated = true;
      saved.insert(0, conv);
    }
    final label = agent?.agentName == null ? project.name : '${project.name} · ${agent!.agentName}';
    final worker = ChatSession()
      ..current = conv
      ..tools = project.useTools ? workerTools : (() => const <ToolSpec>[])
      ..confirm = confirm
      ..onUsage = onUsage
      ..extraContext = workerContext;
    worker.projects.add(project);
    worker.trace.redirect(trace, '[$label] ');
    _workers[label] = worker;
    var ok = false;
    working.value = {...working.value, label: model.model};
    notifyListeners();
    try {
      final mission = agent?.mission;
      await worker.send(
          agent != null && conv.messages.isEmpty && mission != null && mission != task
              ? 'Sua missão neste projeto: $mission\n\nTarefa agora: $task'
              : task,
          model: model,
          assistantName: agent?.agentName == null
              ? '$assistantName (projeto ${project.name})'
              : '${agent!.agentName}, agente do projeto ${project.name}');
      final last = conv.messages.lastOrNull;
      if (last == null || last.fromUser) return 'O projeto não respondeu.';
      ok = !last.error;
      return last.error ? 'O projeto ${project.name} falhou: ${last.text}' : last.text;
    } finally {
      _workers.remove(label);
      onWorkerDone?.call(label, ok);
      working.value = {...working.value}..remove(label);
      done.complete();
      if (identical(_projectQueue[key], done.future)) {
        _projectQueue.remove(key);
      }
      notifyListeners();
      unawaited(_save());
    }
  }

  /// Cria um agente (chat com nome e missão) num projeto.
  Conversation addAgent(Project project, String name, String mission, {String? modelId}) {
    final c = Conversation(id: _newId(), created: DateTime.now(), projectId: project.id)
      ..delegated = true
      ..agentName = name.trim().isEmpty ? 'Agente' : name.trim()
      ..mission = mission.trim()
      ..modelId = modelId;
    saved.insert(0, c);
    notifyListeners();
    unawaited(_save());
    return c;
  }

  /// Agentes de um projeto.
  List<Conversation> agentsOf(String projectId) =>
      [for (final c in saved) if (c.projectId == projectId && c.agentName != null) c];

  /// Move uma conversa para um projeto (ou tira, com null).
  void moveToProject(String conversationId, String? projectId) {
    for (final c in [...saved, current]) {
      if (c.id == conversationId) c.projectId = projectId;
    }
    notifyListeners();
    unawaited(_save());
  }

  /// Fixa (ou solta) uma conversa no topo da lista.
  void togglePin(String conversationId) {
    for (final c in [...saved, current]) {
      if (c.id == conversationId) c.pinned = !c.pinned;
    }
    notifyListeners();
    unawaited(_save());
  }

  /// Conversas de um projeto (null = sem projeto): as fixadas primeiro, depois
  /// as mais recentes.
  List<Conversation> conversationsOf(String? projectId) {
    final all = [
      ...saved,
      if (current.messages.isNotEmpty && !saved.contains(current)) current,
    ]..sort((a, b) => a.pinned != b.pinned ? (a.pinned ? -1 : 1) : b.updated.compareTo(a.updated));
    return [for (final c in all) if (c.projectId == projectId) c];
  }

  /// Arquivos arrastados para a janela, que vão junto com a próxima pergunta.
  final attachments = ValueNotifier<List<ChatAttachment>>([]);
  List<ChatAttachment> _sending = const [];

  static const _imageExt = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp'};

  /// Lê os arquivos (texto, PDF, Word, planilhas em CSV, código, imagens).
  /// Devolve os nomes que não deu para ler.
  Future<List<String>> attachFiles(List<String> paths) async {
    final added = <ChatAttachment>[], failed = <String>[];
    for (final path in paths.take(10)) {
      final f = File(path);
      final name = path.split(RegExp(r'[\\/]')).last;
      final dot = name.lastIndexOf('.');
      final ext = dot < 0 ? '' : name.substring(dot).toLowerCase();
      try {
        if (!f.existsSync()) throw const FileSystemException();
        final size = f.lengthSync();
        if (_imageExt.contains(ext)) {
          if (size > 8 * 1024 * 1024) throw const FileSystemException();
          added.add(ChatAttachment(name, image: await f.readAsBytes()));
        } else {
          if (size > 25 * 1024 * 1024) throw const FileSystemException();
          var text = (await KnowledgeBase.extractText(f, ext)).trim();
          if (text.isEmpty) throw const FileSystemException();
          if (text.length > 60000) text = '${text.substring(0, 60000)}\n[…arquivo cortado…]';
          added.add(ChatAttachment(name, text: text));
        }
      } catch (_) {
        failed.add(name);
      }
    }
    if (added.isNotEmpty) attachments.value = [...attachments.value, ...added];
    return failed;
  }

  void removeAttachment(ChatAttachment a) =>
      attachments.value = [...attachments.value]..remove(a);

  /// Imagens que uma ferramenta pediu para anexar (ex.: print da tela).
  final _pendingImages = <AgentImage>[];

  void attachImage(List<int> bytes) =>
      _pendingImages.add(AgentImage.fromBytes(bytes));

  /// Fala que está acontecendo agora (para poder interromper).
  _SpeechQueue? _activeSpeech;

  /// Para a fala na hora (botão, atalho ou a pessoa falando por cima).
  void stopSpeaking() {
    _activeSpeech?.stop();
    VoiceEngine.stopPlayback();
  }

  /// Pedido resolvido direto no código (sem modelo): mostra e fala a resposta.
  void addLocalExchange(String question, String answer, {VoiceConfig? voice}) {
    current.messages
      ..add(ChatMessage('user', question.trim()))
      ..add(ChatMessage('assistant', answer, model: kDirectModel));
    current.updated = DateTime.now();
    trace.add(TraceKind.question, question.trim());
    trace.add(TraceKind.answer, tr('resolvido direto no software, sem modelo'), detail: answer);
    if (voice != null) {
      final s = _SpeechQueue(voice, speaking, voiceError);
      _activeSpeech = s;
      s.add(answer, flush: true);
    }
    notifyListeners();
    unawaited(_save());
  }

  /// Mensagem da assistente sem passar pelo modelo (ex.: resumo do dia).
  void addAssistantNote(String text) {
    current.messages.add(ChatMessage('assistant', text, model: kNoteModel));
    current.updated = DateTime.now();
    notifyListeners();
    unawaited(_save());
  }

  /// Onde as conversas ficam salvas (null = não salva).
  File? storage;

  static String _newId() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  static String systemPrompt(String name) =>
      'Você é $name, uma assistente de inteligência artificial. '
      'Responda em português do Brasil, de forma clara, simpática e direta. '
      'Prefira respostas curtas, a não ser que peçam detalhes. '
      'Quando a pergunta for sobre o computador, os servidores, a agenda, as tarefas ou os '
      'documentos da pessoa, use as ferramentas disponíveis em vez de adivinhar. '
      'Antes de uma ação que muda algo (por exemplo, um comando no servidor), explique em uma '
      'frase o que vai fazer; a pessoa ainda vai aprovar. '
      'A tela desenha Markdown: use tabela para comparar e bloco de código para código. '
      'Quando números ficarem mais claros num gráfico, escreva um bloco assim, só com dados reais:\n'
      '```grafico\ntipo: barras\ntitulo: Vendas\nunidade: €\nJan: 120\nFev: 98\n```\n'
      'O tipo pode ser barras, linha ou pizza. Com mais de uma série: "series: 2025; 2026" e "Jan: 120; 150".';

  // -------------------------------------------------------------------------
  // Conversas salvas

  Future<void> loadSaved() async {
    final f = storage;
    if (f == null || !await f.exists()) return;
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      saved
        ..clear()
        ..addAll([
          for (final c in (j['conversations'] as List? ?? const []))
            Conversation.fromJson(c as Map<String, dynamic>),
        ]);
      saved.sort((a, b) => b.updated.compareTo(a.updated));
      projects
        ..clear()
        ..addAll([
          for (final p in (j['projects'] as List? ?? const []))
            Project.fromJson(p as Map<String, dynamic>),
        ]);
      notifyListeners();
    } catch (e) {
      debugPrint('Stephanie: não foi possível ler as conversas: $e');
    }
  }

  Future<void> _save() async {
    final f = storage;
    if (f == null) return;
    if (current.messages.isNotEmpty && !saved.contains(current)) {
      saved.insert(0, current);
    }
    saved.sort((a, b) => b.updated.compareTo(a.updated));
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode({
        'projects': [for (final p in projects) p.toJson()],
        'conversations': [for (final c in saved.take(300)) c.toJson()],
      }));
    } catch (e) {
      debugPrint('Stephanie: não foi possível salvar as conversas: $e');
    }
  }

  /// Conversa nova. Sem [projectId], continua no projeto da conversa aberta.
  void newConversation({String? projectId, bool keepProject = true}) {
    if (thinking.value) return;
    current = Conversation(
        id: _newId(),
        created: DateTime.now(),
        projectId: projectId ?? (keepProject ? current.projectId : null));
    notifyListeners();
  }

  void open(String id) {
    if (thinking.value) return;
    for (final c in saved) {
      if (c.id == id) current = c;
    }
    notifyListeners();
  }

  void deleteConversation(String id) {
    saved.removeWhere((c) => c.id == id);
    if (current.id == id) {
      current = Conversation(
          id: _newId(), created: DateTime.now(), projectId: current.projectId);
    }
    notifyListeners();
    _save();
  }

  /// Limpa a conversa aberta (e a remove das salvas).
  void clear() => deleteConversation(current.id);

  // -------------------------------------------------------------------------
  // Enviar

  /// Envia [text] para [model] e acrescenta a resposta à conversa.
  /// Se houver [voice], a resposta é falada frase a frase enquanto chega.
  Future<void> send(
    String text, {
    required AiModelConfig? model,
    required String assistantName,
    VoiceConfig? voice,
  }) async {
    final t = text.trim();
    if (t.isEmpty || thinking.value) return;
    final conv = current;
    _sending = attachments.value;
    attachments.value = const [];
    conv.messages.add(ChatMessage('user',
        _sending.isEmpty ? t : '$t\n${_sending.map((a) => '📎 ${a.name}').join('\n')}'));
    conv.updated = DateTime.now();
    if (model == null) {
      conv.messages.add(const ChatMessage('assistant',
          'Ainda não há um modelo de IA conectado. Abra Configurações > Modelos de IA.',
          error: true));
      notifyListeners();
      return;
    }
    thinking.value = true;
    notifyListeners();
    final started = DateTime.now();
    trace.add(TraceKind.question, t,
        detail: tr('Modelo: {0}', ['${model.name} (${model.model})']) +
            (currentProject == null ? '' : '\n${tr('Projeto: {0}', [currentProject!.name])}'));
    final speech =
        voice == null ? null : _SpeechQueue(voice, speaking, voiceError);
    _activeSpeech = speech;
    _pendingImages.clear();
    try {
      final reply = _sender != null
          ? await _simple(model, assistantName, conv)
          : await _agent(model, assistantName, conv, t, speech);
      final answer = cleanReply(reply.text);
      final secs = DateTime.now().difference(started).inMilliseconds / 1000;
      trace.add(TraceKind.answer,
          tr('resposta em {0} s · {1} caracteres', [secs.toStringAsFixed(1), answer.length]) +
              (reply.tools.isEmpty ? '' : ' · ${tr('{0} ferramenta(s)', [reply.tools.length])}'),
          detail: answer);
      conv.messages.add(ChatMessage(
          'assistant', answer.isEmpty ? '(resposta vazia)' : answer,
          model: reply.model ?? model.model, tools: reply.tools));
      if (speech != null && _sender != null) speech.add(answer, flush: true);
    } catch (e) {
      trace.add(TraceKind.error, tr('falhou: {0}', ['${e is HttpFailure ? e.message : e}']));
      conv.messages.add(ChatMessage('assistant',
          'Não consegui responder: ${e is HttpFailure ? e.message : e}',
          error: true));
    } finally {
      streaming.value = null;
      activity.value = null;
      thinking.value = false;
      conv.updated = DateTime.now();
      notifyListeners();
      unawaited(_save());
    }
    await speech?.done();
  }

  /// Caminho simples (testes): uma chamada, sem streaming nem ferramentas.
  Future<_Reply> _simple(
      AiModelConfig model, String name, Conversation conv) async {
    final turns = [
      for (final m in conv.messages)
        if (!m.error) ChatTurn(m.role, m.text),
    ];
    final r = await _sender!(model, turns, systemPrompt(name));
    return _Reply(r.text, r.servedBy, const []);
  }

  /// Ciclo do agente: streaming, ferramentas (com aprovação) e voz por frase.
  Future<_Reply> _agent(AiModelConfig model, String name, Conversation conv,
      String question, _SpeechQueue? speech) async {
    final client = AgentClient(model);
    final specs = tools();
    final msgs = <AgentMsg>[
      for (final m in conv.messages)
        if (!m.error)
          m.fromUser ? AgentMsg.user(m.text) : AgentMsg.assistant(m.text),
    ];
    // Arquivos arrastados: o texto e as imagens vão junto com esta pergunta.
    if (_sending.isNotEmpty && msgs.isNotEmpty) {
      final files = _sending.where((a) => a.text != null);
      final last = msgs.removeLast();
      msgs.add(AgentMsg.user(
          [
            last.text,
            for (final a in files) '\n--- Arquivo "${a.name}" ---\n${a.text}',
          ].join('\n'),
          images: [
            for (final a in _sending)
              if (a.image != null) AgentImage.fromBytes(a.image!)
          ]));
      trace.add(TraceKind.context, tr('{0} arquivo(s) anexado(s)', [_sending.length]),
          detail: _sending.map((a) => a.name).join('\n'));
      _sending = const [];
    }
    var system = systemPrompt(name);
    final project = currentProject;
    if (project != null) {
      system = '$system\n\nVocê está no projeto "${project.name}". Pasta do projeto: $workFolder.'
          '${project.notes.isEmpty ? '' : '\nInstruções do projeto: ${project.notes}'}';
    }
    final extra = await extraContext?.call(question);
    if (extra != null && extra.trim().isNotEmpty) {
      system = '$system\n\n$extra';
      trace.add(TraceKind.context,
          tr('contexto: {0}', [_contextSummary(extra)]),
          detail: extra);
    }
    trace.add(TraceKind.info,
        tr('{0} ferramentas disponíveis', [specs.length]),
        detail: specs.map((s) => s.name).join(', '));
    final used = <String>[];
    String? servedBy;
    final shown = StringBuffer();

    for (var step = 0; step < 8; step++) {
      if (_stopRequested) {
        _stopRequested = false;
        throw HttpFailure(tr('Parado pela pessoa.'));
      }
      final stepStart = DateTime.now();
      trace.add(TraceKind.model,
          tr('chamando {0}', [model.model]) + (step == 0 ? '' : ' (${tr('passo {0}', [step + 1])})'),
          detail: tr('{0} mensagens no histórico enviado', [msgs.length]));
      var thinkOpen = false;
      final result = await client.turn(
        msgs,
        system: system,
        tools: specs,
        onThinking: trace.thinking,
        onText: (d) {
          // Modelos como o DeepSeek-R1 pensam dentro de <think>…</think>.
          var rest = d;
          while (rest.isNotEmpty) {
            if (thinkOpen) {
              final end = rest.indexOf('</think>');
              trace.thinking(end < 0 ? rest : rest.substring(0, end));
              if (end < 0) break;
              thinkOpen = false;
              rest = rest.substring(end + 8);
            } else {
              final start = rest.indexOf('<think>');
              if (start < 0) break;
              thinkOpen = true;
              rest = rest.substring(start + 7);
            }
          }
          shown.write(d);
          final visible = liveText(shown.toString());
          if (visible.isNotEmpty) {
            streaming.value = visible;
            activity.value = null;
          }
          speech?.add(d);
        },
      );
      servedBy = result.servedBy ?? servedBy;
      trace.endThinking();
      onUsage?.call(model, result.inputTokens, result.outputTokens);
      final ms = DateTime.now().difference(stepStart).inMilliseconds;
      trace.add(TraceKind.info,
          tr('modelo respondeu em {0} s', [(ms / 1000).toStringAsFixed(1)]) +
              (result.calls.isEmpty ? '' : ' ${tr('pedindo {0}', [result.calls.map((c) => c.name).join(', ')])}'));
      if (result.calls.isEmpty) {
        speech?.add('', flush: true);
        return _Reply(shown.toString(), servedBy, used);
      }
      msgs.add(AgentMsg.assistant(result.text,
          calls: result.calls, raw: result.raw));
      // As que pedem aprovação vão uma de cada vez (uma janela por vez); as
      // outras rodam ao mesmo tempo — assim vários projetos trabalham juntos.
      final outputs = List<AgentMsg?>.filled(result.calls.length, null);
      final running = <Future<void>>[];
      for (var i = 0; i < result.calls.length; i++) {
        final call = result.calls[i];
        final spec = specs.where((s) => s.name == call.name).firstOrNull;
        used.add(call.name);
        final argsText = call.args.isEmpty ? '' : jsonEncode(call.args);
        trace.add(TraceKind.tool,
            '${call.name}${argsText.isEmpty ? '' : ' ${argsText.length > 90 ? '${argsText.substring(0, 90)}…' : argsText}'}',
            detail: argsText);
        if (spec == null) {
          trace.add(TraceKind.error, tr('ferramenta desconhecida: {0}', [call.name]));
          outputs[i] = AgentMsg.tool(call.id, call.name, 'Ferramenta desconhecida.',
              isError: true);
          continue;
        }
        activity.value = toolActivity(call.name);
        if (spec.confirm != null) {
          final ok = await (confirm?.call(
                  'Permitir esta ação?', spec.confirm!(call.args)) ??
              Future.value(false));
          trace.add(TraceKind.info, ok ? tr('aprovado pela pessoa') : tr('NÃO aprovado pela pessoa'));
          if (!ok) {
            outputs[i] = AgentMsg.tool(
                call.id, call.name, 'A pessoa não autorizou esta ação.',
                isError: true);
            continue;
          }
        }
        running.add(_runTool(spec, call).then((m) => outputs[i] = m));
      }
      await Future.wait(running);
      msgs.addAll(outputs.whereType<AgentMsg>());
      // Imagens pedidas por ferramentas (ex.: ver_tela) vão para o modelo.
      if (_pendingImages.isNotEmpty) {
        msgs.add(AgentMsg.user(
            '(Imagem anexada pela ferramenta: a captura da tela agora.)',
            images: [..._pendingImages]));
        _pendingImages.clear();
      }
      // A próxima volta continua o texto; separa do que já foi mostrado.
      if (shown.isNotEmpty) shown.write('\n\n');
    }
    return _Reply(shown.toString(), servedBy, used);
  }

  Future<AgentMsg> _runTool(ToolSpec spec, ToolCall call) async {
    try {
      final t0 = DateTime.now();
      final out = await spec.run(call.args).timeout(spec.timeout);
      final firstLine = out.trim().split('\n').first;
      trace.add(TraceKind.result,
          '${call.name} · ${DateTime.now().difference(t0).inMilliseconds} ms · '
          '${firstLine.length > 100 ? '${firstLine.substring(0, 100)}…' : firstLine}',
          detail: out);
      return AgentMsg.tool(call.id, call.name,
          out.length > 12000 ? '${out.substring(0, 12000)}…' : out);
    } catch (e) {
      trace.add(TraceKind.error, tr('{0} falhou: {1}', [call.name, '${e is HttpFailure ? e.message : e}']));
      return AgentMsg.tool(
          call.id, call.name, 'Erro: ${e is HttpFailure ? e.message : e}',
          isError: true);
    }
  }

  static String _contextSummary(String extra) {
    final parts = <String>[];
    if (extra.contains('memória de conversas')) parts.add(tr('memória'));
    final files = RegExp(r'^\[([^\]]+)\]', multiLine: true)
        .allMatches(extra)
        .map((m) => m[1]!)
        .toSet();
    if (files.isNotEmpty) parts.add(tr('documentos: {0}', [files.join(', ')]));
    return parts.isEmpty ? tr('{0} caracteres', [extra.length]) : parts.join(' · ');
  }

  /// Frase curta mostrada enquanto uma ferramenta roda.
  static String toolActivity(String tool) => switch (tool) {
        'ler_computador' => tr('Lendo os sensores do computador…'),
        'ler_servidores' || 'ler_servidor' => tr('Consultando o servidor…'),
        'executar_no_servidor' => tr('Executando no servidor…'),
        'listar_tarefas' ||
        'adicionar_tarefa' ||
        'concluir_tarefa' =>
          'Mexendo nas tarefas…',
        'ler_agenda' => tr('Abrindo a agenda…'),
        'buscar_documentos' => tr('Procurando nos documentos…'),
        'ver_tela' => tr('Olhando a tela…'),
        'ver_sites' => tr('Verificando os sites…'),
        'ler_emails' || 'ler_email' => tr('Lendo os e-mails…'),
        'criar_rascunho' => tr('Escrevendo o rascunho…'),
        'criar_compromisso' || 'apagar_compromisso' => tr('Mexendo na agenda…'),
        'lembrar' || 'esquecer' || 'listar_memorias' => tr('Consultando a memória…'),
        'resumo_do_dia' => tr('Montando o resumo do dia…'),
        'listar_arquivos_projeto' || 'ler_arquivo_projeto' => tr('Abrindo os arquivos do projeto…'),
        'salvar_arquivo_projeto' => tr('Salvando o arquivo…'),
        'delegar_ao_projeto' => tr('Os projetos estão trabalhando…'),
        'listar_projetos' => tr('Vendo os projetos…'),
        _ => tr('Trabalhando…'),
      };

  /// A última pergunta e o que veio depois dela (a resposta, se já chegou).
  /// É o que aparece por cima da rede; o resto fica só no histórico.
  List<ChatMessage> get currentExchange {
    // Um aviso da própria assistente (ex.: resumo do dia) aparece sozinho.
    if (messages.isNotEmpty && messages.last.model == kNoteModel) {
      return [messages.last];
    }
    final i = messages.lastIndexWhere((m) => m.fromUser);
    return i < 0 ? const [] : messages.sublist(i);
  }

  /// Modelos de raciocínio (ex.: DeepSeek-R1) mandam o pensamento entre
  /// `<think>…</think>`; só a resposta final aparece.
  static String cleanReply(String text) => text
      .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
      .trim();

  /// Igual a [cleanReply], mas também esconde um `<think>` ainda aberto.
  static String liveText(String text) {
    final cleaned = text.replaceAll(
        RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '');
    final open = cleaned.toLowerCase().lastIndexOf('<think>');
    return (open >= 0 ? cleaned.substring(0, open) : cleaned).trimLeft();
  }

  /// Tira marcações de Markdown antes de falar.
  static String speakable(String text) => text
      .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
      .replaceAll(RegExp(r'[*_#`>|]'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  @override
  void dispose() {
    working.dispose();
    thinking.dispose();
    streaming.dispose();
    activity.dispose();
    speaking.dispose();
    voiceError.dispose();
    super.dispose();
  }
}

class _Reply {
  const _Reply(this.text, this.model, this.tools);

  final String text;
  final String? model;
  final List<String> tools;
}

/// Marca das mensagens que a assistente escreve sem o modelo (resumo do dia).
const kNoteModel = 'resumo do dia';

/// Resposta de uma ordem resolvida direto no software (sem modelo de IA).
const kDirectModel = '⚡';

/// Fala a resposta frase a frase, na ordem, enquanto ela ainda está chegando.
class _SpeechQueue {
  _SpeechQueue(this.voice, this.speaking, this.error);

  final VoiceConfig voice;
  final ValueNotifier<bool> speaking;
  final ValueNotifier<String?> error;
  final _buffer = StringBuffer();
  final _queue = <String>[];
  bool _inThink = false;
  Future<void>? _worker;
  bool _failed = false;
  bool _stopped = false;

  /// Dentro de um bloco de código ou gráfico.
  bool _inFence = false;

  /// Para de falar e descarta o resto da resposta.
  void stop() {
    _stopped = true;
    _queue.clear();
  }

  void add(String delta, {bool flush = false}) {
    if (_failed || _stopped) return;
    _buffer.write(delta);
    var text = _buffer.toString();
    // Não fala o raciocínio interno.
    text = text.replaceAll(
        RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '');
    final open = text.toLowerCase().indexOf('<think>');
    _inThink = open >= 0;
    if (_inThink) text = text.substring(0, open);
    final sentences = <String>[];
    var start = 0;
    for (final m in RegExp(r'[.!?…](\s+|$)|\n+').allMatches(text)) {
      if (m.end == text.length && !flush && !text.endsWith('\n')) break;
      final s = text.substring(start, m.end);
      if (s.trim().length > 1) sentences.add(s);
      start = m.end;
    }
    var rest = text.substring(start);
    if (flush && rest.trim().isNotEmpty && !_inThink) {
      sentences.add(rest);
      rest = '';
    }
    _buffer
      ..clear()
      ..write(rest);
    for (final s in sentences) {
      // Código, gráficos e tabelas aparecem na tela, mas não são falados.
      if (s.trimLeft().startsWith('```')) {
        _inFence = !_inFence;
        continue;
      }
      if (_inFence || s.trimLeft().startsWith('|')) continue;
      final clean = ChatSession.speakable(s);
      if (clean.isNotEmpty) _queue.add(clean);
    }
    // Só começa a falar quando há frase pronta (senão o trabalho terminaria
    // antes de ser registrado e done() esperaria para sempre).
    if (_queue.isNotEmpty && _worker == null) _worker = _run();
  }

  void _fail(Object e) {
    _failed = true;
    _queue.clear();
    error.value =
        'Não consegui falar a resposta: ${e is HttpFailure ? e.message : e}';
  }

  Future<void> _run() async {
    speaking.value = true;
    VoiceEngine.resetStop();
    final engine = VoiceEngine(voice);
    try {
      if (voice.provider == VoiceProvider.system) {
        // A voz do Windows fala direto, frase a frase.
        while (_queue.isNotEmpty && !_stopped) {
          try {
            await engine.speak(_queue.removeAt(0));
          } catch (e) {
            _fail(e);
          }
        }
      } else {
        // Vozes que geram arquivo: a próxima frase é gerada enquanto a
        // atual toca, para não ficar silêncio entre as frases.
        Future<File>? pending;
        while (!_stopped && (pending != null || _queue.isNotEmpty)) {
          final current = pending ?? engine.synthesizeToTemp(_queue.removeAt(0));
          pending = null;
          try {
            final file = await current;
            if (_queue.isNotEmpty && !_stopped) {
              pending = engine.synthesizeToTemp(_queue.removeAt(0));
            }
            if (_stopped) {
              VoiceEngine.discard(file);
            } else {
              await VoiceEngine.playFile(file);
            }
          } catch (e) {
            pending?.ignore();
            pending = null;
            _fail(e);
          }
        }
        pending?.then(VoiceEngine.discard).ignore();
      }
    } finally {
      speaking.value = false;
      _worker = null;
    }
  }

  Future<void> done() async {
    while (_worker != null) {
      await _worker;
    }
  }
}
