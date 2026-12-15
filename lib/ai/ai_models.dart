import 'dart:io';

import '../app_state.dart';
import 'http_json.dart';
import 'subscriptions.dart';

/// De onde vem a inteligência da Stephanie.
enum AiProvider { anthropic, openai, gemini, xai, ollama, openaiCompatible, subscription }

extension AiProviderInfo on AiProvider {
  String get label => switch (this) {
        AiProvider.anthropic => 'Claude (Anthropic)',
        AiProvider.openai => 'GPT (OpenAI)',
        AiProvider.gemini => 'Gemini (Google)',
        AiProvider.xai => 'Grok (xAI)',
        AiProvider.ollama => 'Ollama (local)',
        AiProvider.openaiCompatible => 'Local / compatível OpenAI',
        AiProvider.subscription => 'Assinatura (programa oficial)',
      };

  bool get isLocal =>
      this == AiProvider.ollama || this == AiProvider.openaiCompatible;
  bool get needsKey => !isLocal && this != AiProvider.subscription;

  String get defaultBaseUrl => switch (this) {
        AiProvider.anthropic => 'https://api.anthropic.com',
        AiProvider.openai => 'https://api.openai.com/v1',
        AiProvider.gemini => 'https://generativelanguage.googleapis.com/v1beta',
        AiProvider.xai => 'https://api.x.ai/v1',
        AiProvider.ollama => 'http://localhost:11434',
        AiProvider.openaiCompatible => 'http://localhost:1234/v1',
        AiProvider.subscription => '',
      };

  /// Modelo sugerido. Nos outros provedores o usuário escolhe na lista.
  String get suggestedModel => switch (this) {
        AiProvider.anthropic => 'claude-opus-5-5',
        _ => '',
      };

  String get help => switch (this) {
        AiProvider.anthropic =>
          'Crie uma chave em console.anthropic.com > API Keys. O modelo padrão é o '
              'Claude Opus 5.5 (claude-opus-5-5); use "Buscar modelos" para ver os outros.',
        AiProvider.openai =>
          'Crie uma chave em platform.openai.com > API keys. Depois clique em '
              '"Buscar modelos" e escolha o GPT que quiser usar.',
        AiProvider.gemini =>
          'Crie uma chave no Google AI Studio (aistudio.google.com > Get API key) e '
              'busque os modelos Gemini disponíveis para ela.',
        AiProvider.xai =>
          'Crie uma chave em console.x.ai > API Keys e busque os modelos Grok disponíveis.',
        AiProvider.ollama =>
          'IA rodando no próprio computador, sem internet. Instale o Ollama (ollama.com), '
              'baixe um modelo (ex.: "ollama pull llama3.2") e busque os modelos aqui.',
        AiProvider.openaiCompatible =>
          'Qualquer servidor com a API da OpenAI: LM Studio (http://localhost:1234/v1), '
              'llama.cpp, vLLM, Jan, ou serviços como Groq, Mistral e OpenRouter. '
              'Chave só se o serviço pedir.',
        AiProvider.subscription =>
          'Usa a sua assinatura pelo programa oficial da empresa (Claude Code, Codex, Gemini CLI '
              'ou Copilot CLI), sem chave de API. Ligue em "Suas assinaturas".',
      };
}

class AiModelConfig {
  AiModelConfig({
    required this.id,
    required this.name,
    required this.provider,
    required this.baseUrl,
    required this.model,
    this.apiKey = '',
    this.keyEnv = '',
    this.sourceId,
    this.lastOk,
  });

  final String id;
  final String name;
  final AiProvider provider;
  final String baseUrl;
  final String model;

  /// Em memória fica em texto; no disco vai protegido (SecretStore).
  final String apiKey;

  /// Variável de ambiente de onde a chave é lida (ex.: OPENAI_API_KEY).
  /// Assim a chave não é copiada para o arquivo de configurações.
  final String keyEnv;

  /// De onde a busca automática encontrou esta conexão (ex.: env:OPENAI_API_KEY,
  /// local:11434). Vazio quando foi adicionada à mão.
  final String? sourceId;

  /// Chave em uso: a digitada ou a da variável de ambiente.
  String get effectiveKey => apiKey.isNotEmpty
      ? apiKey
      : (keyEnv.isEmpty ? '' : (Platform.environment[keyEnv] ?? ''));

  /// Resultado do último teste: true, false ou null (não testado).
  bool? lastOk;

