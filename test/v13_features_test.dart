import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show BuildContext, Brightness;
import 'package:stephanie/app_state.dart';
import 'package:stephanie/features/usage.dart';
import 'package:stephanie/i18n/i18n.dart';
import 'package:stephanie/system/desktop_shell.dart';
import 'package:stephanie/system/phone_server.dart';
import 'package:stephanie/theme.dart';
import 'package:stephanie/widgets/command_palette.dart';
import 'package:stephanie/widgets/history_search.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

void main() {
  tearDown(() => I18n.set(AppLanguage.ptBR));

  test('Custo: preços do Claude, local de graça, preço informado e aviso de limite', () {
    final u = UsageTracker(() {});
    double? warned;
    u
      ..monthlyLimit = 3
      ..onLimit = (spent, _) => warned = spent;
    final day = DateTime(2026, 11, 29);
    u.record('claude-opus-5-5', 500000, 0, at: day); // US$ 2
    expect(warned, isNull);
    u.record('claude-opus-5-5', 0, 100000, at: day); // + US$ 2
    expect(warned, closeTo(4, 1e-9));
    u.record('claude-opus-5-5', 1000, 1000, at: day);
    expect(warned, closeTo(4, 1e-9), reason: 'avisa uma vez por mês');
    u.record('llama3.2:1b', 9000000, 9000000, at: day, local: true);
    u.record('gpt-x', 1000000, 0, at: day);
    final rows = u.byModel('2026-11');
    expect(rows.first.model, 'claude-opus-5-5');
    expect(rows.firstWhere((r) => r.model == 'llama3.2:1b').cost, 0);
    expect(rows.firstWhere((r) => r.model == 'gpt-x').priced, isFalse);
    u.setPrice('gpt-x', const ModelPrice(2.5, 10));
    expect(u.byModel('2026-11').firstWhere((r) => r.model == 'gpt-x').cost, closeTo(2.5, 1e-9));
    // Volta igual depois de salvar.
    final again = UsageTracker(() {})..load(jsonDecode(jsonEncode(u.toJson())) as Map<String, dynamic>);
    expect(again.costOfMonth('2026-11'), closeTo(u.costOfMonth('2026-11'), 1e-9));
    expect(u.priceOf('claude-sonnet-5-5')!.input, 2);
    expect(u.priceOf('claude-haiku-5-5')!.output, 0.5);
  });

  test('Arquivos arrastados: texto e imagem vão junto com a próxima pergunta', () async {
    final dir = await Directory.systemTemp.createTemp('st_drop');
    final txt = File('${dir.path}/notas.txt')..writeAsStringSync('O orçamento da Padaria Sol é 1.200 euros.');
    final png = File('${dir.path}/print.png')..writeAsBytesSync(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII='));
    final app = _offline();
    final failed = await app.chat.attachFiles([txt.path, png.path, '${dir.path}/nao_existe.pdf']);
    expect(failed, ['nao_existe.pdf']);
    expect(app.chat.attachments.value.map((a) => a.name), ['notas.txt', 'print.png']);
    expect(app.chat.attachments.value.first.text, contains('Padaria Sol'));
    expect(app.chat.attachments.value.last.image, isNotNull);
    await app.chat.send('Resuma', model: null, assistantName: 'Stephanie');
    expect(app.chat.attachments.value, isEmpty);
    expect(app.chat.messages.first.text, contains('📎 notas.txt'));
    await dir.delete(recursive: true);
  });

  test('Busca nas conversas ignora acentos e maiúsculas', () async {
    final app = _offline();
    app.chat.addLocalExchange('Faça o ORÇAMENTO do site', 'Pronto.');
    app.chat.addLocalExchange('Bom dia', 'Bom dia!');
    expect(foldText('Orçamento Ação'), 'orcamento acao');
    final r = searchConversations(app.chat, 'orcamento');
    expect(r, hasLength(1));
    expect(r.single.$2, contains('ORÇAMENTO'));
    expect(searchConversations(app.chat, 'x'), isEmpty);
  });

  test('Paleta de comandos tem temas, idiomas, abas e painéis', () {
    final app = _offline();
    final cmds = paletteCommands(app).map((c) => c.label).toList();
    expect(cmds, containsAll(['Nova conversa', 'Modo mini', 'Agentes trabalhando', 'Idioma: English', 'Configurações: Custo']));
    paletteCommands(app).firstWhere((c) => c.label == 'Tema: Claro').run(_FakeContext());
    expect(app.theme, StephanieTheme.claro);
    paletteCommands(app).firstWhere((c) => c.label == 'Aumentar a letra').run(_FakeContext());
    expect(app.textScale, closeTo(1.1, 1e-9));
  });

  test('Tema segue o Windows: claro de dia, o escuro escolhido à noite', () {
    final app = _offline()..setTheme(StephanieTheme.vermelho);
    app.setUi(followSystemTheme: true);
    app.setSystemBrightness(Brightness.light);
    expect(app.effectiveTheme, StephanieTheme.claro);
    app.setSystemBrightness(Brightness.dark);
    expect(app.effectiveTheme, StephanieTheme.vermelho);
    app.setTheme(StephanieTheme.claro);
    expect(app.effectiveTheme, StephanieTheme.personalizado); // escuro de reserva
  });

  test('Atalho com o nome antigo continua funcionando', () {
    expect(hotkeyById('win+shift+s').label, 'Win + Shift + A');
    expect(hotkeyById('win+shift+a').key, 0x41);
  });

  test('Celular: pede o código, mostra a conversa e recebe mensagens', () async {
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = free.port;
    await free.close();
    final app = _offline()
      ..phonePort = port
      ..phoneToken = 'abc123';
    expect(await app.phone.start(), isNull);
    final http = HttpClient();
    Future<(int, String)> get(String path) async {
      final r = await (await http.getUrl(Uri.parse('http://127.0.0.1:$port$path'))).close();
      return (r.statusCode, await r.transform(utf8.decoder).join());
    }

    expect((await get('/api/state')).$1, 401);
    expect((await get('/api/state?t=errado')).$1, 401);
    final page = await get('/?t=abc123');
    expect(page.$1, 200);
    expect(page.$2, contains('STEPHANIE'));
    final post = await http.postUrl(Uri.parse('http://127.0.0.1:$port/api/send?t=abc123'));
    post.headers.contentType = ContentType.json;
    post.write(jsonEncode({'text': 'Olá do celular'}));
    expect((await post.close()).statusCode, 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final state = jsonDecode((await get('/api/state?t=abc123')).$2) as Map<String, dynamic>;
    expect((state['messages'] as List).first['text'], 'Olá do celular');
    http.close(force: true);
    await app.phone.stop();
    expect(PhoneServer.isPrivate(InternetAddress('192.168.1.20')), isTrue);
    expect(PhoneServer.isPrivate(InternetAddress('8.8.8.8')), isFalse);
  });
}

class _FakeContext extends Fake implements BuildContext {}
