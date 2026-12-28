// Card Tempo (relógios mundiais, cronômetro e timer) e modo notch (beta).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/ai/subscriptions.dart';
import 'package:stephanie/voice/dictation.dart';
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

  // O modo notch é só do Windows (a janela da ilha é do programa nativo).
  group('Modo notch (ilha)', () {
    // Os pedidos que a ilha faz ao Windows (recorte da janela).
    late List<MethodCall> calls;
    setUp(() {
      calls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('stephanie/desktop'), (c) async {
        calls.add(c);
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('stephanie/desktop'), null));

    Rect lastShape() {
      final a = calls.lastWhere((c) => c.method == 'setIslandShape').arguments as Map;
      return Rect.fromLTWH(
          (a['x'] as num).toDouble(), (a['y'] as num).toDouble(), (a['w'] as num).toDouble(), (a['h'] as num).toDouble());
    }

    Future<void> frames(WidgetTester tester, int ms) async {
      for (var t = 0; t < ms; t += 16) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    Future<AppController> start(WidgetTester tester) async {
      // A janela da ilha tem tamanho fixo: 720×520.
      tester.view.physicalSize = const Size(720, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = _offline()..setNotch(true);
      await tester.pumpWidget(StephanieApp(controller: app));
      await frames(tester, 100);
      return app;
    }

    testWidgets('fechada: ilha pequena no topo, com a hora, e só ela pega o mouse', (tester) async {
      final app = await start(tester);
      expect(find.byType(NotchView), findsOneWidget);
      final now = DateTime.now();
      expect(find.text('${two(now.hour)}:${two(now.minute)}'), findsOneWidget);
      expect(calls.any((c) => c.method == 'setNotch' && (c.arguments as Map)['on'] == true), isTrue);
      // O recorte é a ilha fechada (236 × 34, mais os "ombros"), centrada.
      final r = lastShape();
      expect(r.top, 0);
      expect(r.height, 34);
      expect(r.center.dx, closeTo(360, 0.5));
      expect(r.width, lessThan(270));
      expect(tester.takeException(), isNull);
      app.setNotch(false);
      await frames(tester, 100);
    });

    testWidgets('ditando, a ilha fechada mostra "Ouvindo…" e volta para a hora', (tester) async {
      final app = await start(tester);
      app.dictation.debugState = DictationState.listening;
      await frames(tester, 400);
      expect(find.text('Ouvindo…'), findsOneWidget);
      app.dictation.debugState = DictationState.writing;
      await frames(tester, 100);
      expect(find.text('Escrevendo…'), findsOneWidget);
      app.dictation.debugState = DictationState.idle;
      await frames(tester, 900);
      expect(find.text('Ouvindo…'), findsNothing);
      expect(lastShape().height, 34);
      expect(tester.takeException(), isNull);
      app.setNotch(false);
      await frames(tester, 100);
    });

    testWidgets('o Painel mostra o uso das assinaturas', (tester) async {
      final app = await start(tester);
      for (final t in SubTool.values) {
        app.enableSubscription(t);
      }
      final when = DateTime.now().add(const Duration(hours: 2));
      app.subscriptionUsage.value = {
        SubTool.claude: PlanUsage(fiveHour: PlanWindow(33, when), week: PlanWindow(65, when), at: DateTime.now()),
      };
      app.subscriptionLogin.value = {SubTool.codex: false};
      app.setNotchPage(1);
      app.setNotchExpanded(true);
      await frames(tester, 1500);
      expect(find.text('5 h 33% · 7 d 65%'), findsOneWidget);
      expect(find.text('Entrar com a conta'), findsOneWidget);
      expect(lastShape().height, 362);
      expect(tester.takeException(), isNull);
      app.setNotch(false);
      await frames(tester, 100);
    });

    testWidgets('com o mouse parado em cima ela abre, com mola; sem o mouse, fecha', (tester) async {
      final app = await start(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(700, 400));
      await mouse.moveTo(const Offset(360, 16));
      await frames(tester, 100);
      expect(app.notchExpanded, isFalse); // espiando, ainda não abriu
      await frames(tester, 600);
      expect(app.notchExpanded, isTrue);
      // O recorte cresce antes da ilha (ela nunca é cortada no caminho).
      expect(lastShape().height, greaterThanOrEqualTo(490));
      await frames(tester, 1500);
      expect(find.text('BETA'), findsOneWidget);
      expect(find.text('Fale com a Stephanie...'), findsNothing); // a caixa de texto é a da janela
      expect(lastShape().height, 490);
      expect(tester.takeException(), isNull);

      // O mouse sai (e ninguém está escrevendo): ela fecha.
      await mouse.moveTo(const Offset(700, 510));
      await frames(tester, 1000);
      expect(app.notchExpanded, isFalse);
      await frames(tester, 600);
      expect(lastShape().height, 34);
      await mouse.removePointer();
      app.setNotch(false);
      await frames(tester, 100);
    });

    testWidgets('o X da ilha faz o mesmo que o X da janela', (tester) async {
      final app = await start(tester);
      app.setNotchExpanded(true);
      await frames(tester, 1200);
      // A dica diz o que vai acontecer: ir para a bandeja ou fechar de vez.
      app.features.update((x) => x.closeToTray = true);
      app.setNotchPage(1);
      await frames(tester, 1200);
      expect(find.byTooltip('Fechar (continua na bandeja)'), findsOneWidget);
      // A dica aparece inteira dentro da ilha (que termina em 680).
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byTooltip('Fechar (continua na bandeja)')));
      await frames(tester, 900);
      expect(tester.getRect(find.text('Fechar (continua na bandeja)', findRichText: true)).right, lessThan(676));
      // O mouse fica na ilha: fora dela, ela encolhe sozinha.
      await mouse.moveTo(const Offset(360, 200));
      app.features.update((x) => x.closeToTray = false);
      app.setNotchPage(0);
      await frames(tester, 1200);
      // Fica no canto direito da ilha aberta (640 de largura, centrada em 720).
      expect(tester.getRect(find.byTooltip('Fechar')).right, greaterThan(660));
      await tester.tap(find.byTooltip('Fechar'));
      await frames(tester, 1200);
      expect(calls.where((c) => c.method == 'close').length, 1);
      // Volta como ilha fechada, ainda no modo notch.
      expect(app.notchExpanded, isFalse);
      expect(app.notch, isTrue);
      expect(lastShape().height, 34);
      expect(tester.takeException(), isNull);
      await mouse.removePointer();
      app.setNotch(false);
      await frames(tester, 100);
    });

    testWidgets('páginas: Conversa, Painel e Relógios, pelos ícones e pelo Ctrl+2', (tester) async {
      final app = await start(tester);
      app.worldClocks = ['Asia/Tokyo'];
      app.setNotchExpanded(true);
      await frames(tester, 1200);
      await tester.tap(find.byTooltip('Painel  (Ctrl+2)'));
      await frames(tester, 1200);
      expect(app.notchPage, 1);
      expect(find.text('MEU PC'), findsOneWidget);
      expect(find.text('FOCO'), findsOneWidget);
      expect(find.text('AGENTES'), findsOneWidget);
      expect(find.text('Nenhum agente trabalhando'), findsOneWidget);
      // O timer do Foco é o mesmo do card Tempo.
      await tester.tap(find.text("5'"));
      await frames(tester, 300);
      expect(app.focusTimers.timerLength, const Duration(minutes: 5));
      expect(find.text('05:00'), findsOneWidget);

      await tester.tap(find.byTooltip('Relógios  (Ctrl+3)'));
      await frames(tester, 1200);
      expect(app.notchPage, 2);
      expect(find.text('Tokyo'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await frames(tester, 1200);
      expect(app.notchPage, 0);

      // Esc fecha; o botão de voltar devolve a janela normal.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(tester, 800);
      expect(app.notchExpanded, isFalse);
      app.setNotchExpanded(true);
      await frames(tester, 1200);
      await tester.tap(find.byTooltip('Voltar à janela normal'));
      await frames(tester, 300);
      expect(app.notch, isFalse);
      expect(calls.any((c) => c.method == 'setNotch' && (c.arguments as Map)['on'] == false), isTrue);
      tester.view.physicalSize = const Size(1440, 900);
      await frames(tester, 300);
      expect(find.byType(NotchView), findsNothing);
      app.focusTimers.dispose();
    });

    testWidgets('aviso abre a ilha sozinho, some depois e um clique abre a página dele', (tester) async {
      final app = await start(tester);
      app.showNotchAlert('Timer', 'O tempo do timer acabou.', icon: Icons.timer_outlined, page: 1);
      await frames(tester, 900);
      expect(find.text('O tempo do timer acabou.'), findsOneWidget);
      expect(lastShape().height, 74);
      await frames(tester, 6000);
      expect(find.text('O tempo do timer acabou.'), findsNothing);

      app.showNotchAlert('Agente', 'Terminou.', page: 1);
      await frames(tester, 900);
      await tester.tap(find.text('Terminou.'));
      await frames(tester, 1200);
      expect(app.notchExpanded, isTrue);
      expect(app.notchPage, 1);
      expect(tester.takeException(), isNull);

      // Fora do modo notch, avisos não aparecem.
      app.setNotch(false);
      app.showNotchAlert('x', 'y');
      expect(app.notchAlert.value?.title, isNot('x'));
      tester.view.physicalSize = const Size(1440, 900);
      await frames(tester, 300);
    });
  }, skip: !Platform.isWindows);
}
