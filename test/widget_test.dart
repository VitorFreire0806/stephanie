import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stephanie/actions/budget.dart';
import 'package:stephanie/actions/video.dart';
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/ai/discovery.dart';
import 'package:stephanie/ai/ollama_manager.dart';
import 'package:stephanie/ai/tools.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/features/features.dart';
import 'package:stephanie/cards/cards.dart';
import 'package:stephanie/knowledge/knowledge_base.dart';
import 'package:stephanie/main.dart';
import 'package:stephanie/services/calendar_ics.dart';
import 'package:stephanie/services/alerts.dart';
import 'package:stephanie/services/server_probe.dart';
import 'package:stephanie/settings/settings_dialog.dart';
import 'package:stephanie/system/secret_store.dart';
import 'package:stephanie/theme.dart';
import 'package:stephanie/voice/clap_detector.dart';
import 'package:stephanie/voice/mic_recorder.dart';
import 'package:stephanie/voice/speech_to_text.dart';
import 'package:stephanie/voice/voice_loop.dart';
import 'package:stephanie/voice/voices.dart';
import 'package:stephanie/voice/wake_listener.dart';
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
    expect(app.hidden.first, CardKind.actions);
    // Os cards novos (sites, clientes, e-mail) começam escondidos.
    expect(app.hidden, contains(CardKind.sites));

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SettingsDialog), findsOneWidget);
    // O menu lateral rola: são muitas abas.
    await tester.scrollUntilVisible(find.text('Cards'), 120,
        scrollable: find
            .descendant(
                of: find.byType(SettingsDialog), matching: find.byType(Scrollable))
            .first);
    await tester.tap(find.text('Cards').last);
    await tester.pump(const Duration(milliseconds: 400));
    final before = app.hidden.length;
    await tester.tap(find.text('Mostrar').first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.hidden.length, before - 1);
    expect(app.hidden, isNot(contains(CardKind.actions)));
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

  testWidgets('Todas as abas de Configurações abrem sem erro, com dados', (tester) async {
    final app = _offline();
    // Dados em todas as abas novas, para desenhar listas de verdade.
    final f = app.features;
    f.memory.remember('O Raspberry fica na loja.');
    f.sites.add(SiteConfig(id: 's1', name: 'Ciontek', url: 'https://ciontek.pt'));
    f.siteMonitor.setStatus('s1', SiteStatus(checked: DateTime.now(), online: true, statusCode: 200, latencyMs: 120,
        sslExpires: DateTime.now().add(const Duration(days: 40)), domainExpires: DateTime.now().add(const Duration(days: 300))));
    f.emailAccounts.add(EmailAccount(id: 'e', name: 'Tech Lab', host: 'imap.gmail.com', user: 'contato@exemplo.com', password: 'x'));
    f.clients.save(ClientInfo(id: 'c', name: 'Padaria Sol', email: 'sol@exemplo.com', taxId: '123456789'));
    f.routines.add(Routine(id: 'r', name: 'Backup da noite', action: RoutineAction.briefing, hour: 3, minute: 0));
    f.actionLog.add(ActionEntry(time: DateTime.now(), kind: 'backup', target: 'Raspberry', command: '/home/pi/backup.sh', ok: true, exitCode: 0, output: 'ok'));
    await f.agenda.add(LocalEvent(id: 'ev', title: 'Reunião', start: DateTime.now().add(const Duration(days: 1))));
    await _pumpApp(tester, app);
    // Os cards novos também desenham.
    for (final k in [CardKind.sites, CardKind.clients, CardKind.email]) {
      app.showCard(k);
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    final menu = find
        .descendant(of: find.byType(SettingsDialog), matching: find.byType(Scrollable))
        .first;
    for (final label in ['Geral', 'Vozes', 'Agendas', 'Sites', 'E-mail', 'Clientes', 'Conhecimento',
        'Memória', 'Rotinas', 'Registro de ações', 'Cards', 'Versão']) {
      final item = find.descendant(of: menu, matching: find.text(label));
      await tester.scrollUntilVisible(item, 80, scrollable: menu);
      await tester.tap(item);
      await tester.pump(const Duration(milliseconds: 300));
      final ex = tester.takeException();
      if (ex != null) debugPrint('ERRO NA ABA $label: ${(ex as FlutterError).diagnostics.map((d) => d.toString()).join(' / ')}');
      expect(ex, isNull, reason: 'aba $label');
      if (label == 'Rotinas') {
        expect(find.text('Backup da noite · 03:00, todos os dias'), findsOneWidget);
      }
      if (label == 'Registro de ações') {
        expect(find.textContaining('/home/pi/backup.sh'), findsOneWidget);
      }
    }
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
  test('Ferramentas: tarefas, servidores e aprovação de comando', () async {
    final app = _offline();
    final tools = {for (final t in buildTools(app)) t.name: t};
    expect(
        tools.keys,
        containsAll([
          'ler_computador',
          'ler_servidor',
          'executar_no_servidor',
          'adicionar_tarefa',
          'listar_tarefas',
          'concluir_tarefa',
          'ler_agenda'
        ]));

    await tools['adicionar_tarefa']!.run({'texto': 'Ligar para a Ciontek'});
    expect(app.tasks.single.text, 'Ligar para a Ciontek');
    expect(await tools['listar_tarefas']!.run({}),
        contains('[pendente] Ligar para a Ciontek'));
    await tools['concluir_tarefa']!.run({'trecho': 'ciontek'});
    expect(app.tasks.single.done, isTrue);

    expect(
        await tools['listar_servidores']!.run({}), contains('Nenhum servidor'));
    expect(await tools['ler_agenda']!.run({}), contains('Nenhuma agenda'));

    // Só o comando no servidor pede aprovação.
    final needsApproval = [
      for (final t in tools.values)
        if (t.confirm != null) t.name
    ];
    // Só o que muda algo fora do app pede aprovação.
    expect(needsApproval,
        unorderedEquals(['executar_no_servidor', 'apagar_compromisso', 'criar_rotina', 'salvar_arquivo_projeto']));
    app.addServer(ServerConfig(
        id: 'p', name: 'Raspberry', sshHost: '10.0.0.5', sshUser: 'pi'));
    expect(
        tools['executar_no_servidor']!
            .confirm!({'servidor': 'rasp', 'comando': 'uptime'}),
        contains('Raspberry'));
  });

  test('Texto ao vivo esconde o raciocínio ainda aberto', () {
    expect(ChatSession.liveText('<think>pensando… '), '');
    expect(ChatSession.liveText('<think>a</think>Olá, tudo'), 'Olá, tudo');
  });

  test('Alertas: servidor cai, volta e disco cheio (sem repetir)', () {
    final app = _offline();
    final got = <String>[];
    app.alertCenter.onAlert = (a) => got.add(a.title);
    app.addServer(ServerConfig(
        id: 'r', name: 'Raspberry', sshHost: '10.0.0.5', sshUser: 'pi'));
    final s = app.servers.single;

    app.serverMonitor.record(s.id, const ServerStatus(online: true));
    app.alertCenter.checkServers();
    app.serverMonitor
        .record(s.id, const ServerStatus(online: false, error: 'sem resposta'));
    app.alertCenter.checkServers();
    app.serverMonitor.record(
        s.id,
        const ServerStatus(
            online: true, metrics: {'disk_used': 95, 'disk_total': 100}));
    app.alertCenter.checkServers();
    app.alertCenter.checkServers(); // disco cheio de novo: não repete

    expect(got, [
      'Raspberry caiu',
      'Raspberry voltou',
      'Disco quase cheio em Raspberry'
    ]);
    expect(app.alertCenter.unread, 3);

    app.setAlertsEnabled(false);
    app.alertCenter.fire('x', 'Teste', 'detalhe', AlertLevel.info);
    expect(got.length, 3);
  });

  test('Ações: dinheiro, divisão do roteiro e junção de áudios', () {
    expect(money(2528.8, '€'), '€ 2.528,80');
    expect(money(89.9, r'R$'), r'R$ 89,90');
    expect(money(1234567, 'US\$'), 'US\$ 1.234.567,00');

    final parts =
        splitForSpeech('Primeira frase. Segunda frase! Terceira?', max: 20);
    expect(parts.length, greaterThan(1));
    expect(parts.join(' '), 'Primeira frase. Segunda frase! Terceira?');

    final a = wavFromPcm16(Uint8List(100), 16000),
        b = wavFromPcm16(Uint8List(60), 16000);
    final joined = concatWav([a, b]);
    expect(joined.length, 44 + 160);
    expect(String.fromCharCodes(joined.sublist(0, 4)), 'RIFF');
  });
  group('Palmas e estalos', () {
    final rnd = math.Random(7);
    // Gera áudio de 16 kHz: silêncio com ruído leve e eventos curtos.
    Int16List audio(int ms, List<(int, String)> events) {
      final n = 16 * ms;
      final out = Float64List(n);
      for (var i = 0; i < n; i++) {
        out[i] = (rnd.nextDouble() * 2 - 1) * 60;
      }
      for (final (at, kind) in events) {
        final start = 16 * at;
        final len = kind == 'fala' ? 16 * 400 : 16 * 30;
        var lp = 0.0;
        for (var i = 0; i < len && start + i < n; i++) {
          final decay = kind == 'fala' ? 1.0 : math.exp(-i / (16 * 8));
          final white = rnd.nextDouble() * 2 - 1;
          double v;
          if (kind == 'estalo') {
            v = (i.isEven ? 1 : -1) * white.abs(); // energia nos agudos
          } else if (kind == 'palma') {
            lp = lp * 0.85 + white * 0.15; // ruído mais grave
            v = lp * 4;
          } else {
            v = math
                .sin(i * 2 * math.pi * 220 / 16000); // tom contínuo, como voz
          }
          out[start + i] += v * 14000 * decay;
        }
      }
      return Int16List.fromList(
          [for (final v in out) v.clamp(-32767, 32767).round()]);
    }

    List<TransientKind> run(Int16List a, ClapDetector d) {
      final got = <TransientKind>[];
      d.onDouble = got.add;
      for (var i = 0; i < a.length; i += 1600) {
        d.feed(Int16List.sublistView(a, i, math.min(i + 1600, a.length)));
      }
      return got;
    }

    test('duas palmas acordam', () {
      final events = <TransientEvent>[];
      final d = ClapDetector(onEvent: events.add);
      expect(run(audio(2000, [(500, 'palma'), (900, 'palma')]), d),
          [TransientKind.clap]);
      expect(events.map((e) => e.kind), everyElement(TransientKind.clap));
    });

    test('dois estalos acordam', () {
      final d = ClapDetector();
      expect(run(audio(2000, [(500, 'estalo'), (850, 'estalo')]), d),
          [TransientKind.snap]);
    });

    test('uma palma só, ou palmas muito separadas, não acordam', () {
      expect(run(audio(2000, [(500, 'palma')]), ClapDetector()), isEmpty);
      expect(
          run(audio(3000, [(300, 'palma'), (2200, 'palma')]), ClapDetector()),
          isEmpty);
    });

    test('som longo (fala) não conta', () {
      expect(run(audio(2500, [(300, 'fala'), (1200, 'fala')]), ClapDetector()),
          isEmpty);
    });

    test('respeita o tipo escolhido', () {
      final d = ClapDetector(acceptClaps: false);
      expect(run(audio(2000, [(500, 'palma'), (900, 'palma')]), d), isEmpty);
    });
  });

  test('Palavra de ativação: reconhece o nome e separa o pedido', () {
    String? w(String t) => WakeListener.afterWakeWord(t, 'Stephanie');
    expect(w('Ei Stephanie.'), '');
    expect(w('Ei, Stefani, como está o servidor?'), 'como está o servidor?');
    expect(w('Estefany que horas são'), 'que horas são');
    expect(w('Ok Stephanie'), '');
    expect(w('Falei com a Stephanie ontem'), isNull);
    expect(w('Bom dia a todos'), isNull);
    expect(WakeListener.afterWakeWord('Ei Ana, bom dia', 'Ana'), 'bom dia');

    final chime = WakeListener.chimeWav();
    expect(String.fromCharCodes(chime.sublist(0, 4)), 'RIFF');
    expect(chime.length, greaterThan(44 + 16000 * 2 * 0.2));
  });
  test('Conhecimento: busca acha o trecho certo e lê .docx', () async {
    final kb = KnowledgeBase()
      ..addText(
          'precos.md',
          'Tabela de preços da Tech Lab.\nSite institucional: a partir de 1.450 euros.\n'
              'Loja online: a partir de 3.900 euros.')
      ..addText('suporte.txt',
          'O suporte técnico atende de segunda a sexta, das 9h às 18h.');
    final hits = kb.search('Quanto custa um site institucional?');
    expect(hits.first.chunk.file, 'precos.md');
    expect(kb.search('horário do suporte').first.chunk.file, 'suporte.txt');
    expect(kb.search('xyzabc'), isEmpty);

    // Um .docx de verdade (zip com word/document.xml).
    final dir = await Directory.systemTemp.createTemp('kb_test');
    final xml =
        '<w:document><w:body><w:p><w:r><w:t>Manual de deploy: rodar o script publicar.sh</w:t>'
        '</w:r></w:p></w:body></w:document>';
    final zip = ZipEncoder().encode(
        Archive()..addFile(ArchiveFile.string('word/document.xml', xml)));
    File('${dir.path}${Platform.pathSeparator}manual.docx')
        .writeAsBytesSync(zip);
    final real = KnowledgeBase()..folders = [dir.path];
    await real.rebuild();
    expect(real.files, 1);
    expect(real.search('como fazer deploy').first.chunk.text,
        contains('publicar.sh'));
    dir.deleteSync(recursive: true);
  });

  test('Conhecimento entra no contexto da conversa e vira ferramenta',
      () async {
    final app = _offline();
    app.knowledge
      ..folders = ['x']
      ..addText('precos.md',
          'Site institucional: a partir de 1.450 euros. Manutenção mensal: 89 euros.');
    final ctx = await app.knowledgeContext('preço do site institucional');
    expect(ctx, contains('1.450'));
    expect(ctx, contains('precos.md'));
    expect(app.knowledgeTools().single.name, 'buscar_documentos');
    expect(app.extraTools().map((t) => t.name), contains('buscar_documentos'));
    expect(await app.knowledgeContext('previsão do tempo amanhã'), isNull);
  });

  test('Vozes repetidas não se acumulam', () {
    final app = _offline();
    VoiceConfig maria(String id) => VoiceConfig(
        id: id,
        name: 'Maria',
        provider: VoiceProvider.system,
        voice: 'Microsoft Maria Desktop');
    app.addVoice(maria('a'));
    app.addVoice(maria('b'));
    expect(app.voices.length, 1);

    // Cópias antigas (de antes da correção) são juntadas, mantendo a ativa.
    app.voices = [maria('x'), maria('y'), maria('z')];
    app.activeVoiceId = 'y';
    app.dedupeVoices();
    expect(app.voices.map((v) => v.id), ['y']);
  });
}
