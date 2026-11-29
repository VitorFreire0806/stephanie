// Testes de confiança: o que mais pesa para quem usa a Stephanie no dia a dia.
// Gasto lido de cada provedor, traduções completas, nenhum resto de conteúdo
// só da Tech Lab e configurações antigas abrindo sem erro.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/ai/agent.dart';
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/ai/tools.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/features/features.dart';
import 'package:stephanie/i18n/i18n.dart';
import 'package:stephanie/settings/settings_dialog.dart';
import 'package:stephanie/theme.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

/// Servidor falso que responde como o provedor responderia.
Future<(HttpServer, String)> _serve(void Function(HttpRequest req) answer) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((req) async {
    await utf8.decoder.bind(req).join();
    answer(req);
    await req.response.close();
  });
  return (s, 'http://127.0.0.1:${s.port}');
}

void _sse(HttpRequest req, List<Map<String, dynamic>> events, {bool openai = false}) {
  req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
  for (final e in events) {
    if (!openai) req.response.write('event: ${e['type']}\n');
    req.response.write('data: ${jsonEncode(e)}\n\n');
  }
  if (openai) req.response.write('data: [DONE]\n\n');
}

AiModelConfig _model(AiProvider p, String url, String model) =>
    AiModelConfig(id: 'm', name: 'm', provider: p, baseUrl: url, model: model, apiKey: 'k');

Future<TurnResult> _turn(AiModelConfig m) =>
    AgentClient(m).turn([AgentMsg.user('Oi')], system: 'sys', tools: const [], onText: (_) {});

/// Textos de tr('...') escritos no código (sem o arquivo gerado).
Map<String, String> _sourceStrings() {
  final pat = RegExp(r"""(?<![\w.])tr\(\s*'((?:[^'\\]|\\.)*)'""");
  final out = <String, String>{};
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('.dart') || f.path.endsWith('translations.dart')) continue;
    for (final m in pat.allMatches(f.readAsStringSync())) {
      out[m.group(1)!.replaceAll(r"\'", "'").replaceAll(r'\$', r'$')] = f.path;
    }
  }
  return out;
}

final _langs = {
  for (final l in ['en', 'es', 'fr', 'it', 'de', 'uk', 'ru', 'ja', 'zh'])
    l: jsonDecode(File('tools/i18n/$l.json').readAsStringSync()) as Map<String, dynamic>,
};

