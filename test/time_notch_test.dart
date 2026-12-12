// Card Tempo (relógios mundiais, cronômetro e timer) e modo notch (beta).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/cards/time_card.dart';
import 'package:stephanie/features/time_tools.dart';
import 'package:stephanie/main.dart';
import 'package:stephanie/widgets/notch_view.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

void main() {
  group('Relógios mundiais', () {
    test('hora certa em cada fuso, com horário de verão', () {
      final verao = DateTime.utc(2026, 7, 1, 12);
      final inverno = DateTime.utc(2026, 1, 15, 12);
      expect(nowIn('Europe/Lisbon', at: verao)!.hour, 13); // WEST
      expect(nowIn('Europe/Lisbon', at: inverno)!.hour, 12); // WET
      expect(nowIn('America/Sao_Paulo', at: verao)!.hour, 9);
      expect(nowIn('America/New_York', at: verao)!.hour, 8); // EDT
      expect(nowIn('America/New_York', at: inverno)!.hour, 7); // EST
      expect(nowIn('Asia/Tokyo', at: inverno)!.hour, 21);
      expect(nowIn('Nao/Existe'), isNull);
    });

    test('nome da cidade, busca e sugestões', () {
      expect(zoneCity('America/Sao_Paulo'), 'São Paulo');
      expect(zoneCity('America/Argentina/Buenos_Aires'), 'Buenos Aires');
      expect(searchZones(''), kSuggestedZones);
      expect(searchZones('lisb'), contains('Europe/Lisbon'));
      expect(searchZones('tokyo'), contains('Asia/Tokyo'));
      expect(searchZones('xyzxyz'), isEmpty);
    });

    test('diferença de horas é escrita de forma curta', () {
      final at = DateTime.now();
      final local = at.timeZoneOffset;
      final tokyo = nowIn('Asia/Tokyo', at: at)!.timeZoneOffset - local;
      final label = offsetLabel('Asia/Tokyo', at: at);
      if (tokyo == Duration.zero) {
        expect(label, '');
      } else {
        expect(label, startsWith(tokyo.isNegative ? '−' : '+'));
      }
      expect(formatDuration(const Duration(minutes: 25)), '25:00');
      expect(formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '01:02:03');
      expect(formatDuration(const Duration(seconds: 12, milliseconds: 340), tenths: true), '00:12.3');
    });
  });

  group('Cronômetro e timer', () {
    test('cronômetro conta, pausa e zera', () {
      var now = DateTime(2026, 12, 12, 10);
      final t = FocusTimers(clock: () => now);
      t.toggleStopwatch();
      now = now.add(const Duration(seconds: 5));
      expect(t.stopwatch, const Duration(seconds: 5));
      t.toggleStopwatch(); // pausa
      now = now.add(const Duration(seconds: 30));
      expect(t.stopwatch, const Duration(seconds: 5));
      t.resetStopwatch();
      expect(t.stopwatch, Duration.zero);
      t.dispose();
    });

    test('timer avisa quando chega a zero e pode ser pausado', () {
      var now = DateTime(2026, 12, 12, 10);
      var avisos = 0;
      final t = FocusTimers(clock: () => now)..onTimerDone = () => avisos++;
      t.setTimer(const Duration(minutes: 5));
      t.toggleTimer();
      now = now.add(const Duration(minutes: 2));
      expect(t.timerLeft, const Duration(minutes: 3));
      t.toggleTimer(); // pausa
      now = now.add(const Duration(minutes: 10));
      expect(t.timerLeft, const Duration(minutes: 3), reason: 'pausado não anda');
      t.toggleTimer();
      now = now.add(const Duration(minutes: 3));
      t.tick();
      expect(avisos, 1);
      expect(t.timerRunning, isFalse);
      expect(t.timerLeft, Duration.zero);
      t.resetTimer();
      expect(t.timerLeft, const Duration(minutes: 5));
      t.dispose();
    });
  });

  group('Arranjo dos cards', () {
    test('quem já usa ganha o Tempo no lugar de Ações rápidas, uma vez', () async {
      final dir = await Directory.systemTemp.createTemp('time_layout');
      final f = File('${dir.path}/settings.json');
      AppController.settingsFileOverride = f;
      try {
        f.writeAsStringSync(jsonEncode({
          'left': ['status', 'pc', 'server'],
          'right': ['agenda', 'tasks', 'actions'],
          'worldClocks': ['Europe/Lisbon'],
        }));
        final a = AppController()..live = false;
        await a.load();
        a.persist = false; // depois de carregar, nada de gravar sozinho no teste
        expect(a.right, [CardKind.agenda, CardKind.tasks, CardKind.time]);
        expect(a.hidden, contains(CardKind.actions), reason: 'Ações rápidas fica disponível em Configurações > Cards');
        expect(a.worldClocks, ['Europe/Lisbon']);

        // Depois da troca, se a pessoa esconder o Tempo, ele continua escondido.
        a.hideCard(CardKind.time);
        a.showCard(CardKind.actions);
        f.writeAsStringSync(jsonEncode(a.toJson()));
        final b = AppController()..live = false;
        await b.load();
        b.persist = false;
        expect(b.hidden, contains(CardKind.time));
        expect(b.right, contains(CardKind.actions));
      } finally {
        AppController.settingsFileOverride = null;
        dir.deleteSync(recursive: true);
      }
    });

    test('testes nunca gravam no arquivo de configurações de quem usa o app', () async {
      final real = AppController.settingsFile;
      final antes = real.existsSync() ? real.lastModifiedSync() : null;
      final app = AppController()..live = false; // gravação automática ligada
      app.setTheme(app.theme);
      app.addWorldClock('Asia/Tokyo');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(real.existsSync() ? real.lastModifiedSync() : null, antes);
    });

    testWidgets('Cards mudam de tamanho arrastando a alça, e duplo clique iguala', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = _offline();
      await tester.pumpWidget(StephanieApp(controller: app));
      await tester.pump(const Duration(milliseconds: 100));
      double altura(String titulo) => tester
          .getSize(find.ancestor(of: find.text(titulo), matching: find.byType(LayoutBuilder)).first)
          .height;
      final antes = altura('AGENDA DE HOJE');
      final alca = tester.getCenter(find.byTooltip('Arraste para mudar o tamanho (duplo clique iguala)').at(2));
      await tester.dragFrom(alca, const Offset(0, 60));
      await tester.pump(const Duration(milliseconds: 100));
      expect(app.cardWeight(CardKind.agenda), greaterThan(1.0));
      expect(app.cardWeight(CardKind.tasks), lessThan(1.0));
      expect(app.cardWeight(CardKind.agenda) + app.cardWeight(CardKind.tasks), closeTo(2.0, 1e-9));
      expect(altura('AGENDA DE HOJE'), greaterThan(antes));
      // Fica salvo e volta igual.
      final j = app.toJson()['cardSizes'] as Map;
      expect(j['agenda'], greaterThan(1.0));
      // Duplo clique na alça volta a coluna ao tamanho padrão.
      final alca2 = tester.getCenter(find.byTooltip('Arraste para mudar o tamanho (duplo clique iguala)').at(2));
      await tester.tapAt(alca2);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(alca2);
      await tester.pump(const Duration(milliseconds: 400));
      expect(app.cardWeight(CardKind.agenda), 1.0);
      expect(app.cardWeight(CardKind.tasks), 1.0);
      expect(tester.takeException(), isNull);
      app.focusTimers.dispose();
    });

    test('instalação nova já começa com o Tempo', () {
      expect(AppController.defaultRight, contains(CardKind.time));
      expect(AppController.defaultRight, isNot(contains(CardKind.actions)));
    });
  });

  testWidgets('Card Tempo aparece na tela principal com relógio, cronômetro e timer', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = _offline()..addWorldClock('Asia/Tokyo');
    await tester.pumpWidget(StephanieApp(controller: app));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(TimeCard), findsOneWidget);
    expect(find.text('Hora local'), findsOneWidget);
    expect(find.textContaining('Tokyo', findRichText: true), findsOneWidget);
    expect(find.text('Cronômetro'), findsOneWidget);
    expect(find.text('Timer'), findsWidgets);
    expect(tester.takeException(), isNull);
    app.focusTimers.dispose();
  });

  testWidgets('Modo notch: pílula encolhida, cresce e volta para a janela', (tester) async {
    tester.view.physicalSize = const Size(360, 48);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = _offline()..setNotch(true);
    await tester.pumpWidget(StephanieApp(controller: app));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(NotchView), findsOneWidget);
    expect(find.text(app.assistantName), findsOneWidget);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(620, 440);
    app.setNotchExpanded(true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('BETA'), findsOneWidget);
    expect(tester.takeException(), isNull);

    app.setNotch(false);
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(NotchView), findsNothing);
  });
}