  String get url => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  AiModelConfig copyWith({String? name}) => AiModelConfig(
        id: id,
        name: name ?? this.name,
        provider: provider,
        baseUrl: baseUrl,
        model: model,
        apiKey: apiKey,
        keyEnv: keyEnv,
        sourceId: sourceId,
        lastOk: lastOk,
      );

  Map<String, dynamic> toJson(String Function(String) protect) => {
        'id': id,
        'name': name,
        'provider': provider.name,
        'baseUrl': baseUrl,
        'model': model,
        'apiKey': protect(apiKey),
        'keyEnv': keyEnv,
        'sourceId': sourceId,
        'lastOk': lastOk,
      };

  factory AiModelConfig.fromJson(
      Map<String, dynamic> j, String Function(String) reveal) {
    final provider = AiProvider.values.firstWhere(
        (p) => p.name == j['provider'],
        orElse: () => AiProvider.openaiCompatible);
    return AiModelConfig(
      id: j['id'] as String? ?? newId(),
      name: j['name'] as String? ?? provider.label,
      provider: provider,
      baseUrl: j['baseUrl'] as String? ?? provider.defaultBaseUrl,
      model: j['model'] as String? ?? '',
      apiKey: reveal(j['apiKey'] as String? ?? ''),
      keyEnv: j['keyEnv'] as String? ?? '',
      sourceId: j['sourceId'] as String?,
      lastOk: j['lastOk'] as bool?,
    );
  }
}

class ChatTurn {
  const ChatTurn(this.role, this.text);

  /// 'user' ou 'assistant'.
  final String role;
  final String text;
}

class AiReply {
  const AiReply(this.text, {this.servedBy});

  final String text;
  final String? servedBy;
}

/// Fala com qualquer provedor configurado.
class AiClient {
  const AiClient(this.config);

  final AiModelConfig config;

  static const _anthropicVersion = '2026-10-21';

  static final _effortModels = RegExp(
      r'^claude-(fable|mythos|opus-5|sonnet-5|haiku-5|opus-4-[678]|sonnet-4-6)');

  static const _fallbackModels = {
    'claude-fable-5-2',
    'claude-fable-5-1',
    'claude-opus-5-5',
    'claude-opus-5',
    'claude-sonnet-5-5',
  };

  Map<String, String> get _anthropicHeaders => {
        'x-api-key': config.effectiveKey,
        'anthropic-version': _anthropicVersion,
      };

  Map<String, String> get _bearer => config.effectiveKey.isEmpty
      ? {}
      : {'Authorization': 'Bearer ${config.effectiveKey}'};

  /// Lista os modelos que a chave (ou o servidor local) tem disponíveis.
  Future<List<String>> listModels() async {
    final u = config.url;
    final HttpResult r;
    switch (config.provider) {
      case AiProvider.anthropic:
        r = await httpRequest('GET', '$u/v1/models?limit=100',
            headers: _anthropicHeaders);
        _check(r);
        return [for (final m in (r.json['data'] as List)) m['id'] as String];
      case AiProvider.openai:
      case AiProvider.xai:
      case AiProvider.openaiCompatible:
        r = await httpRequest('GET', '$u/models', headers: _bearer);
        _check(r);
        final ids = [
          for (final m in (r.json['data'] as List)) m['id'] as String
        ]..sort();
        return ids;
      case AiProvider.gemini:
        r = await httpRequest('GET', '$u/models?pageSize=200',
            headers: {'x-goog-api-key': config.effectiveKey});
        _check(r);
        return [
          for (final m in (r.json['models'] as List))
            if ((m['supportedGenerationMethods'] as List? ?? const [])
                .contains('generateContent'))
              (m['name'] as String).replaceFirst('models/', ''),
        ];
      case AiProvider.subscription:
        return const [];
      case AiProvider.ollama:
        r = await httpRequest('GET', '$u/api/tags');
        _check(r);
        return [
          for (final m in (r.json['models'] as List)) m['name'] as String
        ];
    }
  }