void main() {
  tearDown(() {
    I18n.set(AppLanguage.ptBR);
    AppController.settingsFileOverride = null;
  });

  // -------------------------------------------------------------------------
  group('Gasto lido de cada provedor (base da aba Custo)', () {
    test('Claude: entrada com cache e saída do message_delta', () async {
      final (s, url) = await _serve((req) => _sse(req, [
            {
              'type': 'message_start',
              'message': {
                'model': 'claude-opus-5-5',
                'usage': {'input_tokens': 100, 'cache_read_input_tokens': 50, 'cache_creation_input_tokens': 10, 'output_tokens': 1}
              }
            },
            {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': ''}},
            {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': 'Olá'}},
            {'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}, 'usage': {'output_tokens': 42}},
          ]));
      final r = await _turn(_model(AiProvider.anthropic, url, 'claude-opus-5-5'));
      await s.close(force: true);
      expect(r.text, 'Olá');
      expect(r.inputTokens, 160);
      expect(r.outputTokens, 42);
    });

    test('OpenAI: usage no último pedaço do streaming', () async {
      final (s, url) = await _serve((req) => _sse(req, [
            {'model': 'gpt-x', 'choices': [{'delta': {'content': 'Olá'}}]},
            {'choices': [{'delta': {}, 'finish_reason': 'stop'}]},
            {'choices': [], 'usage': {'prompt_tokens': 70, 'completion_tokens': 9}},
          ], openai: true));
      final r = await _turn(_model(AiProvider.openai, url, 'gpt-x'));
      await s.close(force: true);
      expect(r.text, 'Olá');
      expect((r.inputTokens, r.outputTokens), (70, 9));
    });

    test('Gemini: usageMetadata soma o raciocínio na saída', () async {
      final (s, url) = await _serve((req) => _sse(req, [
            {
              'candidates': [
                {'content': {'parts': [{'text': 'Olá'}]}, 'finishReason': 'STOP'}
              ],
              'usageMetadata': {'promptTokenCount': 30, 'candidatesTokenCount': 5, 'thoughtsTokenCount': 7}
            },
          ], openai: true));
      final r = await _turn(_model(AiProvider.gemini, url, 'gemini-x'));
      await s.close(force: true);
      expect(r.text, 'Olá');
      expect((r.inputTokens, r.outputTokens), (30, 12));
    });

    test('Ollama: contagem no fim da resposta', () async {
      final (s, url) = await _serve((req) {
        req.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
        req.response.write('${jsonEncode({'message': {'role': 'assistant', 'content': 'Olá'}, 'done': false})}\n');
        req.response.write('${jsonEncode({'message': {'role': 'assistant', 'content': ''}, 'done': true, 'prompt_eval_count': 25, 'eval_count': 4})}\n');
      });
      final r = await _turn(_model(AiProvider.ollama, url, 'llama3.2:1b'));
      await s.close(force: true);
      expect(r.text, 'Olá');
      expect((r.inputTokens, r.outputTokens), (25, 4));
    });

    test('Conversa de verdade vira gasto na aba Custo', () async {
      final (s, url) = await _serve((req) => _sse(req, [
            {
              'type': 'message_start',
              'message': {'model': 'claude-sonnet-5-5', 'usage': {'input_tokens': 500000, 'output_tokens': 0}}
            },
            {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': ''}},
            {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': 'Pronto.'}},
            {'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}, 'usage': {'output_tokens': 100000}},
          ]));
      final app = _offline();
      await app.chat.send('Oi', model: _model(AiProvider.anthropic, url, 'claude-sonnet-5-5'), assistantName: 'Stephanie');
      await s.close(force: true);
      final now = DateTime.now();
      final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
      final row = app.usage.byModel(month).single;
      expect((row.model, row.input, row.output, row.calls), ('claude-sonnet-5-5', 500000, 100000, 1));
      // O servidor de teste está neste PC, então conta como modelo local (de graça).
      expect(row.cost, 0);
      // O mesmo consumo num Claude de verdade: 0,5M de entrada a US$ 2 + 0,1M de saída a US$ 10 = US$ 2.
      final cloud = _model(AiProvider.anthropic, 'https://api.anthropic.com', 'claude-sonnet-5-5');
      expect(Features.isLocalModel(cloud), isFalse);
      final other = _offline();
      other.chat.onUsage!(cloud, 500000, 100000);
      expect(other.usage.costOfMonth(month), closeTo(2, 1e-9));
    });
  });

  // -------------------------------------------------------------------------
  group('Traduções', () {
    test('todo texto da interface existe nos 11 idiomas, com os mesmos marcadores', () {
      final cat = (jsonDecode(File('tools/i18n/catalog.json').readAsStringSync()) as Map<String, dynamic>).keys.toList();
      final marks = RegExp(r'\{\d+\}');
      String sig(String t) => (marks.allMatches(t).map((m) => m[0]!).toList()..sort()).join();
      final problems = <String>[];
      for (final key in _sourceStrings().keys) {
        final idx = cat.indexOf(key) + 1;
        if (idx == 0) continue; // coberto pelo teste de baixo
        for (final lang in ['en', 'es', 'fr', 'it', 'de', 'uk', 'ru', 'ja', 'zh']) {
          final v = _langs[lang]!['$idx'] as String?;
          if (v == null || v.trim().isEmpty) {
            problems.add('$lang sem tradução: $key');
          } else if (sig(v) != sig(key)) {
            problems.add('$lang com marcadores diferentes: $key');
          }
        }
      }
      expect(problems, isEmpty, reason: problems.take(20).join('\n'));
    });

    test('o app mostra a tradução que está no arquivo de idioma', () {
      final cat = (jsonDecode(File('tools/i18n/catalog.json').readAsStringSync()) as Map<String, dynamic>).keys.toList();
      String unescape(String t) => t.replaceAll(r'\n', '\n');
      var checked = 0;
      for (final key in _sourceStrings().keys) {
        final idx = cat.indexOf(key) + 1;
        final en = _langs['en']!['$idx'] as String?;
        if (idx == 0 || en == null) continue;
        I18n.set(AppLanguage.en);
        expect(tr(unescape(key)), unescape(en), reason: key);
        checked++;
      }
      expect(checked, greaterThan(500));
    });

    test('o arquivo de traduções está atualizado com o catálogo', () {
      final cat = jsonDecode(File('tools/i18n/catalog.json').readAsStringSync()) as Map<String, dynamic>;
      final code = _sourceStrings().keys.toSet();
      final notInCatalog = code.where((k) => !cat.containsKey(k)).toList();
      expect(notInCatalog, isEmpty, reason: 'rode o fluxo de tradução: ${notInCatalog.take(5)}');
    });
  });

  // -------------------------------------------------------------------------
  group('Plataforma universal (nada só da Tech Lab)', () {
    // Créditos de quem desenvolve continuam.
    const allowed = ['Licença Apache 2.0 · Tech Lab Development', 'Desenvolvido pela Tech Lab Development'];
    final banned = RegExp(r'Tech ?Lab|Ciontek|Vitor|orçamento|recibo', caseSensitive: false);

    test('textos da interface não falam da Tech Lab nem de clientes dela', () {
      final bad = _sourceStrings().entries
          .where((e) => !allowed.contains(e.key) && banned.hasMatch(e.key))
          .map((e) => '${e.value}: ${e.key}')
          .toList();
      expect(bad, isEmpty, reason: bad.join('\n'));
    });

    test('instruções e ferramentas da IA são neutras', () {
      final app = _offline();
      expect(ChatSession.systemPrompt('Stephanie'), isNot(matches(banned)));
      final tools = buildTools(app);
      for (final t in tools) {
        expect('${t.name} ${t.description} ${jsonEncode(t.parameters)}', isNot(matches(RegExp(r'Tech ?Lab|Ciontek'))),
            reason: t.name);
      }
      final names = tools.map((t) => t.name).toSet();
      for (final gone in ['criar_orcamento', 'emitir_recibo', 'listar_clientes', 'salvar_cliente', 'listar_documentos', 'marcar_orcamento']) {
        expect(names, isNot(contains(gone)));
      }
    });

    test('não existe mais aba nem card de clientes', () {
      expect(SettingsTab.values.map((t) => t.name), isNot(contains('clientes')));
      expect(CardKind.values.map((k) => k.name), isNot(contains('clients')));
    });
  });

  // -------------------------------------------------------------------------
  group('Configurações', () {
    test('arquivo antigo (com clientes e orçamentos) abre sem erro', () async {
      final dir = await Directory.systemTemp.createTemp('st_old');
      final f = File('${dir.path}/settings.json')
        ..writeAsStringSync(jsonEncode({
          'version': '1.2.0',
          'theme': 'vermelho',
          'left': ['status', 'clients', 'pc'],
          'right': ['agenda', 'tasks', 'actions'],
          'budgetCounter': 7,
          'assistantName': 'Stephanie',
          'features': {
            'clients': {'clients': [{'id': '1', 'name': 'Padaria Sol'}], 'docs': [], 'receiptCounter': 3},
          },
        }));
      AppController.settingsFileOverride = f;
      final app = AppController()..live = false;
      await app.load();
      expect(app.theme, StephanieTheme.vermelho);
      expect(app.left, [CardKind.status, CardKind.pc]);
      expect(app.onboarded, isTrue, reason: 'quem já usava não vê os primeiros passos');
      expect(jsonEncode(app.toJson()), isNot(contains('budgetCounter')));
      await dir.delete(recursive: true);
    });

    test('preferências novas voltam iguais depois de salvar', () async {
      final dir = await Directory.systemTemp.createTemp('st_round');
      final f = File('${dir.path}/settings.json');
      final a = _offline()
        ..setTheme(StephanieTheme.azul)
        ..setUi(textScale: 1.2, compact: true, followSystemTheme: true, desktopNotifications: false)
        ..phonePort = 9123
        ..phoneToken = 'tok';
      a.usage.setLimit(25);
      a.usage.record('claude-haiku-5-5', 1000, 1000);
      f.writeAsStringSync(jsonEncode(a.toJson()));
      AppController.settingsFileOverride = f;
      final b = AppController()..live = false;
      await b.load();
      expect(b.theme, StephanieTheme.azul);
      expect(b.textScale, closeTo(1.2, 1e-9));
      expect(b.compact, isTrue);
      expect(b.followSystemTheme, isTrue);
      expect(b.desktopNotifications, isFalse);
      expect((b.phonePort, b.phoneToken), (9123, 'tok'));
      expect(b.usage.monthlyLimit, 25);
      await dir.delete(recursive: true);
    });
  });
}
