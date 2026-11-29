import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/ai/discovery.dart';
import 'package:stephanie/ai/ollama_manager.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/cards/cards.dart';
import 'package:stephanie/main.dart';
import 'package:stephanie/services/calendar_ics.dart';
import 'package:stephanie/services/server_probe.dart';
import 'package:stephanie/settings/settings_dialog.dart';
import 'package:stephanie/system/secret_store.dart';
import 'package:stephanie/theme.dart';
import 'package:stephanie/voice/mic_recorder.dart';
import 'package:stephanie/voice/speech_to_text.dart';
import 'package:stephanie/voice/voice_loop.dart';
import 'package:stephanie/voice/voices.dart';
import 'package:stephanie/widgets/card_board.dart';
import 'package:stephanie/widgets/chat_history.dart';
import 'package:stephanie/widgets/chat_overlay.dart';
import 'package:stephanie/widgets/particle_network.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

Future<void> _pumpApp(WidgetTester tester, AppController app) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(StephanieApp(controller: app));
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('Estrutura da Stephanie', (tester) async {
    await _pumpApp(tester, _offline());

    expect(find.text('S.T.E.P.H.A.N.I.E'), findsOneWidget);
    expect(find.byType(ParticleNetwork), findsOneWidget);
    expect(find.byType(DashboardCard), findsNWidgets(6));
    expect(find.text('STATUS DA STEPHANIE'), findsOneWidget);
    expect(find.text('ESTE COMPUTADOR'), findsOneWidget);
    expect(find.text('SERVIDORES'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.pause_rounded));
    await tester.pump();
    expect(
        find.descendant(
            of: find.byType(ParticleNetwork),
            matching: find.byIcon(Icons.play_arrow_rounded)),
        findsOneWidget);
  });

  testWidgets('Excluir card e abrir configurações', (tester) async {
    final app = _offline();
    await _pumpApp(tester, app);

    app.hideCard(CardKind.actions);
    await tester.pump();
    expect(find.byType(DashboardCard), findsNWidgets(5));
    expect(app.hidden, [CardKind.actions]);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SettingsDialog), findsOneWidget);
    await tester.tap(find.text('Cards').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Mostrar'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.hidden, isEmpty);
  });

  for (final size in const [
    Size(1000, 680),
    Size(1440, 900),
    Size(1920, 1080)
  ]) {
    testWidgets(
        'Ações rápidas com botões iguais em ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(StephanieApp(controller: _offline()));
      await tester.pump(const Duration(milliseconds: 100));

      final sizes = [
        for (final label in [
          'Novo orçamento',
          'Gerar vídeo',
          'Publicar site',
          'Fazer backup'
        ])
          tester.getSize(find
              .ancestor(of: find.text(label), matching: find.byType(InkWell))
              .first),
      ];
      expect(sizes.toSet().length, 1, reason: 'tamanhos: $sizes');
      expect(sizes.first.height, 64);
    });
  }

  test('Mover cards entre colunas', () {
    final app = _offline();
    app.moveCard(CardKind.status, toLeft: false, onto: CardKind.tasks);
    expect(app.left, [CardKind.pc, CardKind.server]);
    expect(app.right,
        [CardKind.agenda, CardKind.status, CardKind.tasks, CardKind.actions]);

    app.moveCard(CardKind.agenda, toLeft: false, onto: CardKind.tasks);
    expect(app.right,
        [CardKind.status, CardKind.tasks, CardKind.agenda, CardKind.actions]);

    app.moveCard(CardKind.actions, toLeft: true);
    expect(app.left.last, CardKind.actions);
  });

  test('Tema azul royal existe', () {
    expect(StephaniePalette.of(StephanieTheme.azul).accent,
        const Color(0xFF2F6BFF));
  });

  test('Agenda .ics: evento simples e semanal', () {
    final cal = CalendarSource(
        id: 'x',
        name: 'T',
        provider: CalendarProvider.ics,
        url: '',
        color: 0xFF000000);
    const ics = 'BEGIN:VCALENDAR\r\n'
        'BEGIN:VEVENT\r\nDTSTART:20261127T093000\r\nSUMMARY:Reunião\\, Ciontek\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nDTSTART;VALUE=DATE:20261127\r\nSUMMARY:Feriado\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nDTSTART:20261106T140000\r\nRRULE:FREQ=WEEKLY;BYDAY=FR\r\nSUMMARY:Semanal\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nDTSTART:20261126T100000\r\nSUMMARY:Ontem\r\nEND:VEVENT\r\n'
        'END:VCALENDAR\r\n';
    final ev = parseIcsForDay(ics, DateTime(2026, 11, 27), cal);
    expect(ev.map((e) => e.title), ['Feriado', 'Reunião, Ciontek', 'Semanal']);
    expect(ev[1].start.hour, 9);
  });

  testWidgets('Nome da assistente muda título, caixa e card', (tester) async {
    final app = _offline();
    await _pumpApp(tester, app);
    expect(find.text('S.T.E.P.H.A.N.I.E'), findsOneWidget);

    app.setAssistantName('Ana');
    await tester.pump();
    expect(find.text('A.N.A'), findsOneWidget);
    expect(find.text('STATUS DA ANA'), findsOneWidget);

    app.setAssistantName('   ');
    expect(app.assistantName, 'Stephanie');
  });

  testWidgets('Abas Geral, Modelos de IA e Vozes abrem', (tester) async {
    final app = _offline();
    await _pumpApp(tester, app);
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Nome da assistente'.toUpperCase()), findsOneWidget);

    await tester.tap(find.text('Modelos de IA').first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Claude (Anthropic)'), findsOneWidget);
    expect(find.text('Ollama (local)'), findsOneWidget);

    await tester.tap(find.text('Vozes').first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Piper (local, baixada)'), findsOneWidget);
    expect(find.text('Azure (Microsoft)'), findsOneWidget);
  });

  test('Chaves de API não ficam em texto puro no arquivo', () {
    const key = 'sk-teste-123';
    final stored = SecretStore.protect(key);
    expect(stored.contains(key), isFalse);
    expect(SecretStore.reveal(stored), key);

    final app = _offline()
      ..addModel(AiModelConfig(
        id: 'm1',
        name: 'Claude',
        provider: AiProvider.anthropic,
        baseUrl: AiProvider.anthropic.defaultBaseUrl,
        model: 'claude-opus-5-5',
        apiKey: key,
      ));
    final json = app.toJson().toString();
    expect(json.contains(key), isFalse);
    expect(app.activeModelId, 'm1');
  });

  test(
      'Busca automática conecta, escolhe o ativo e respeita o que foi removido',
      () {
    DiscoveredAi found(String id, AiProvider p, List<String> models,
            {bool ready = true}) =>
        DiscoveredAi(
          sourceId: id,
          label: p.label,
          origin: 'teste',
          provider: p,
          baseUrl: p.defaultBaseUrl,
          models: models,
          ready: ready,
        );

    final app = _offline();
    final added = app.applyDiscovery([
      found('local:11434', AiProvider.ollama,
          ['nomic-embed-text', 'gemma4:latest']),
      found('env:ANTHROPIC_API_KEY', AiProvider.anthropic,
          ['claude-haiku-5-5', 'claude-opus-5-5']),
      found('env:XAI_API_KEY', AiProvider.xai, const [], ready: false),
    ]);
    expect(added.length, 2);
    // Claude vem antes do local na preferência, e o modelo padrão é o Opus 5.5.
    expect(app.activeModel!.model, 'claude-opus-5-5');
    // No Ollama, pula o modelo só de embeddings.
    expect(app.models.firstWhere((m) => m.provider == AiProvider.ollama).model,
        'gemma4:latest');

    // Repetir a busca não duplica.
    expect(
        app.applyDiscovery([
          found('local:11434', AiProvider.ollama, ['gemma4:latest'])
        ]),
        isEmpty);

    // Removido pelo usuário: não volta sozinho.
    final local = app.models.firstWhere((m) => m.sourceId == 'local:11434');
    app.removeModel(local.id);
    expect(
        app.applyDiscovery([
          found('local:11434', AiProvider.ollama, ['gemma4:latest'])
        ]),
        isEmpty);
    expect(app.dismissedSources, contains('local:11434'));
  });

  test('Chave de variável de ambiente não é copiada para o arquivo', () {
    final cfg = AiModelConfig(
      id: 'x',
      name: 'GPT',
      provider: AiProvider.openai,
      baseUrl: AiProvider.openai.defaultBaseUrl,
      model: 'gpt-5',
      keyEnv: 'OPENAI_API_KEY',
    );
    final j = cfg.toJson(SecretStore.protect);
    expect(j['keyEnv'], 'OPENAI_API_KEY');
    expect(j['apiKey'], '');
  });

  test('Modelo padrão por provedor', () {
    expect(pickModel(AiProvider.xai, ['grok-2-image', 'grok-4', 'grok-3']),
        'grok-4');
    expect(
        pickModel(AiProvider.openai,
            ['gpt-4o-audio', 'gpt-5', 'gpt-4o', 'whisper-1']),
        'gpt-5');
  });

  testWidgets('Conversa: pensa, responde na tela e limpa o raciocínio',
      (tester) async {
    final pending = Completer<AiReply>();
    List<ChatTurn>? sentTurns;
    final app = AppController(
      chat: ChatSession(sender: (model, turns, system) {
        sentTurns = turns;
        return pending.future;
      }),
    )
      ..persist = false
      ..live = false
      ..addModel(AiModelConfig(
        id: 'local',
        name: 'Ollama',
        provider: AiProvider.ollama,
        baseUrl: 'http://localhost:11434',
        model: 'gemma4:latest',
      ));
    await _pumpApp(tester, app);

    await tester.enterText(find.byType(TextField).last, 'Oi, tudo bem?');
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 50));

    expect(app.chat.thinking.value, isTrue);
    expect(find.text('Stephanie está pensando'), findsOneWidget);
    expect(sentTurns!.last.text, 'Oi, tudo bem?');

    pending.complete(
        const AiReply('<think>vou cumprimentar</think>Olá! Tudo ótimo.'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(app.chat.thinking.value, isFalse);
    expect(find.text('Olá! Tudo ótimo.'), findsOneWidget);
    expect(find.textContaining('vou cumprimentar'), findsNothing);
  });

  test('Sem modelo conectado, avisa em vez de travar', () async {
    final chat = ChatSession(
        sender: (m, t, s) => throw StateError('não deveria chamar'));
    await chat.send('Olá', model: null, assistantName: 'Stephanie');
    expect(chat.messages.last.error, isTrue);
    expect(chat.thinking.value, isFalse);
  });

  testWidgets(
      'Rede mostra só a pergunta atual; histórico mostra tudo e abre/fecha',
      (tester) async {
    var n = 0;
    final app = AppController(
      chat: ChatSession(sender: (m, t, s) async => AiReply('Resposta ${++n}')),
    )
      ..persist = false
      ..live = false
      ..addModel(AiModelConfig(
        id: 'm',
        name: 'Local',
        provider: AiProvider.ollama,
        baseUrl: 'http://localhost:11434',
        model: 'gemma4:latest',
      ));
    await _pumpApp(tester, app);

    await app.sendMessage('Primeira pergunta');
    await tester.pump();
    await app.sendMessage('Segunda pergunta');
    await tester.pump();

    final overlay = find.byType(ChatOverlay);
    expect(
        find.descendant(of: overlay, matching: find.text('Segunda pergunta')),
        findsOneWidget);
    expect(find.descendant(of: overlay, matching: find.text('Resposta 2')),
        findsOneWidget);
    expect(
        find.descendant(of: overlay, matching: find.text('Primeira pergunta')),
        findsNothing);

    // Histórico fechado por padrão.
    expect(find.byType(ChatHistoryPanel), findsNothing);
    await tester.tap(find.byIcon(Icons.history_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final history = find.byType(ChatHistoryPanel);
    expect(history, findsOneWidget);
    for (final t in [
      'Primeira pergunta',
      'Resposta 1',
      'Segunda pergunta',
      'Resposta 2'
    ]) {
      expect(
          find.descendant(of: history, matching: find.text(t)), findsOneWidget);
    }

    // Fechar: a rede volta a ocupar o espaço.
    final narrow = tester.getSize(find.byType(ParticleNetwork)).width;
    await tester.tap(find.byIcon(Icons.history_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(ChatHistoryPanel), findsNothing);
    expect(tester.getSize(find.byType(ParticleNetwork)).width,
        greaterThan(narrow));
  });

  test('Motor de transcrição: automático escolhe o que existir', () {
    const auto = SttConfig();
    // Sem chave nem whisper.cpp: no Windows usa a fala do sistema.
    final fallback = SttEngine.resolve(auto, const [],
        environment: const {}, installedExe: '', installedModel: '');
    if (Platform.isWindows) {
      expect(fallback!.provider, SttProvider.windows);
      expect(fallback.language, 'pt-BR');
      expect(fallback.listensDirectly, isTrue);
    } else {
      expect(fallback, isNull);
    }
    expect(
        SttEngine.resolve(
            const SttConfig(provider: SttProvider.openai), const [],
            environment: const {}, installedExe: '', installedModel: ''),
        isNull);

    final viaEnv = SttEngine.resolve(auto, const [],
        environment: const {'GROQ_API_KEY': 'g'},
        installedExe: '',
        installedModel: '');
    expect(viaEnv!.provider, SttProvider.groq);

    final gpt = AiModelConfig(
      id: 'g',
      name: 'GPT',
      provider: AiProvider.openai,
      baseUrl: AiProvider.openai.defaultBaseUrl,
      model: 'gpt-5',
      apiKey: 'k',
    );
    final viaModel = SttEngine.resolve(auto, [gpt],
        environment: const {'GROQ_API_KEY': 'g'},
        installedExe: '',
        installedModel: '');
    expect(viaModel!.provider, SttProvider.openai);
    expect(viaModel.apiKey, 'k');

    final local = SttEngine.resolve(
        auto.copyWith(whisperExe: 'w.exe', whisperModel: 'm.bin'), [gpt],
        environment: const {}, installedExe: '', installedModel: '');
    expect(local!.provider, SttProvider.whisperLocal);
  });

  test('Transcrição: remove marcações do Whisper', () {
    expect(VoiceLoop.cleanTranscript(' [BLANK_AUDIO] Oi (risos)  Stephanie '),
        'Oi Stephanie');
  });

  test('WAV gerado tem cabeçalho correto', () {
    final wav = wavFromPcm16(Uint8List(3200), 16000);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    expect(wav.length, 44 + 3200);
  });

  testWidgets('Botões de microfone e conversa por voz', (tester) async {
    // Motor escolhido sem chave: não há como transcrever.
    final app = _offline()..stt = const SttConfig(provider: SttProvider.openai);
    await _pumpApp(tester, app);
    expect(find.byIcon(Icons.mic_off_rounded), findsOneWidget);
    expect(find.byIcon(Icons.voice_over_off_rounded), findsOneWidget);

    // Sem motor de transcrição: avisa e não liga o microfone.
    await tester.tap(find.byIcon(Icons.mic_off_rounded));
    await tester.pump();
    expect(app.voice.listening, isFalse);
    expect(find.textContaining('Reconhecimento de fala'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.voice_over_off_rounded));
    await tester.pump();
    expect(app.voiceConversation, isTrue);
    expect(find.byIcon(Icons.record_voice_over_rounded), findsOneWidget);
    expect(app.toJson()['voiceConversation'], isTrue);
  });

  test('SSH: lê as métricas do Linux', () {
    final out = [
      'HOST:raspberrypi',
      'cpu  100 0 100 800 0 0 0 0 0 0',
      'cpu  150 0 150 900 0 0 0 0 0 0',
      'MemTotal:        3884000 kB',
      'MemAvailable:    1942000 kB',
      'DISK:/dev/root 30000000 12000000 16000000 43% /',
      'TEMP:52500',
      'UP:86400.55',
      'OS:Debian GNU/Linux 12 (bookworm)',
    ].join('\n');
    final m = parseSshMetrics(out);
    expect(m['hostname'], 'raspberrypi');
    expect((m['cpu'] as num).round(), 50);
    expect(m['mem_total'], 3884000 * 1024);
    expect(m['mem_used'], (3884000 - 1942000) * 1024);
    expect(m['disk_used'], 12000000 * 1024);
    expect(m['temp'], 52.5);
    expect(m['uptime'], 86401);
    expect(m['os'], 'Debian GNU/Linux 12 (bookworm)');
  });

  test(
      'Servidor SSH: senha não vai em texto puro e servidores antigos continuam HTTP',
      () {
    final s = ServerConfig(
        id: 'r',
        name: 'Pi',
        sshHost: '192.168.1.50',
        sshUser: 'pi',
        sshPassword: 'segredo123');
    final j = s.toJson(SecretStore.protect);
    expect(j.toString().contains('segredo123'), isFalse);
    expect(
        ServerConfig.fromJson(j, SecretStore.reveal).sshPassword, 'segredo123');
    expect(s.address, 'pi@192.168.1.50');

    final old = ServerConfig.fromJson(
        {'id': 'x', 'name': 'Site', 'url': 'https://a.b'}, SecretStore.reveal);
    expect(old.isSsh, isFalse);
  });

  test('Loja: progresso do download do Ollama', () {
    final p = PullProgress('llama3.2:3b');
    OllamaManager.applyPullLine(p, {'status': 'pulling manifest'});
    expect(p.status, 'Preparando…');
    OllamaManager.applyPullLine(p, {
      'status': 'pulling abc123',
      'digest': 'abc123',
      'total': 2000,
      'completed': 500
    });
    expect(p.fraction, 0.25);
    expect(p.status, 'Baixando…');
    OllamaManager.applyPullLine(p, {'status': 'success'});
    expect(p.done, isTrue);

    final bad = PullProgress('nao-existe');
    OllamaManager.applyPullLine(
        bad, {'error': 'pull model manifest: file does not exist'});
    expect(bad.error, contains('não existe'));
  });

  test('Loja: modelo baixado é conectado, usado e esquecido ao apagar', () {
    final app = _offline();
    app.connectOllamaModel('llama3.2:3b');
    expect(app.activeModel!.model, 'llama3.2:3b');
    app.connectOllamaModel('llama3.2:3b');
    expect(app.models.length, 1);

    app.connectOllamaModel('qwen2.5:7b');
    expect(app.activeModel!.model, 'llama3.2:3b');
    app.useOllamaModel('qwen2.5:7b');
    expect(app.activeModel!.model, 'qwen2.5:7b');

    app.forgetOllamaModel('qwen2.5:7b');
    expect(app.models.map((m) => m.model), ['llama3.2:3b']);
    expect(app.activeModel!.model, 'llama3.2:3b');
  });

  testWidgets('Aba Baixar modelos abre com o catálogo', (tester) async {
    await _pumpApp(tester, _offline());
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Baixar modelos').first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Llama 3.2 3B'), findsOneWidget);
    expect(find.text('Catálogo'.toUpperCase()), findsOneWidget);
  });

  test('Conversa por voz: se a voz falhar, o erro aparece', () async {
    final chat = ChatSession(sender: (m, t, s) async => const AiReply('Olá!'));
    final model = AiModelConfig(
        id: 'm',
        name: 'x',
        provider: AiProvider.ollama,
        baseUrl: 'http://x',
        model: 'y');
    // Piper apontando para arquivos que não existem: a fala falha.
    final voice = VoiceConfig(
        id: 'v',
        name: 'piper',
        provider: VoiceProvider.piper,
        piperExe: 'nao.exe',
        piperModel: 'nao.onnx');
    await chat.send('Oi',
        model: model, assistantName: 'Stephanie', voice: voice);
    expect(chat.messages.last.text, 'Olá!');
    expect(chat.voiceError.value, contains('piper'));
    expect(chat.speaking.value, isFalse);
  });
  test('Vários servidores: escolher, editar mantendo a chave e remover', () {
    final app = _offline();
    ServerConfig srv(String id, String host) =>
        ServerConfig(id: id, name: 'S$id', sshHost: host, sshUser: 'pi');

    app.addServer(srv('1', '10.0.0.1'));
    app.addServer(srv('2', '10.0.0.2'));
    expect(app.selectedServer!.id, '2'); // o recém-adicionado aparece no card
    app.selectServer('1');
    expect(app.selectedServer!.id, '1');
    expect(app.toJson()['selectedServer'], '1');

    app.servers.first.hostKey = 'ssh-ed25519 SHA256:abc';
    // Editou só o nome/senha: mesma máquina, a chave continua valendo.
    app.updateServer(ServerConfig(
        id: '1',
        name: 'Raspberry',
        sshHost: '10.0.0.1',
        sshUser: 'pi',
        sshPassword: 'nova'));
    expect(app.servers.first.name, 'Raspberry');
    expect(app.servers.first.hostKey, 'ssh-ed25519 SHA256:abc');
    // Mudou o endereço: é outra máquina, a chave antiga não vale.
    app.updateServer(ServerConfig(
        id: '1', name: 'Raspberry', sshHost: '10.0.0.9', sshUser: 'pi'));
    expect(app.servers.first.hostKey, isEmpty);

    app.removeServer('1');
    expect(app.selectedServer!.id, '2');
  });

  testWidgets('Card de servidores troca o servidor mostrado pelo menu',
      (tester) async {
    final app = _offline()
      ..addServer(ServerConfig(
          id: 'a', name: 'Raspberry', sshHost: '10.0.0.1', sshUser: 'pi'))
      ..addServer(ServerConfig(
          id: 'b', name: 'VPS Lisboa', sshHost: '10.0.0.2', sshUser: 'root'))
      ..selectServer('a');
    await _pumpApp(tester, app);

    final card = find.byType(ServerCard);
    expect(find.descendant(of: card, matching: find.text('Raspberry')),
        findsOneWidget);
    expect(
        find.descendant(
            of: card, matching: find.text('2 servidores salvos · 0 no ar')),
        findsOneWidget);

    await tester
        .tap(find.descendant(of: card, matching: find.text('Raspberry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(2));
    await tester.tap(find.text('VPS Lisboa').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(app.selectedServer!.id, 'b');
    expect(find.descendant(of: card, matching: find.text('VPS Lisboa')),
        findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('root@10.0.0.2')),
        findsOneWidget);
  });
}
