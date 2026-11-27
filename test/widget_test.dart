import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/discovery.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/main.dart';
import 'package:stephanie/services/calendar_ics.dart';
import 'package:stephanie/settings/settings_dialog.dart';
import 'package:stephanie/system/secret_store.dart';
import 'package:stephanie/theme.dart';
import 'package:stephanie/widgets/card_board.dart';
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
}
