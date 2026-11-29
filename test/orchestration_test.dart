import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/app_state.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

/// Servidor falso de um provedor; guarda quando cada pedido chegou e terminou.
class _Fake {
  _Fake(this.server);
  final HttpServer server;
  final arrivals = <DateTime>[];
  final finishes = <DateTime>[];
  final bodies = <Map<String, dynamic>>[];
  String get url => 'http://127.0.0.1:${server.port}';

  static Future<_Fake> start(Future<void> Function(HttpRequest r, Map<String, dynamic> body, int call) h) async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final f = _Fake(s);
    var n = 0;
    s.listen((req) async {
      f.arrivals.add(DateTime.now());
      final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
      f.bodies.add(body);
      await h(req, body, n++);
      await req.response.close();
      f.finishes.add(DateTime.now());
    });
    return f;
  }
}

void main() {
  test('A Stephanie manda tarefas para 2 projetos com modelos diferentes, que rodam ao mesmo tempo', () async {
    // Stephanie (Ollama): delega para os dois projetos na mesma resposta.
    final stephanie = await _Fake.start((req, body, call) async {
      req.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
      if (call == 0) {
        final tools = [for (final t in body['tools'] as List) t['function']['name']];
        expect(tools, contains('delegar_ao_projeto'));
        expect('${body['messages'][0]['content']}', contains('comanda estes projetos'));
        req.response.write('${jsonEncode({
          'message': {
            'content': '',
            'tool_calls': [
              {'function': {'name': 'delegar_ao_projeto', 'arguments': {'projeto': 'Site', 'tarefa': 'Revise o menu.'}}},
              {'function': {'name': 'delegar_ao_projeto', 'arguments': {'projeto': 'Alarmes', 'tarefa': 'Liste os sensores.'}}},
            ]
          },
          'done': true
        })}\n');
      } else {
        // A Stephanie recebe as duas respostas e conclui.
        final results = [for (final m in body['messages'] as List) if (m['role'] == 'tool') m['content']];
        expect(results.join(), allOf(contains('Menu revisado'), contains('3 sensores')));
        req.response.write('${jsonEncode({'message': {'content': 'Os dois projetos terminaram: menu revisado e 3 sensores.'}, 'done': true})}\n');
      }
    });
    // Projeto "Site" (protocolo da OpenAI) e projeto "Alarmes" (protocolo do Claude), lentos de propósito.
    final gpt = await _Fake.start((req, body, call) async {
      expect('${body['messages'][0]['content']}', contains('projeto "Site"'));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
      req.response.write('data: ${jsonEncode({'choices': [{'delta': {'content': 'Menu revisado.'}, 'finish_reason': 'stop'}]})}\n\n');
      req.response.write('data: [DONE]\n\n');
    });
    final claude = await _Fake.start((req, body, call) async {
      expect('${body['system']}', contains('projeto "Alarmes"'));
      // O projeto não recebe a ferramenta de delegar (só a Stephanie comanda).
      expect([for (final t in body['tools'] as List) t['name']], isNot(contains('delegar_ao_projeto')));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
      for (final e in [
        {'type': 'message_start', 'message': {'model': 'claude-teste'}},
        {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': ''}},
        {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': 'Encontrei 3 sensores.'}},
        {'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}},
      ]) {
        req.response.write('event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n');
      }
    });

    final app = _offline();
    app.addModel(AiModelConfig(id: 'main', name: 'Llama (Stephanie)', provider: AiProvider.ollama, baseUrl: stephanie.url, model: 'llama3.2'));
    app.addModel(AiModelConfig(id: 'gpt', name: 'GPT', provider: AiProvider.openaiCompatible, baseUrl: gpt.url, model: 'gpt-teste', apiKey: 'k'));
    app.addModel(AiModelConfig(id: 'claude', name: 'Claude', provider: AiProvider.anthropic, baseUrl: claude.url, model: 'claude-teste', apiKey: 'k'));
    app.setActiveModel('main');
    app.chat.addProject('Site').modelId = 'gpt';
    app.chat.addProject('Alarmes').modelId = 'claude';
    app.chat.newConversation(keepProject: false);

    final busySeen = <int>{};
    app.chat.working.addListener(() => busySeen.add(app.chat.working.value.length));
    await app.sendMessage('Peça para os projetos trabalharem.');
    for (final f in [stephanie, gpt, claude]) {
      await f.server.close(force: true);
    }

    expect(app.chat.messages.last.text, 'Os dois projetos terminaram: menu revisado e 3 sensores.');
    // Simultâneo: o segundo pedido chegou antes de o primeiro terminar.
    final aStart = gpt.arrivals.single, bStart = claude.arrivals.single;
    final firstEnd = [gpt.finishes.single, claude.finishes.single].reduce((a, b) => a.isBefore(b) ? a : b);
    expect(aStart.isBefore(firstEnd) && bStart.isBefore(firstEnd), isTrue, reason: 'os projetos não rodaram juntos');
    expect(busySeen, contains(2)); // dois projetos trabalhando ao mesmo tempo
    expect(app.chat.working.value, isEmpty);
    // Cada projeto guardou a tarefa e a resposta, com o próprio modelo.
    final site = app.chat.conversationsOf(app.chat.projects[0].id).single;
    expect(site.delegated, isTrue);
    expect(site.title, 'Tarefas da assistente');
    expect(site.messages.last.model, 'gpt-teste');
    expect(app.chat.conversationsOf(app.chat.projects[1].id).single.messages.last.text, 'Encontrei 3 sensores.');
    // O terminal mostra o que cada projeto fez, com o nome dele.
    final lines = app.chat.trace.entries.map((e) => e.text).toList();
    expect(lines.any((l) => l.startsWith('[Site] chamando gpt-teste')), isTrue);
    expect(lines.any((l) => l.startsWith('[Alarmes] chamando claude-teste')), isTrue);
  });

  test('Quem responde: modelo do chat > modelo do projeto > modelo da Stephanie', () {
    final app = _offline();
    final main = AiModelConfig(id: 'main', name: 'Main', provider: AiProvider.ollama, baseUrl: 'x', model: 'm');
    final proj = AiModelConfig(id: 'p', name: 'Proj', provider: AiProvider.ollama, baseUrl: 'x', model: 'p');
    final own = AiModelConfig(id: 'c', name: 'Chat', provider: AiProvider.ollama, baseUrl: 'x', model: 'c');
    app
      ..addModel(main)
      ..addModel(proj)
      ..addModel(own)
      ..setActiveModel('main');
    final chat = app.chat;
    expect(chat.modelFor(chat.current, app.activeModel, app.models)!.id, 'main');
    final pr = chat.addProject('X')..modelId = 'p';
    chat.newConversation(projectId: pr.id);
    expect(chat.modelFor(chat.current, app.activeModel, app.models)!.id, 'p');
    chat.setConversationModel(chat.current.id, 'c');
    expect(chat.modelFor(chat.current, app.activeModel, app.models)!.id, 'c');
    // Dentro de um projeto, a ferramenta de delegar não aparece.
    expect(app.features.tools().map((t) => t.name), isNot(contains('delegar_ao_projeto')));
    chat.newConversation(keepProject: false);
    expect(app.features.tools().map((t) => t.name), contains('delegar_ao_projeto'));
  });
}
