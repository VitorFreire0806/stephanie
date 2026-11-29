// Testes de confiança da tela: a logo da Tech Lab no lugar certo e a tela
// principal em todos os idiomas sem nada estourando.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/i18n/i18n.dart';
import 'package:stephanie/main.dart';
import 'package:stephanie/theme.dart';
import 'package:stephanie/widgets/memory_strip.dart';
import 'package:stephanie/widgets/techlab_logo.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

void main() {
  tearDown(() => I18n.set(AppLanguage.ptBR));

  // -------------------------------------------------------------------------
  group('Tela principal', () {
    testWidgets('logo da Tech Lab vem antes da faixa de memória', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(StephanieApp(controller: _offline()));
      await tester.pump(const Duration(milliseconds: 100));
      final logo = tester.getRect(find.byType(TechLabLogo));
      final strip = tester.getRect(find.byType(MemoryStrip));
      expect(logo.right + 28, lessThanOrEqualTo(strip.left), reason: 'espaço entre a logo e a memória');
      expect((logo.center.dy - strip.center.dy).abs(), lessThan(2), reason: 'alinhados na mesma linha');
      // Logo comprida (TECH LAB / DEVELOPMENT), não só o selo TL.
      expect(logo.width / logo.height, greaterThan(3));
    });

    for (final lang in AppLanguage.values) {
      testWidgets('tela principal em ${lang.name} sem nada estourando (1000x680)', (tester) async {
        tester.view.physicalSize = const Size(1000, 680);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final app = _offline()..setLanguage(lang);
        await tester.pumpWidget(StephanieApp(controller: app));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('logo de letra preta no tema claro e de letra branca nos escuros', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (theme, asset) in [
      (StephanieTheme.claro, TechLabLogo.darkText),
      (StephanieTheme.limao, TechLabLogo.lightText),
      (StephanieTheme.vermelho, TechLabLogo.lightText),
      (StephanieTheme.azul, TechLabLogo.lightText),
      (StephanieTheme.personalizado, TechLabLogo.lightText),
    ]) {
      final app = _offline()..setTheme(theme);
      await tester.pumpWidget(StephanieApp(controller: app));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<TechLabLogo>(find.byType(TechLabLogo)).asset, asset, reason: theme.name);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('nome da assistente vem primeiro, com sugestões e volta para a Stephanie', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = _offline();
    await tester.pumpWidget(StephanieApp(controller: app));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    // Primeira seção da aba Geral, acima do idioma.
    expect(tester.getTopLeft(find.text('NOME DA ASSISTENTE')).dy,
        lessThan(tester.getTopLeft(find.text('IDIOMA')).dy));
    // A Stephanie é o padrão: sem cartão de voltar.
    expect(find.text('principal'), findsNothing);
    for (final name in ['Jarvis', 'Ultron', 'Sexta-feira']) {
      expect(find.text(name), findsOneWidget);
    }
    await tester.tap(find.text('Jarvis'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.assistantName, 'Jarvis');
    expect(app.dottedName, 'J.A.R.V.I.S');
    expect(find.text('principal'), findsOneWidget, reason: 'aparece o cartão para voltar');
    await tester.tap(find.text('Stephanie').last);
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.assistantName, 'Stephanie');
    expect(find.text('principal'), findsNothing);
    await tester.tap(find.text('Sexta-feira'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.dottedName, 'S.E.X.T.A.F.E.I.R.A', reason: 'hífen não vira ponto');
    expect(tester.takeException(), isNull);
  });
}
