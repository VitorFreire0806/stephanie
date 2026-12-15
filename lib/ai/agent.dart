import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../app_state.dart';
import 'ai_models.dart';
import 'http_json.dart';
import 'subscriptions.dart';

/// Uma ferramenta que o modelo pode chamar.
class ToolSpec {
  const ToolSpec({
    required this.name,
    required this.description,
    required this.parameters,
    required this.run,
    this.confirm,
    this.timeout = const Duration(minutes: 2),
  });

  /// Quanto tempo a ferramenta pode levar (delegar a um projeto leva mais).
  final Duration timeout;

  final String name;
  final String description;

  /// JSON Schema dos argumentos ({type: object, properties, required}).
  final Map<String, dynamic> parameters;
  final Future<String> Function(Map<String, dynamic> args) run;

  /// Se definido, a ação muda algo no mundo: a pessoa precisa aprovar antes.
  /// Devolve o texto mostrado no pedido de confirmação.
  final String Function(Map<String, dynamic> args)? confirm;
}

class ToolCall {
  ToolCall(this.id, this.name, this.args);

  final String id;
  final String name;
  final Map<String, dynamic> args;
}

/// Imagem anexada a uma mensagem (ex.: print da tela), em base64.
class AgentImage {
  const AgentImage(this.mime, this.base64);

  final String mime;
  final String base64;

  /// Detecta PNG ou JPEG pelos primeiros bytes.
  factory AgentImage.fromBytes(List<int> bytes) {
    final png = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
    return AgentImage(png ? 'image/png' : 'image/jpeg', base64Encode(bytes));
  }
}

/// Mensagem do ciclo do agente, independente do provedor.
class AgentMsg {
  AgentMsg.user(this.text, {this.images = const []})
      : role = 'user',
        calls = const [],
        raw = null,
        callId = null,
        toolName = null,
        isError = false;

  AgentMsg.assistant(this.text, {this.calls = const [], this.raw})
      : role = 'assistant',
        images = const [],
        callId = null,
        toolName = null,
        isError = false;

  AgentMsg.tool(this.callId, this.toolName, this.text, {this.isError = false})
      : role = 'tool',
        calls = const [],
        images = const [],
        raw = null;

  final String role;
  final String text;
  final List<ToolCall> calls;
  final List<AgentImage> images;

  /// Resposta original do provedor, repetida como veio (o Claude exige os
  /// blocos de raciocínio intactos; o Gemini, as assinaturas).
  final Object? raw;
  final String? callId;
  final String? toolName;
  final bool isError;
}

/// Resultado de uma volta do modelo.
class TurnResult {
  TurnResult(
      {required this.text,
      required this.calls,
      this.raw,
      this.servedBy,
      this.inputTokens = 0,
      this.outputTokens = 0});

  /// Tokens gastos nesta volta (0 quando o provedor não informa).
  final int inputTokens;
  final int outputTokens;
  final String text;
  final List<ToolCall> calls;
  final Object? raw;
  final String? servedBy;
}

/// Uma volta com streaming: o texto chega por [onText] enquanto é escrito.
class AgentClient {
  AgentClient(this.config);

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

  /// Modelos do Ollama que recusaram ferramentas (não tenta de novo nesta sessão).
  static final noToolModels = <String>{};

  Future<TurnResult> turn(
    List<AgentMsg> msgs, {
    required String system,
    List<ToolSpec> tools = const [],
    required void Function(String delta) onText,
    void Function(String delta)? onThinking,
  }) {
    _onThinking = onThinking ?? (_) {};
    switch (config.provider) {
      case AiProvider.anthropic:
        return _anthropic(msgs, system, tools, onText);
      case AiProvider.openai:
      case AiProvider.xai:
      case AiProvider.openaiCompatible:
        return _openai(msgs, system, tools, onText);
      case AiProvider.gemini:
        return _gemini(msgs, system, tools, onText);
      case AiProvider.ollama:
        return _ollama(msgs, system, tools, onText);
      case AiProvider.subscription:
        return _subscription(msgs, system, onText);
    }
  }

  /// Pela assinatura: o programa oficial responde em texto, sem as
  /// ferramentas da Stephanie (ele roda em modo de só responder).
  Future<TurnResult> _subscription(
      List<AgentMsg> msgs, String system, void Function(String) onText) async {
    final tool = subToolByName(config.model);
    if (tool == null) throw const HttpFailure('Assinatura desconhecida.');
    final turns = <(String, String)>[
      for (final m in msgs)
        if (m.role == 'user' || m.role == 'assistant')
          if (m.text.trim().isNotEmpty) (m.role, m.text),
    ];
    try {
      final text = await askSubscription(tool, subscriptionPrompt(system, turns));
      onText(text);
      return TurnResult(text: text, calls: const [], servedBy: tool.tool);
    } on SubscriptionFailure catch (e) {
      throw HttpFailure(e.message);
    }
  }

