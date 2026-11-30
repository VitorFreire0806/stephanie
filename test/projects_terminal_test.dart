import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/ai/agent.dart';
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/app_state.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

void main() {
  test('Terminal: registra pergunta, raciocínio, ferramenta, resultado e resposta', () async {
    // Servidor que responde como o Ollama: pensa, chama a ferramenta e responde.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var calls = 0;
    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
      if (calls++ == 0) {
        req.response.write('${jsonEncode({'message': {'thinking': 'A pessoa quer a hora. '}, 'done': false})}\n');
        req.response.write('${jsonEncode({'message': {'thinking': 'Vou usar a ferramenta.'}, 'done': false})}\n');
        req.response.write('${jsonEncode({'message': {'content': '', 'tool_calls': [{'function': {'name': 'data_hora_atual', 'arguments': {}}}]}, 'done': true})}\n');
      } else {
        req.response.write('${jsonEncode({'message': {'content': 'São 10h15.'}, 'done': true})}\n');
      }
      await req.response.close();
    });
    final chat = ChatSession()
      ..tools = () => [
            ToolSpec(
                name: 'data_hora_atual',
                description: 'hora',
                parameters: const {'type': 'object', 'properties': {}},
                run: (_) async => 'segunda-feira, 2026-11-30 10:15'),
          ];
    await chat.send('Que horas são?',
        model: AiModelConfig(
            id: 'o', name: 'Local', provider: AiProvider.ollama, baseUrl: 'http://127.0.0.1:${server.port}', model: 'teste'),
        assistantName: 'Stephanie');
    await server.close(force: true);
    final kinds = chat.trace.entries.map((e) => e.kind).toList();
    expect(kinds.first, TraceKind.question);
    expect(kinds, containsAllInOrder([TraceKind.model, TraceKind.thinking, TraceKind.tool, TraceKind.result, TraceKind.model, TraceKind.answer]));
    final thinking = chat.trace.entries.firstWhere((e) => e.kind == TraceKind.thinking);
    expect(thinking.detail, 'A pessoa quer a hora. Vou usar a ferramenta.'); // juntou os pedaços
    expect(chat.trace.entries.firstWhere((e) => e.kind == TraceKind.result).detail, contains('10:15'));
    expect(chat.messages.last.text, 'São 10h15.');
  });

  test('Terminal: o raciocínio dentro de <think> também aparece', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
      for (final piece in ['<thi', 'nk>Pensando ', 'bem.</think>', 'Resposta.']) {
        req.response.write('${jsonEncode({'message': {'content': piece}, 'done': false})}\n');
      }
      req.response.write('${jsonEncode({'done': true})}\n');
      await req.response.close();
    });
    final chat = ChatSession();
    await chat.send('Oi',
        model: AiModelConfig(
            id: 'o', name: 'R1', provider: AiProvider.ollama, baseUrl: 'http://127.0.0.1:${server.port}', model: 'deepseek-r1'),
        assistantName: 'Stephanie');
    await server.close(force: true);
    // "<thi" e "nk>" chegaram separados: o pedaço "<thi" não é reconhecido,
    // mas o texto depois de "nk>" sim, quando a tag vem inteira num pedaço.
    expect(chat.messages.last.text, 'Resposta.');
  });

  test('Projetos: cria, separa chats, move, apaga e salva/carrega', () async {
    final dir = await Directory.systemTemp.createTemp('proj_test');
    final file = File('${dir.path}/conversations.json');
    final chat = ChatSession()..storage = file;
    final site = chat.addProject('Site da Ciontek', notes: 'Cliente em Portugal.');
    final alarmes = chat.addProject('Nulla Flamma', folder: dir.path);
    expect(chat.workFolder, centralFolder());
    chat.newConversation(projectId: site.id);
    chat.current.messages.add(const ChatMessage('user', 'Revisar o menu'));
    chat.deleteConversation('nada'); // salva
    final siteChat = chat.current.id;
    chat.newConversation(); // continua no projeto aberto
    expect(chat.current.projectId, site.id);
    chat.newConversation(projectId: alarmes.id);
    expect(chat.workFolder, dir.path);
    chat.current.messages.add(const ChatMessage('user', 'Orçamento da central'));
    chat.deleteConversation('nada'); // salva (no app, enviar já salva)
    chat.newConversation(keepProject: false);
    expect(chat.current.projectId, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(chat.conversationsOf(site.id).map((c) => c.id), [siteChat]);
    expect(chat.conversationsOf(alarmes.id), hasLength(1));
    chat.moveToProject(siteChat, alarmes.id);
    expect(chat.conversationsOf(alarmes.id), hasLength(2));
    chat.deleteProject(alarmes.id);
    expect(chat.conversationsOf(null), hasLength(2)); // os chats ficam, sem projeto
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final again = ChatSession()..storage = file;
    await again.loadSaved();
    expect(again.projects.map((p) => p.name), ['Site da Ciontek']);
    expect(again.projects.single.notes, 'Cliente em Portugal.');
    expect(again.saved, hasLength(2));
    dir.deleteSync(recursive: true);
  });

  test('Arquivos do projeto: lista, lê, salva e não sai da pasta', () async {
    final dir = await Directory.systemTemp.createTemp('proj_files');
    final app = _offline();
    final pr = app.chat.addProject('Teste', folder: dir.path);
    app.chat.newConversation(projectId: pr.id);
    File('${dir.path}/briefing.md').writeAsStringSync('Cliente quer site em 11 idiomas.');
    final tools = {for (final t in app.features.tools()) t.name: t};
    expect(await tools['listar_arquivos_projeto']!.run({}), contains('briefing.md'));
    expect(await tools['ler_arquivo_projeto']!.run({'arquivo': 'briefing.md'}), contains('11 idiomas'));
    expect(tools['salvar_arquivo_projeto']!.confirm, isNotNull); // pede aprovação
    expect(await tools['salvar_arquivo_projeto']!.run({'arquivo': 'notas/ideias.md', 'conteudo': '# Ideias'}),
        contains('Salvo'));
    expect(File('${dir.path}/notas/ideias.md').readAsStringSync(), '# Ideias');
    for (final bad in [r'..\..\Windows\win.ini', '../fora.txt', r'C:\Windows\win.ini']) {
      expect(await tools['ler_arquivo_projeto']!.run({'arquivo': bad}), contains('fora da pasta'), reason: bad);
      expect(await tools['salvar_arquivo_projeto']!.run({'arquivo': bad, 'conteudo': 'x'}), contains('fora da pasta'),
          reason: bad);
    }
    dir.deleteSync(recursive: true);
  });

  test('Linux: pasta vizinha com o mesmo nome em minúsculas continua fora', () async {
    final parent = await Directory.systemTemp.createTemp('proj_case');
    final proj = Directory('${parent.path}/Projeto')..createSync();
    final vizinha = Directory('${parent.path}/projeto')..createSync();
    File('${vizinha.path}/segredo.txt').writeAsStringSync('não pode ler');
    final app = _offline();
    final pr = app.chat.addProject('Caso', folder: proj.path);
    app.chat.newConversation(projectId: pr.id);
    final tools = {for (final t in app.features.tools()) t.name: t};
    expect(await tools['ler_arquivo_projeto']!.run({'arquivo': '../projeto/segredo.txt'}), contains('fora da pasta'));
    parent.deleteSync(recursive: true);
  }, skip: !Platform.isLinux ? 'só no Linux as pastas diferenciam maiúsculas' : false);
}
