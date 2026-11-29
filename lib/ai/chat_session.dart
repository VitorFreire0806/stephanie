import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../voice/voices.dart';
import 'agent.dart';
import 'ai_models.dart';
import 'http_json.dart';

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

/// Uma conversa salva.
class Conversation {
  Conversation(
      {required this.id, required this.created, List<ChatMessage>? messages})
      : messages = messages ?? [];

  final String id;
  final DateTime created;
  DateTime updated = DateTime.now();
  final List<ChatMessage> messages;

  String get title {
    final first =
        messages.where((m) => m.fromUser).firstOrNull?.text ?? 'Nova conversa';
    return first.length > 48 ? '${first.substring(0, 48)}…' : first;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'created': created.toIso8601String(),
        'updated': updated.toIso8601String(),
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
      )..updated =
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
      'Você é $name, a assistente de inteligência artificial da Tech Lab Development. '
      'Responda em português do Brasil, de forma clara, simpática e direta. '
      'Prefira respostas curtas, a não ser que peçam detalhes. '
      'Quando a pergunta for sobre o computador, os servidores, a agenda, as tarefas ou os '
      'documentos da Tech Lab, use as ferramentas disponíveis em vez de adivinhar. '
      'Antes de uma ação que muda algo (por exemplo, um comando no servidor), explique em uma '
      'frase o que vai fazer; a pessoa ainda vai aprovar.';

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
        'conversations': [for (final c in saved.take(200)) c.toJson()],
      }));
    } catch (e) {
      debugPrint('Stephanie: não foi possível salvar as conversas: $e');
    }
  }

  void newConversation() {
    if (thinking.value) return;
    current = Conversation(id: _newId(), created: DateTime.now());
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
      current = Conversation(id: _newId(), created: DateTime.now());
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
    conv.messages.add(ChatMessage('user', t));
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
    final speech =
        voice == null ? null : _SpeechQueue(voice, speaking, voiceError);
    _activeSpeech = speech;
    _pendingImages.clear();
    try {
      final reply = _sender != null
          ? await _simple(model, assistantName, conv)
          : await _agent(model, assistantName, conv, t, speech);
      final answer = cleanReply(reply.text);
      conv.messages.add(ChatMessage(
          'assistant', answer.isEmpty ? '(resposta vazia)' : answer,
          model: reply.model ?? model.model, tools: reply.tools));
      if (speech != null && _sender != null) speech.add(answer, flush: true);
    } catch (e) {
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
    var system = systemPrompt(name);
    final extra = await extraContext?.call(question);
    if (extra != null && extra.trim().isNotEmpty) system = '$system\n\n$extra';
    final used = <String>[];
    String? servedBy;
    final shown = StringBuffer();

    for (var step = 0; step < 8; step++) {
      final result = await client.turn(
        msgs,
        system: system,
        tools: specs,
        onText: (d) {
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
      if (result.calls.isEmpty) {
        speech?.add('', flush: true);
        return _Reply(shown.toString(), servedBy, used);
      }
      msgs.add(AgentMsg.assistant(result.text,
          calls: result.calls, raw: result.raw));
      for (final call in result.calls) {
        final spec = specs.where((s) => s.name == call.name).firstOrNull;
        used.add(call.name);
        if (spec == null) {
          msgs.add(AgentMsg.tool(call.id, call.name, 'Ferramenta desconhecida.',
              isError: true));
          continue;
        }
        activity.value = toolActivity(call.name);
        if (spec.confirm != null) {
          final ok = await (confirm?.call(
                  'Permitir esta ação?', spec.confirm!(call.args)) ??
              Future.value(false));
          if (!ok) {
            msgs.add(AgentMsg.tool(
                call.id, call.name, 'A pessoa não autorizou esta ação.',
                isError: true));
            continue;
          }
        }
        try {
          final out =
              await spec.run(call.args).timeout(const Duration(minutes: 2));
          msgs.add(AgentMsg.tool(call.id, call.name,
              out.length > 12000 ? '${out.substring(0, 12000)}…' : out));
        } catch (e) {
          msgs.add(AgentMsg.tool(
              call.id, call.name, 'Erro: ${e is HttpFailure ? e.message : e}',
              isError: true));
        }
      }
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

  /// Frase curta mostrada enquanto uma ferramenta roda.
  static String toolActivity(String tool) => switch (tool) {
        'ler_computador' => 'Lendo os sensores do computador…',
        'ler_servidores' || 'ler_servidor' => 'Consultando o servidor…',
        'executar_no_servidor' => 'Executando no servidor…',
        'listar_tarefas' ||
        'adicionar_tarefa' ||
        'concluir_tarefa' =>
          'Mexendo nas tarefas…',
        'ler_agenda' => 'Abrindo a agenda…',
        'buscar_documentos' => 'Procurando nos documentos da Tech Lab…',
        'ver_tela' => 'Olhando a tela…',
        'ver_sites' => 'Verificando os sites…',
        'ler_emails' || 'ler_email' => 'Lendo os e-mails…',
        'criar_rascunho' => 'Escrevendo o rascunho…',
        'criar_compromisso' || 'apagar_compromisso' => 'Mexendo na agenda…',
        'lembrar' || 'esquecer' || 'listar_memorias' => 'Consultando a memória…',
        'resumo_do_dia' => 'Montando o resumo do dia…',
        'emitir_recibo' || 'criar_orcamento' => 'Gerando o PDF…',
        _ => 'Trabalhando…',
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
