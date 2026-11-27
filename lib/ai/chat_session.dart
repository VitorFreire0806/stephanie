import 'package:material_ui/material_ui.dart';

import '../voice/voices.dart';
import 'ai_models.dart';
import 'http_json.dart';

/// Uma mensagem da conversa.
class ChatMessage {
  const ChatMessage(this.role, this.text, {this.error = false, this.model});

  /// 'user' ou 'assistant'.
  final String role;
  final String text;
  final bool error;

  /// Modelo que respondeu (só nas respostas).
  final String? model;

  bool get fromUser => role == 'user';
}

typedef ChatSender = Future<AiReply> Function(
    AiModelConfig model, List<ChatTurn> turns, String system);

/// Conversa em andamento com o modelo ativo. Fica só na memória.
class ChatSession extends ChangeNotifier {
  ChatSession({ChatSender? sender}) : _sender = sender ?? _defaultSender;

  final ChatSender _sender;
  final List<ChatMessage> messages = [];

  /// true enquanto espera a resposta. A rede de partículas acelera nesse tempo.
  final thinking = ValueNotifier<bool>(false);

  /// true enquanto a resposta está sendo falada.
  final speaking = ValueNotifier<bool>(false);

  /// Erro da última tentativa de falar (a tela mostra um aviso).
  final voiceError = ValueNotifier<String?>(null);

  static Future<AiReply> _defaultSender(
          AiModelConfig m, List<ChatTurn> turns, String system) =>
      AiClient(m).chat(turns, system: system);

  static String systemPrompt(String name) =>
      'Você é $name, a assistente de inteligência artificial da Tech Lab Development. '
      'Responda em português do Brasil, de forma clara, simpática e direta. '
      'Prefira respostas curtas, a não ser que peçam detalhes.';

  /// Envia [text] para [model] e acrescenta a resposta à conversa.
  /// Se houver [voice], a resposta também é falada.
  Future<void> send(
    String text, {
    required AiModelConfig? model,
    required String assistantName,
    VoiceConfig? voice,
  }) async {
    final t = text.trim();
    if (t.isEmpty || thinking.value) return;
    messages.add(ChatMessage('user', t));
    if (model == null) {
      messages.add(const ChatMessage('assistant',
          'Ainda não há um modelo de IA conectado. Abra Configurações > Modelos de IA.',
          error: true));
      notifyListeners();
      return;
    }
    thinking.value = true;
    notifyListeners();
    try {
      // Só a conversa válida vai para o modelo (mensagens de erro ficam de fora).
      final turns = [
        for (final m in messages)
          if (!m.error) ChatTurn(m.role, m.text),
      ];
      final reply = await _sender(model, turns, systemPrompt(assistantName));
      final answer = cleanReply(reply.text);
      messages.add(ChatMessage(
          'assistant', answer.isEmpty ? '(resposta vazia)' : answer,
          model: reply.servedBy ?? model.model));
      if (voice != null && answer.isNotEmpty) {
        thinking.value = false;
        notifyListeners();
        speaking.value = true;
        try {
          await VoiceEngine(voice).speak(speakable(answer));
        } catch (e) {
          // Sem voz não impede a conversa: a resposta já está na tela.
          voiceError.value =
              'Não consegui falar a resposta: ${e is HttpFailure ? e.message : e}';
        } finally {
          speaking.value = false;
        }
      }
    } catch (e) {
      messages.add(ChatMessage('assistant',
          'Não consegui responder: ${e is HttpFailure ? e.message : e}',
          error: true));
    } finally {
      thinking.value = false;
      notifyListeners();
    }
  }

  /// A última pergunta e o que veio depois dela (a resposta, se já chegou).
  /// É o que aparece por cima da rede; o resto fica só no histórico.
  List<ChatMessage> get currentExchange {
    final i = messages.lastIndexWhere((m) => m.fromUser);
    return i < 0 ? const [] : messages.sublist(i);
  }

  void clear() {
    messages.clear();
    notifyListeners();
  }

  /// Modelos de raciocínio (ex.: DeepSeek-R1) mandam o pensamento entre
  /// `<think>…</think>`; só a resposta final aparece.
  static String cleanReply(String text) => text
      .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
      .trim();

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
    speaking.dispose();
    voiceError.dispose();
    super.dispose();
  }
}
