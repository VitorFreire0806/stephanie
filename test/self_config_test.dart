import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Color;
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/tools.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/features/self_config.dart';
import 'package:stephanie/i18n/i18n.dart';
import 'package:stephanie/theme.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

Future<String> _run(AppController app, String tool, Map<String, dynamic> args) =>
    buildTools(app).firstWhere((t) => t.name == tool).run(args);

void main() {
  tearDown(() => I18n.set(AppLanguage.ptBR));

  test('A assistente muda as próprias configurações conversando', () async {
    final app = _offline();
    app.addModel(AiModelConfig(id: 'a', name: 'Llama', provider: AiProvider.ollama, baseUrl: 'http://127.0.0.1:1', model: 'llama3.2'));
    app.addModel(AiModelConfig(id: 'b', name: 'Claude', provider: AiProvider.anthropic, baseUrl: 'http://127.0.0.1:1', model: 'claude-x', apiKey: 'k'));
    app.setActiveModel('a');

    expect(await _run(app, 'alterar_configuracao', {'configuracao': 'idioma', 'valor': 'inglês'}), contains('English'));
    expect(app.language, AppLanguage.en);
    expect(tr('Tema'), 'Theme'); // a interface já mudou
    expect(app.stt.language, 'en');
    expect(await app.conversationContext('oi'), contains('Always answer in English'));

    await _run(app, 'alterar_configuracao', {'configuracao': 'idioma', 'valor': 'Español'});
    expect(app.language, AppLanguage.es);

    await _run(app, 'alterar_configuracao', {'configuracao': 'cor', 'valor': 'roxo'});
    expect(app.theme, StephanieTheme.personalizado);
    expect(app.customColor, const Color(0xFF8B5CF6));
    await _run(app, 'alterar_configuracao', {'configuracao': 'cor', 'valor': '#12ab34'});
    expect(app.customColor, const Color(0xFF12AB34));
    await _run(app, 'alterar_configuracao', {'configuracao': 'tema', 'valor': 'claro'});
    expect(app.theme, StephanieTheme.claro);

    await _run(app, 'alterar_configuracao', {'configuracao': 'modelo_pesado', 'valor': 'claude'});
    expect(app.features.heavyModelId, 'b');
    await _run(app, 'alterar_configuracao', {'configuracao': 'horario_resumo', 'valor': '7:45'});
    expect((app.features.briefingHour, app.features.briefingMinute), (7, 45));
    await _run(app, 'alterar_configuracao', {'configuracao': 'alertas', 'valor': 'não'});
    expect(app.alertsEnabled, isFalse);
    await _run(app, 'alterar_configuracao', {'configuracao': 'nome', 'valor': 'Dora'});
    expect(app.assistantName, 'Dora');
    expect(await _run(app, 'alterar_configuracao', {'configuracao': 'modelo_principal', 'valor': 'gpt'}),
        contains('não está conectado'));

    final now = await _run(app, 'ver_configuracoes', {});
    expect(now, allOf(contains('idioma: Español'), contains('tema: claro'), contains('modelo_pesado: Claude')));
  });

  test('Caminho direto: ordens claras funcionam sem modelo nenhum', () async {
    final app = _offline(); // sem modelo conectado
    Future<String?> q(String s) => quickSelfCommand(app, s);

    expect(await q('Mude o idioma para inglês'), 'Done! From now on I speak English.');
    expect(app.language, AppLanguage.en);
    await q('Stephanie, fale em espanhol');
    expect(app.language, AppLanguage.es);
    await q('switch the language to French');
    expect(app.language, AppLanguage.fr);
    await q('troca a língua para português de Portugal');
    expect(app.language, AppLanguage.ptPT);
    await q('muda o idioma pro português');
    expect(app.language, AppLanguage.ptBR);

    expect(await q('coloca o tema claro'), isNotNull);
    expect(app.theme, StephanieTheme.claro);
    await q('muda a cor para roxo');
    expect((app.theme, app.customColor), (StephanieTheme.personalizado, const Color(0xFF8B5CF6)));

    // Não é ordem de configuração: vai para o modelo.
    for (final s in [
      'qual é o idioma atual?',
      'traduza "bom dia" para inglês',
      'escreve um e-mail em inglês para o cliente',
      'muda o servidor para o Raspberry',
      'o tema da reunião é vendas',
      'fala sobre o Brasil',
    ]) {
      expect(await q(s), isNull, reason: s);
    }
    expect(app.language, AppLanguage.ptBR);

    // Pelo chat: responde na hora, sem chamar modelo.
    await app.sendMessage('Mude o idioma para inglês');
    expect(app.chat.messages.last.text, 'Done! From now on I speak English.');
    expect(app.language, AppLanguage.en);
  });

  test('Cria o projeto XYZ com 2 agentes que trabalham ao mesmo tempo', () async {
    // Stephanie (Ollama): cria o projeto, depois os dois agentes na mesma resposta.
    final mainSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var calls = 0;
    mainSrv.listen((req) async {
      final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
      req.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
      final n = calls++;
      Map<String, dynamic> msg;
      if (n == 0) {
        final tools = [for (final t in body['tools'] as List) t['function']['name']];
        expect(tools, containsAll(['criar_projeto', 'criar_agente', 'alterar_configuracao']));
        msg = {'content': '', 'tool_calls': [
          {'function': {'name': 'criar_projeto', 'arguments': {'nome': 'XYZ', 'modelo': 'GPT'}}},
        ]};
      } else if (n == 1) {
        msg = {'content': '', 'tool_calls': [
          {'function': {'name': 'criar_agente', 'arguments': {'projeto': 'XYZ', 'nome': 'Pesquisador', 'missao': 'Pesquise preços.'}}},
          {'function': {'name': 'criar_agente', 'arguments': {'projeto': 'XYZ', 'nome': 'Redator', 'missao': 'Escreva o texto.'}}},
        ]};
      } else {
        final results = [for (final m in body['messages'] as List) if (m['role'] == 'tool') '${m['content']}'].join();
        expect(results, allOf(contains('Agente Pesquisador'), contains('Agente Redator')));
        msg = {'content': 'Projeto XYZ pronto, com 2 agentes.'};
      }
      req.response.write('${jsonEncode({'message': msg, 'done': true})}\n');
      await req.response.close();
    });
    // Os agentes (protocolo da OpenAI), lentos de propósito.
    final arrivals = <DateTime>[], finishes = <DateTime>[];
    final prompts = <String>[];
    final agentSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    agentSrv.listen((req) async {
      arrivals.add(DateTime.now());
      final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
      prompts.add('${body['messages'][0]['content']}');
      final ask = '${(body['messages'] as List).last['content']}';
      await Future<void>.delayed(const Duration(milliseconds: 700));
      req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
      req.response.write('data: ${jsonEncode({'choices': [{'delta': {'content': 'Feito: $ask'}, 'finish_reason': 'stop'}]})}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
      finishes.add(DateTime.now());
    });

    final app = _offline();
    app.addModel(AiModelConfig(id: 'main', name: 'Llama', provider: AiProvider.ollama, baseUrl: 'http://127.0.0.1:${mainSrv.port}', model: 'llama3.2'));
    app.addModel(AiModelConfig(id: 'gpt', name: 'GPT', provider: AiProvider.openaiCompatible, baseUrl: 'http://127.0.0.1:${agentSrv.port}', model: 'gpt-teste', apiKey: 'k'));
    app.setActiveModel('main');
    app.chat.newConversation(keepProject: false);

    await app.sendMessage('Cria o projeto XYZ com um pesquisador e um redator.');

    expect(app.chat.messages.last.text, 'Projeto XYZ pronto, com 2 agentes.');
    final xyz = app.chat.projects.single;
    expect((xyz.name, xyz.modelId), ('XYZ', 'gpt'));
    final agents = app.chat.agentsOf(xyz.id);
    expect(agents.map((a) => a.title).toSet(), {'Agente Pesquisador', 'Agente Redator'});
    expect(agents.every((a) => a.messages.last.text.startsWith('Feito:')), isTrue);
    // Os dois rodaram juntos.
    final firstEnd = finishes.reduce((a, b) => a.isBefore(b) ? a : b);
    expect(arrivals.length, 2);
    expect(arrivals.every((a) => a.isBefore(firstEnd)), isTrue, reason: 'os agentes não rodaram ao mesmo tempo');

    // Uma tarefa nova vai para o mesmo agente (que lembra o que fez).
    final r = await _run(app, 'delegar_ao_agente', {'projeto': 'xyz', 'agente': 'redator', 'tarefa': 'Encurte o texto.'});
    expect(r, contains('Feito: Encurte o texto.'));
    final redator = agents.firstWhere((a) => a.agentName == 'Redator');
    expect(redator.messages.where((m) => m.fromUser).length, 2);
    expect(prompts.any((p) => p.contains('Redator')), isTrue);

    await mainSrv.close(force: true);
    await agentSrv.close(force: true);
  });
}