  /// Raciocínio do modelo, quando ele mostra (vai para os Bastidores).
  void Function(String delta) _onThinking = (_) {};

  // -------------------------------------------------------------------------
  // HTTP com streaming

  Future<HttpClientResponse> _post(String url, Map<String, String> headers,
      Object body, HttpClient client) async {
    client.userAgent = 'Stephanie/$kAppVersion';
    try {
      final req = await client.postUrl(Uri.parse(url));
      headers.forEach(req.headers.set);
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
      final resp = await req.close().timeout(const Duration(seconds: 60));
      if (resp.statusCode >= 400) {
        final text = await resp.transform(utf8.decoder).join();
        final r = HttpResult(resp.statusCode, utf8.encode(text), '');
        if (resp.statusCode == 401 || resp.statusCode == 403) {
          throw HttpFailure(
              'Chave inválida ou sem permissão (${resp.statusCode}).');
        }
        if (resp.statusCode == 429) {
          throw const HttpFailure(
              'Limite de uso atingido (429). Tente de novo em instantes.');
        }
        throw HttpFailure(r.errorMessage);
      }
      return resp;
    } on SocketException {
      throw const HttpFailure(
          'Não foi possível conectar. Confira o endereço e a internet.');
    } on TimeoutException {
      throw const HttpFailure('O serviço demorou demais para responder.');
    }
  }

