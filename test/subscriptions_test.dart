import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/discovery.dart';
import 'package:stephanie/ai/subscriptions.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/settings/settings_dialog.dart';
import 'package:stephanie/widgets/subscription_chooser.dart';
import 'package:stephanie/widgets/subscription_rings.dart';

void main() {
  group('Assinaturas pelos programas oficiais', () {
    test('cada programa roda só para responder, com a pergunta pela entrada padrão', () {
      final claude = subscriptionArgs(SubTool.claude);
      expect(claude.take(3), ['-p', '--output-format', 'json']);
      expect(claude[claude.indexOf('--tools') + 1], '');
      expect(claude[claude.indexOf('--setting-sources') + 1], '');
      expect(claude, containsAll(['--strict-mcp-config', '--no-session-persistence']));

      final codex = subscriptionArgs(SubTool.codex);
      expect(codex.first, 'exec');
      expect(codex[codex.indexOf('--sandbox') + 1], 'read-only');
      expect(codex, containsAll(['--ephemeral', '--ignore-user-config', 'shell_tool']));
      expect(codex.last, '-');

      final gemini = subscriptionArgs(SubTool.gemini);
      expect(gemini[gemini.indexOf('--approval-mode') + 1], 'plan');
      expect(gemini[gemini.indexOf('--extensions') + 1], 'none');

      final copilot = subscriptionArgs(SubTool.copilot);
      expect(copilot[copilot.indexOf('--available-tools') + 1], 'view');

      expect(subscriptionArgs(SubTool.gemini, model: 'gemini-x'), containsAllInOrder(['--model', 'gemini-x']));
      expect(subscriptionArgs(SubTool.claude), isNot(contains('--model')));
    });

    test('a pergunta leva as instruções, a conversa e por último a pergunta', () {
      final p = subscriptionPrompt('Seja breve.', [
        ('user', 'Oi'),
        ('assistant', 'Olá!'),
        ('user', 'Que horas são?'),
      ]);
      expect(p, startsWith('<instructions>\nSeja breve.\n</instructions>'));
      expect(p, contains('User: Oi\nAssistant: Olá!'));
      expect(p.trim(), endsWith('Que horas são?'));
      expect(subscriptionPrompt(null, [('user', 'Só isto')]), 'Só isto');
    });

    test('lê a resposta de cada formato', () {
      expect(parseSubscriptionReply(SubTool.claude, '{"type":"result","result":"Olá!","is_error":false}', '', true),
          'Olá!');
      expect(parseSubscriptionReply(SubTool.gemini, 'aviso\n{"response":"Oi do Gemini"}', '', true), 'Oi do Gemini');
      const codex = '{"type":"thread.started"}\n'
          '{"type":"item.completed","item":{"type":"reasoning","text":"pensando"}}\n'
          '{"type":"item.completed","item":{"type":"agent_message","text":"Resposta do Codex"}}\n'
          '{"type":"turn.completed"}';
      expect(parseSubscriptionReply(SubTool.codex, codex, '', true), 'Resposta do Codex');
      expect(parseSubscriptionReply(SubTool.copilot, '  Oi do Copilot\n', '', true), 'Oi do Copilot');
    });

    test('sem login, diz o comando para entrar; outro erro diz o motivo', () {
      expect(
          () => parseSubscriptionReply(SubTool.codex, '', 'Error: not authenticated, please login', false),
          throwsA(isA<SubscriptionFailure>()
              .having((e) => e.message, 'message', contains('"codex login"'))));
      expect(
          () => parseSubscriptionReply(
              SubTool.claude, '{"is_error":true,"result":"Limite do plano atingido"}', '', false),
          throwsA(isA<SubscriptionFailure>()
              .having((e) => e.message, 'message', 'Claude Code: Limite do plano atingido')));
    });

    test('uso do plano do Codex: 5 horas e semana pela duração da janela', () {
      final u = parseCodexLimits({
        'rateLimits': {
          'planType': 'plus',
          'primary': {'usedPercent': 42.4, 'windowDurationMins': 300, 'resetsAt': 1800000000},
          'secondary': {'usedPercent': 130, 'windowDurationMins': 10080, 'resetsAt': 1800500000},
        }
      })!;
      expect(u.planType, 'plus');
      expect(u.fiveHour!.usedPct, closeTo(42.4, 0.01));
      expect(u.fiveHour!.resetsAt, DateTime.fromMillisecondsSinceEpoch(1800000000 * 1000));
      expect(u.week!.usedPct, 100);
      expect(parseCodexLimits({'rateLimits': {}}), isNull);
      expect(parseCodexLimits('nada'), isNull);
    });

    test('a conversa passa pelo programa de verdade (um programa falso aqui)', () async {
      final dir = await Directory.systemTemp.createTemp('stephanie_sub_');
      AppController.settingsFileOverride = File('${dir.path}${Platform.pathSeparator}settings.json');
      final fake = Platform.isWindows
          ? File('${dir.path}\\claude.cmd')
          : File('${dir.path}/claude');
      if (Platform.isWindows) {
        await fake.writeAsString('@more > nul\r\n@echo {"result":"Resposta pela assinatura","is_error":false}\r\n');
      } else {
        await fake.writeAsString('#!/bin/sh\ncat > /dev/null\necho \'{"result":"Resposta pela assinatura","is_error":false}\'\n');
        await Process.run('chmod', ['+x', fake.path]);
      }
      ToolFinder.override = (t) => t == SubTool.claude ? FoundTool(fake.path) : null;
      addTearDown(() async {
        ToolFinder.override = null;
        AppController.settingsFileOverride = null;
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });

      final client = AiClient(AiModelConfig(
          id: 'x', name: 'Claude (assinatura)', provider: AiProvider.subscription, baseUrl: '', model: 'claude'));
      final reply = await client.chat([const ChatTurn('user', 'Oi')], system: 'Seja breve.');
      expect(reply.text, 'Resposta pela assinatura');
      expect(reply.servedBy, 'Claude Code');

      final missing = AiClient(AiModelConfig(
          id: 'y', name: 'Gemini (assinatura)', provider: AiProvider.subscription, baseUrl: '', model: 'gemini'));
      expect(() => missing.chat([const ChatTurn('user', 'Oi')]), throwsA(predicate((e) => '$e'.contains('npm install -g @google/gemini-cli'))));
    });

    test('a assinatura não pede chave e não aparece em "Adicionar modelo"', () {
      expect(AiProvider.subscription.needsKey, isFalse);
      expect(AiProvider.subscription.isLocal, isFalse);
    });

    testWidgets('Configurações > Modelos de IA: ligar a assinatura instalada e ver como instalar a outra',
        (tester) async {
      ToolFinder.override = (t) => t == SubTool.claude ? const FoundTool('C:/x/claude.exe') : null;
      subscriptionInstallOverride = (t, status) async => 'sem internet';
      addTearDown(() {
        ToolFinder.override = null;
        subscriptionInstallOverride = null;
      });
      final app = AppController()
        ..persist = false
        ..live = false;
      tester.view.physicalSize = const Size(1400, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: AppScope(
              controller: app,
              child: const Scaffold(body: SettingsDialog(initialTab: SettingsTab.modelos)))));
      await tester.pump(const Duration(milliseconds: 300));
      final claudeRow = find.text('Claude Pro / Max · Claude Code');
      await tester.scrollUntilVisible(claudeRow, 150, scrollable: find.byType(Scrollable).last);
      await tester.pump();
      expect(find.text('SUAS ASSINATURAS'), findsOneWidget);
      expect(find.text('Instalado'), findsOneWidget);
      expect(find.text('Não instalado'), findsNWidgets(3));

      Finder switchOf(String row) => find.descendant(
          of: find.ancestor(of: find.text(row), matching: find.byType(Row)).first,
          matching: find.byType(Switch));
      await tester.tap(switchOf('Claude Pro / Max · Claude Code'));
      await tester.pump();
      expect(app.models.where((m) => m.provider == AiProvider.subscription).map((m) => m.model), ['claude']);

      await tester.tap(switchOf('Google / Gemini · Gemini CLI')); // não está instalado: tenta instalar sozinho
      await tester.pump();
      await tester.pump();
      expect(find.text('Não deu para instalar sozinho: sem internet'), findsOneWidget);
      expect(find.text('npm install -g @google/gemini-cli'), findsOneWidget);
      expect(app.models.where((m) => m.model == 'gemini'), isEmpty);

      await tester.tap(switchOf('Claude Pro / Max · Claude Code')); // desliga
      await tester.pump();
      expect(app.models.where((m) => m.provider == AiProvider.subscription), isEmpty);
      expect(tester.takeException(), isNull);
    });

    test('instalado já entra ligado; desligado não volta sozinho', () {
      ToolFinder.override = (t) => t == SubTool.codex ? const FoundTool('C:/x/codex.cmd') : null;
      addTearDown(() => ToolFinder.override = null);
      final app = AppController()
        ..persist = false
        ..live = false;
      final found = discoverSubscriptions();
      expect(found.map((d) => d.sourceId), ['sub:codex']);
      expect(app.applyDiscovery(found), ['ChatGPT (assinatura)']);
      expect(app.subscriptionTools, [SubTool.codex]);
      expect(app.activeModel!.provider, AiProvider.subscription);
      app.disableSubscription(SubTool.codex);
      expect(app.subscriptionTools, isEmpty);
      expect(app.applyDiscovery(discoverSubscriptions()), isEmpty);
      app.enableSubscription(SubTool.codex);
      expect(app.subscriptionTools, [SubTool.codex]);
    });

    testWidgets('um clique instala, liga e abre o login', (tester) async {
      var installed = false;
      final signIns = <SubTool>[];
      ToolFinder.override = (t) => t == SubTool.gemini && installed ? const FoundTool('C:/x/gemini.cmd') : null;
      subscriptionInstallOverride = (t, status) async {
        status('Instalando o Gemini CLI…');
        installed = true;
        return null;
      };
      subscriptionSignInOverride = (t) async {
        signIns.add(t);
        return true;
      };
      addTearDown(() {
        ToolFinder.override = null;
        subscriptionInstallOverride = null;
        subscriptionSignInOverride = null;
      });
      final app = AppController()
        ..persist = false
        ..live = false;
      tester.view.physicalSize = const Size(1400, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: AppScope(
              controller: app, child: const Scaffold(body: SettingsDialog(initialTab: SettingsTab.modelos)))));
      await tester.pump(const Duration(milliseconds: 300));
      final row = find.text('Google / Gemini · Gemini CLI');
      await tester.scrollUntilVisible(row, 150, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.descendant(
          of: find.ancestor(of: row, matching: find.byType(Row)).first, matching: find.byType(Switch)));
      await tester.pump();
      await tester.pump();
      expect(app.subscriptionTools, [SubTool.gemini]);
      expect(signIns, [SubTool.gemini]);
      expect(find.text('Entre com a sua conta na janela que abriu. Depois é só conversar.'), findsOneWidget);
      expect(find.text('Entrar com a conta'), findsOneWidget);
    });

    testWidgets('anéis de uso no topo: sigla sem dado, porcentagem com dado', (tester) async {
      final app = AppController()
        ..persist = false
        ..live = false;
      app.enableSubscription(SubTool.claude);
      app.enableSubscription(SubTool.codex);
      await tester.pumpWidget(MaterialApp(
          home: AppScope(controller: app, child: const Scaffold(body: Center(child: SubscriptionRings())))));
      expect(find.text('CL'), findsOneWidget);
      expect(find.text('GPT'), findsOneWidget);
      app.subscriptionUsage.value = {
        SubTool.codex: PlanUsage(
            fiveHour: PlanWindow(42, DateTime.now().add(const Duration(hours: 2))),
            week: PlanWindow(70, DateTime.now().add(const Duration(days: 3))),
            at: DateTime.now()),
      };
      await tester.pump();
      expect(find.text('42'), findsOneWidget);
      expect(find.text('GPT'), findsNothing);
      expect(find.byType(UsageRing), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    });

    Map<String, dynamic> fakeInstaller() {
      final have = <SubTool>{SubTool.claude};
      final asked = <SubTool>[];
      ToolFinder.override = (t) => have.contains(t) ? FoundTool('C:/x/${t.name}.cmd') : null;
      subscriptionInstallOverride = (t, status) async {
        asked.add(t);
        if (t == SubTool.copilot) return 'sem internet';
        have.add(t);
        return null;
      };
      addTearDown(() {
        ToolFinder.override = null;
        subscriptionInstallOverride = null;
      });
      return {'asked': asked};
    }

    test('instala só o que a pessoa escolheu e diz o que falhou', () async {
      final asked = fakeInstaller()['asked'] as List<SubTool>;
      final app = AppController()
        ..persist = false
        ..live = false;
      final failed = await app.installSubscriptions([SubTool.claude, SubTool.codex, SubTool.copilot]);
      expect(asked, [SubTool.codex, SubTool.copilot]); // o Claude já estava instalado
      expect(failed, {SubTool.copilot: 'sem internet'});
      expect(app.subscriptionTools, [SubTool.claude, SubTool.codex]);
      expect(app.subscriptionInstalling.value, isEmpty);
    });

    testWidgets('primeiros passos: nada é instalado sem o clique, e o Gemini vem desmarcado', (tester) async {
      final asked = fakeInstaller()['asked'] as List<SubTool>;
      final app = AppController()
        ..persist = false
        ..live = false;
      await tester.pumpWidget(MaterialApp(
          home: AppScope(
              controller: app,
              child: const Scaffold(body: SingleChildScrollView(child: SubscriptionChooser())))));
      await tester.pump();
      expect(asked, isEmpty);
      final boxes = tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile)).toList();
      expect([for (final b in boxes) b.value], [true, true, false, true]);
      expect(boxes.first.onChanged, isNull); // já instalado
      await tester.tap(find.text('Instalar'));
      await tester.pumpAndSettle();
      expect(asked, [SubTool.codex, SubTool.copilot]);
      expect(find.textContaining('sem internet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('anel sem login mostra "!" e o clique abre o login', (tester) async {
      final signIns = <SubTool>[];
      subscriptionLoginOverride = (t) async => t == SubTool.codex ? false : null;
      subscriptionSignInOverride = (t) async {
        signIns.add(t);
        return true;
      };
      addTearDown(() {
        subscriptionLoginOverride = null;
        subscriptionSignInOverride = null;
      });
      final app = AppController()
        ..persist = false
        ..live = false;
      app.enableSubscription(SubTool.codex);
      await app.refreshSubscriptionUsage();
      expect(app.subscriptionLogin.value[SubTool.codex], isFalse);
      await tester.pumpWidget(MaterialApp(
          home: AppScope(controller: app, child: const Scaffold(body: Center(child: SubscriptionRings())))));
      expect(find.text('!'), findsOneWidget);
      await tester.tap(find.byType(UsageRing));
      await tester.pump();
      expect(signIns, [SubTool.codex]);
      await tester.pumpWidget(const SizedBox());
    });

    test('lê o "/usage" do Claude Code', () {
      final now = DateTime(2026, 12, 15, 23, 0);
      final u = parseClaudeUsage(
          'You are currently using your subscription\n\n'
          'Current session: 30% used · 1h 16m of 5h · resets Dec 16, 3am (Europe/London)\n'
          'Current week (all models): 64% used · day 4 of 7 · resets Dec 19, 10am (Europe/London)\n'
          'Current week (Fable): 43% used · resets Dec 19, 10am (Europe/London)\n',
          now: now)!;
      expect(u.fiveHour!.usedPct, 30);
      expect(u.fiveHour!.resetsAt, DateTime(2026, 12, 16, 3));
      expect(u.week!.usedPct, 64);
      expect(u.week!.resetsAt, DateTime(2026, 12, 19, 10));
      expect(parseClaudeUsage('nada aqui'), isNull);
      final late = parseClaudeUsage('Current session: 5% used · resets 1:30pm', now: DateTime(2026, 12, 15, 14))!;
      expect(late.fiveHour!.resetsAt, DateTime(2026, 12, 16, 13, 30));
    });

    test('Codex no plano grátis: janela de 30 dias vira "mês"', () {
      final u = parseCodexLimits({
        'rateLimits': {
          'primary': {'usedPercent': 0, 'windowDurationMins': 43200, 'resetsAt': 1799968376},
          'secondary': null,
          'planType': 'free',
        }
      })!;
      expect(u.fiveHour, isNull);
      expect(u.week!.days, 30);
      expect(u.planType, 'free');
    });

    test('Gemini CLI recusado pelo Google: mensagem clara', () {
      expect(
          () => parseSubscriptionReply(SubTool.gemini, '',
              'An unexpected critical error occurred: This client is no longer supported for Gemini Code Assist for individuals.', false),
          throwsA(isA<SubscriptionFailure>().having((e) => e.message, 'message', geminiDiscontinued)));
    });
  });
}