  /// Envia a conversa e devolve a resposta em texto.
  Future<AiReply> chat(List<ChatTurn> turns,
      {String? system, int maxTokens = 16000}) async {
    final u = config.url;
    switch (config.provider) {
      case AiProvider.subscription:
        final tool = subToolByName(config.model);
        if (tool == null) throw const HttpFailure('Assinatura desconhecida.');
        try {
          final text = await askSubscription(
              tool, subscriptionPrompt(system, [for (final t in turns) (t.role, t.text)]));
          return AiReply(text, servedBy: tool.tool);
        } on SubscriptionFailure catch (e) {
          throw HttpFailure(e.message);
        }

      case AiProvider.anthropic:
        // Nos modelos que aceitam, se o modelo recusar por política a própria
        // API tenta outro modelo na mesma chamada.
        final fallback = _fallbackModels.contains(config.model);
        final r = await httpRequest('POST', '$u/v1/messages',
            headers: {
              ..._anthropicHeaders,
              if (fallback) 'anthropic-beta': 'server-side-fallback-2026-07-01',
            },
            jsonBody: {
              'model': config.model,
              'max_tokens': maxTokens,
              // Conversa: esforço baixo responde mais rápido. Modelos antigos não aceitam o campo.
              if (_effortModels.hasMatch(config.model))
                'output_config': {'effort': 'low'},
              if (fallback) 'fallbacks': 'default',
              if (system != null) 'system': system,
              'messages': [
                for (final t in turns) {'role': t.role, 'content': t.text},
              ],
            },
            timeout: const Duration(minutes: 5));
        _check(r);
        final j = r.json as Map<String, dynamic>;
        if (j['stop_reason'] == 'refusal') {
          throw const HttpFailure('O modelo recusou responder a esse pedido.');
        }
        final text = [
          for (final b in (j['content'] as List))
            if (b['type'] == 'text') b['text'] as String,
        ].join();
        return AiReply(text, servedBy: j['model'] as String?);

      case AiProvider.openai:
      case AiProvider.xai:
      case AiProvider.openaiCompatible:
        final r = await httpRequest('POST', '$u/chat/completions',
            headers: _bearer,
            jsonBody: {
              'model': config.model,
              'messages': [
                if (system != null) {'role': 'system', 'content': system},
                for (final t in turns) {'role': t.role, 'content': t.text},
              ],
            },
            timeout: const Duration(minutes: 5));
        _check(r);
        final msg = (r.json['choices'] as List).first['message'];
        return AiReply(msg['content'] as String? ?? '',
            servedBy: r.json['model'] as String?);

      case AiProvider.gemini:
        final r = await httpRequest(
            'POST', '$u/models/${config.model}:generateContent',
            headers: {'x-goog-api-key': config.effectiveKey},
            jsonBody: {
              if (system != null)
                'systemInstruction': {
                  'parts': [
                    {'text': system}
                  ]
                },
              'contents': [
                for (final t in turns)
                  {
                    'role': t.role == 'assistant' ? 'model' : 'user',
                    'parts': [
                      {'text': t.text}
                    ],
                  },
              ],
            },
            timeout: const Duration(minutes: 5));
        _check(r);
        final parts = (r.json['candidates'] as List?)?.first['content']
                ?['parts'] as List? ??
            const [];
        return AiReply(
            [for (final p in parts) p['text'] as String? ?? ''].join());

      case AiProvider.ollama:
        final r = await httpRequest('POST', '$u/api/chat',
            jsonBody: {
              'model': config.model,
              'stream': false,
              'messages': [
                if (system != null) {'role': 'system', 'content': system},
                for (final t in turns) {'role': t.role, 'content': t.text},
              ],
            },
            timeout: const Duration(minutes: 10));
        _check(r);
        return AiReply(r.json['message']?['content'] as String? ?? '');
    }
  }

  /// Teste curto para saber se a conexão está funcionando.
  Future<AiReply> test(String assistantName) => chat(
        [
          const ChatTurn(
              'user', 'Diga apenas "olá" e o seu nome, em uma frase curta.')
        ],
        system:
            'Você é $assistantName, uma assistente de inteligência artificial. Responda em português.',
        maxTokens: 2000,
      );

  void _check(HttpResult r) {
    if (r.ok) return;
    if (r.status == 401 || r.status == 403) {
      throw HttpFailure('Chave inválida ou sem permissão (${r.status}).');
    }
    if (r.status == 404) {
      throw HttpFailure('Não encontrado (404): confira o endereço e o modelo.');
    }
    if (r.status == 429) {
      throw const HttpFailure(
          'Limite de uso atingido (429). Tente de novo em instantes.');
    }
    throw HttpFailure(r.errorMessage);
  }
}