  /// Linhas "data: …" de um fluxo SSE.
  static Stream<Map<String, dynamic>> sseData(Stream<List<int>> body) async* {
    await for (final line in body
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty || data == '[DONE]') continue;
      try {
        yield jsonDecode(data) as Map<String, dynamic>;
      } catch (_) {}
    }
  }

  static Map<String, dynamic> _parseArgs(String json) {
    if (json.trim().isEmpty) return {};
    try {
      final v = jsonDecode(json);
      return v is Map<String, dynamic> ? v : {};
    } catch (_) {
      return {};
    }
  }

  // -------------------------------------------------------------------------
  // Claude (Anthropic Messages API, streaming)

  Future<TurnResult> _anthropic(List<AgentMsg> msgs, String system,
      List<ToolSpec> tools, void Function(String) onText) async {
    final messages = <Map<String, dynamic>>[];
    for (final m in msgs) {
      if (m.role == 'user') {
        messages.add({
          'role': 'user',
          'content': m.images.isEmpty
              ? m.text
              : [
                  for (final i in m.images)
                    {
                      'type': 'image',
                      'source': {
                        'type': 'base64',
                        'media_type': i.mime,
                        'data': i.base64
                      }
                    },
                  {'type': 'text', 'text': m.text},
                ],
        });
      } else if (m.role == 'assistant') {
        messages.add({
          'role': 'assistant',
          'content': m.raw ??
              [
                {'type': 'text', 'text': m.text}
              ],
        });
      } else {
        final block = {
          'type': 'tool_result',
          'tool_use_id': m.callId,
          'content': m.text,
          if (m.isError) 'is_error': true,
        };
        // Resultados seguidos vão juntos numa mensagem só.
        final last = messages.isEmpty ? null : messages.last;
        if (last != null && last['role'] == 'user' && last['content'] is List) {
          (last['content'] as List).add(block);
        } else {
          messages.add({
            'role': 'user',
            'content': [block]
          });
        }
      }
    }
    final fallback = _fallbackModels.contains(config.model);
    final client = HttpClient();
    try {
      final resp = await _post(
        '${config.url}/v1/messages',
        {
          'x-api-key': config.effectiveKey,
          'anthropic-version': _anthropicVersion,
          if (fallback) 'anthropic-beta': 'server-side-fallback-2026-07-01',
        },
        {
          'model': config.model,
          'max_tokens': 32000,
          'stream': true,
          'system': system,
          'messages': messages,
          if (tools.isNotEmpty)
            'tools': [
              for (final t in tools)
                {
                  'name': t.name,
                  'description': t.description,
                  'input_schema': t.parameters
                },
            ],
          if (_effortModels.hasMatch(config.model))
            'output_config': {'effort': 'low'},
          if (fallback) 'fallbacks': 'default',
        },
        client,
      );
      final blocks = <int, Map<String, dynamic>>{};
      final partialJson = <int, StringBuffer>{};
      final text = StringBuffer();
      String? model, stop;
      var inTok = 0, outTok = 0;
      await for (final e in sseData(resp)) {
        switch (e['type']) {
          case 'message_start':
            model = (e['message'] as Map?)?['model'] as String?;
            final u = (e['message'] as Map?)?['usage'] as Map?;
            inTok = ((u?['input_tokens'] as num?) ?? 0).toInt() +
                ((u?['cache_read_input_tokens'] as num?) ?? 0).toInt() +
                ((u?['cache_creation_input_tokens'] as num?) ?? 0).toInt();
            outTok = ((u?['output_tokens'] as num?) ?? 0).toInt();
          case 'content_block_start':
            final i = e['index'] as int;
            blocks[i] = Map<String, dynamic>.from(e['content_block'] as Map);
          case 'content_block_delta':
            final i = e['index'] as int;
            final d = e['delta'] as Map;
            final b = blocks[i] ??= {'type': 'text', 'text': ''};
            switch (d['type']) {
              case 'text_delta':
                b['text'] = '${b['text'] ?? ''}${d['text']}';
                text.write(d['text']);
                onText(d['text'] as String);
              case 'thinking_delta':
                b['thinking'] = '${b['thinking'] ?? ''}${d['thinking']}';
                _onThinking('${d['thinking']}');
              case 'signature_delta':
                b['signature'] = '${b['signature'] ?? ''}${d['signature']}';
              case 'input_json_delta':
                (partialJson[i] ??= StringBuffer()).write(d['partial_json']);
            }
          case 'content_block_stop':
            final i = e['index'] as int;
            if (partialJson[i] != null) {
              blocks[i]!['input'] = _parseArgs(partialJson[i].toString());
            }
          case 'message_delta':
            stop = (e['delta'] as Map?)?['stop_reason'] as String? ?? stop;
            final ou = (e['usage'] as Map?)?['output_tokens'] as num?;
            if (ou != null) outTok = ou.toInt();
          case 'error':
            throw HttpFailure((e['error'] as Map?)?['message'] as String? ??
                'Erro no streaming.');
        }
      }
      if (stop == 'refusal') {
        throw const HttpFailure('O modelo recusou responder a esse pedido.');
      }
      final ordered = [
        for (final k in blocks.keys.toList()..sort()) blocks[k]!
      ];
      final calls = [
        for (final b in ordered)
          if (b['type'] == 'tool_use')
            ToolCall(b['id'] as String, b['name'] as String,
                Map<String, dynamic>.from(b['input'] as Map? ?? {})),
      ];
      return TurnResult(
          text: text.toString(),
          calls: calls,
          raw: ordered,
          servedBy: model,
          inputTokens: inTok,
          outputTokens: outTok);
    } finally {
      client.close(force: true);
    }
  }

  // -------------------------------------------------------------------------
  // OpenAI, Grok e compatíveis (Chat Completions, streaming)

  Future<TurnResult> _openai(List<AgentMsg> msgs, String system,
      List<ToolSpec> tools, void Function(String) onText) async {
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': system},
      for (final m in msgs)
        if (m.role == 'user')
          {
            'role': 'user',
            'content': m.images.isEmpty
                ? m.text
                : [
                    {'type': 'text', 'text': m.text},
                    for (final i in m.images)
                      {
                        'type': 'image_url',
                        'image_url': {'url': 'data:${i.mime};base64,${i.base64}'}
                      },
                  ],
          }
        else if (m.role == 'assistant')
          (m.raw as Map<String, dynamic>?) ??
              {'role': 'assistant', 'content': m.text}
        else
          {'role': 'tool', 'tool_call_id': m.callId, 'content': m.text},
    ];
    final key = config.effectiveKey;
    final client = HttpClient();
    try {
      final resp = await _post(
        '${config.url}/chat/completions',
        {if (key.isNotEmpty) 'Authorization': 'Bearer $key'},
        {
          'model': config.model,
          'stream': true,
          // A OpenAI só informa o gasto no streaming se pedirmos.
          if (config.url.contains('api.openai.com'))
            'stream_options': {'include_usage': true},
          'messages': messages,
          if (tools.isNotEmpty)
            'tools': [
              for (final t in tools)
                {
                  'type': 'function',
                  'function': {
                    'name': t.name,
                    'description': t.description,
                    'parameters': t.parameters
                  },
                },
            ],
        },
        client,
      );
      final text = StringBuffer();
      final calls = <int, Map<String, dynamic>>{};
      String? model;
      var inTok = 0, outTok = 0;
      await for (final e in sseData(resp)) {
        model ??= e['model'] as String?;
        final u = e['usage'] as Map?;
        if (u != null) {
          inTok = ((u['prompt_tokens'] as num?) ?? inTok).toInt();
          outTok = ((u['completion_tokens'] as num?) ?? outTok).toInt();
        }
        final choices = e['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final d = (choices.first as Map)['delta'] as Map? ?? const {};
        // DeepSeek e outros mandam o raciocínio à parte.
        final r = d['reasoning_content'] ?? d['reasoning'];
        if (r is String && r.isNotEmpty) _onThinking(r);
        final c = d['content'];
        if (c is String && c.isNotEmpty) {
          text.write(c);
          onText(c);
        }
        for (final tc in (d['tool_calls'] as List? ?? const [])) {
          final i = (tc['index'] as num?)?.toInt() ?? 0;
          final acc =
              calls[i] ??= {'id': '', 'name': '', 'args': StringBuffer()};
          if (tc['id'] != null) acc['id'] = tc['id'];
          final f = tc['function'] as Map? ?? const {};
          if (f['name'] != null) acc['name'] = '${acc['name']}${f['name']}';
          if (f['arguments'] != null) {
            (acc['args'] as StringBuffer).write(f['arguments']);
          }
        }
      }
      final list = [
        for (final k in calls.keys.toList()..sort())
          ToolCall(
            (calls[k]!['id'] as String).isEmpty
                ? 'call_$k'
                : calls[k]!['id'] as String,
            calls[k]!['name'] as String,
            _parseArgs(calls[k]!['args'].toString()),
          ),
      ];
      final raw = <String, dynamic>{
        'role': 'assistant',
        'content': text.isEmpty ? null : text.toString(),
        if (list.isNotEmpty)
          'tool_calls': [
            for (final c in list)
              {
                'id': c.id,
                'type': 'function',
                'function': {'name': c.name, 'arguments': jsonEncode(c.args)},
              },
          ],
      };
      return TurnResult(
          text: text.toString(),
          calls: list,
          raw: raw,
          servedBy: model,
          inputTokens: inTok,
          outputTokens: outTok);
    } finally {
      client.close(force: true);
    }
  }

  // -------------------------------------------------------------------------
  // Gemini (streamGenerateContent, SSE)

  Future<TurnResult> _gemini(List<AgentMsg> msgs, String system,
      List<ToolSpec> tools, void Function(String) onText) async {
    final contents = <Map<String, dynamic>>[];
    for (final m in msgs) {
      if (m.role == 'user') {
        contents.add({
          'role': 'user',
          'parts': [
            for (final i in m.images)
              {
                'inline_data': {'mime_type': i.mime, 'data': i.base64}
              },
            {'text': m.text}
          ]
        });
      } else if (m.role == 'assistant') {
        contents.add({
          'role': 'model',
          'parts': m.raw ??
              [
                {'text': m.text}
              ],
        });
      } else {
        final part = {
          'functionResponse': {
            'name': m.toolName,
            'response': {'result': m.text},
          }
        };
        final last = contents.isEmpty ? null : contents.last;
        if (last != null &&
            last['role'] == 'user' &&
            (last['parts'] as List).first is Map &&
            ((last['parts'] as List).first as Map)
                .containsKey('functionResponse')) {
          (last['parts'] as List).add(part);
        } else {
          contents.add({
            'role': 'user',
            'parts': [part]
          });
        }
      }
    }
    final client = HttpClient();
    try {
      final resp = await _post(
        '${config.url}/models/${config.model}:streamGenerateContent?alt=sse',
        {'x-goog-api-key': config.effectiveKey},
        {
          'systemInstruction': {
            'parts': [
              {'text': system}
            ]
          },
          'contents': contents,
          if (tools.isNotEmpty)
            'tools': [
              {
                'functionDeclarations': [
                  for (final t in tools)
                    {
                      'name': t.name,
                      'description': t.description,
                      'parameters': t.parameters
                    },
                ],
              }
            ],
        },
        client,
      );
      final text = StringBuffer();
      final parts = <Map<String, dynamic>>[];
      final calls = <ToolCall>[];
      var inTok = 0, outTok = 0;
      await for (final e in sseData(resp)) {
        final um = e['usageMetadata'] as Map?;
        if (um != null) {
          inTok = ((um['promptTokenCount'] as num?) ?? inTok).toInt();
          outTok = ((um['candidatesTokenCount'] as num?) ?? 0).toInt() +
              ((um['thoughtsTokenCount'] as num?) ?? 0).toInt();
        }
        final cands = e['candidates'] as List?;
        if (cands == null || cands.isEmpty) continue;
        for (final p
            in ((cands.first as Map)['content'] as Map?)?['parts'] as List? ??
                const []) {
          final part = Map<String, dynamic>.from(p as Map);
          parts.add(part);
          if (part['text'] is String && part['thought'] != true) {
            text.write(part['text']);
            onText(part['text'] as String);
          } else if (part['text'] is String) {
            _onThinking(part['text'] as String);
          }
          final fc = part['functionCall'] as Map?;
          if (fc != null) {
            calls.add(ToolCall('call_${calls.length}', fc['name'] as String,
                Map<String, dynamic>.from(fc['args'] as Map? ?? {})));
          }
        }
      }
      return TurnResult(
          text: text.toString(),
          calls: calls,
          raw: parts,
          servedBy: config.model,
          inputTokens: inTok,
          outputTokens: outTok);
    } finally {
      client.close(force: true);
    }
  }

  // -------------------------------------------------------------------------
  // Ollama (/api/chat, NDJSON)

  Future<TurnResult> _ollama(List<AgentMsg> msgs, String system,
      List<ToolSpec> tools, void Function(String) onText) async {
    final useTools = tools.isNotEmpty && !noToolModels.contains(config.model);
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': system},
      for (final m in msgs)
        if (m.role == 'user')
          {
            'role': 'user',
            'content': m.text,
            if (m.images.isNotEmpty)
              'images': [for (final i in m.images) i.base64],
          }
        else if (m.role == 'assistant')
          (m.raw as Map<String, dynamic>?) ??
              {'role': 'assistant', 'content': m.text}
        else
          {'role': 'tool', 'content': m.text, 'tool_name': m.toolName},
    ];
    final client = HttpClient();
    try {
      final HttpClientResponse resp;
      try {
        resp = await _post(
          '${config.url}/api/chat',
          const {},
          {
            'model': config.model,
            'stream': true,
            'messages': messages,
            if (useTools)
              'tools': [
                for (final t in tools)
                  {
                    'type': 'function',
                    'function': {
                      'name': t.name,
                      'description': t.description,
                      'parameters': t.parameters
                    },
                  },
              ],
          },
          client,
        );
      } on HttpFailure catch (e) {
        // Modelo sem suporte a ferramentas: conversa normal.
        if (useTools &&
            e.message.toLowerCase().contains('does not support tools')) {
          noToolModels.add(config.model);
          return await _ollama(msgs, system, const [], onText);
        }
        rethrow;
      }
      final text = StringBuffer();
      final calls = <ToolCall>[];
      var inTok = 0, outTok = 0;
      await for (final line
          in resp.transform(utf8.decoder).transform(const LineSplitter())) {
        if (line.trim().isEmpty) continue;
        final j = jsonDecode(line) as Map<String, dynamic>;
        if (j['error'] != null) throw HttpFailure(j['error'] as String);
        if (j['done'] == true) {
          inTok = ((j['prompt_eval_count'] as num?) ?? 0).toInt();
          outTok = ((j['eval_count'] as num?) ?? 0).toInt();
        }
        final msg = j['message'] as Map? ?? const {};
        final th = msg['thinking'];
        if (th is String && th.isNotEmpty) _onThinking(th);
        final c = msg['content'];
        if (c is String && c.isNotEmpty) {
          text.write(c);
          onText(c);
        }
        for (final tc in (msg['tool_calls'] as List? ?? const [])) {
          final f = tc['function'] as Map? ?? const {};
          final args = f['arguments'];
          calls.add(ToolCall(
            'call_${calls.length}',
            f['name'] as String? ?? '',
            args is Map ? Map<String, dynamic>.from(args) : _parseArgs('$args'),
          ));
        }
      }
      final raw = <String, dynamic>{
        'role': 'assistant',
        'content': text.toString(),
        if (calls.isNotEmpty)
          'tool_calls': [
            for (final c in calls)
              {
                'function': {'name': c.name, 'arguments': c.args}
              },
          ],
      };
      return TurnResult(
          text: text.toString(),
          calls: calls,
          raw: raw,
          servedBy: config.model,
          inputTokens: inTok,
          outputTokens: outTok);
    } finally {
      client.close(force: true);
    }
  }
}
