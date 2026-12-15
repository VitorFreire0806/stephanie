// Atualização dentro do app: o vigia que procura versão nova, o selo
// "Atualização" ao lado do nome e a escolha do intervalo.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/main.dart';
import 'package:stephanie/services/updates.dart';
import 'package:stephanie/widgets/update_badge.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

const _nova = UpdateInfo(latest: '99.0.0', url: 'https://example.com/v99', downloadUrl: 'https://example.com/z.zip');

void main() {
  test('Vigia: acha versão nova, some quando está em dia e ignora falha de rede', () async {
    var resposta = _nova;
    final w = UpdateWatcher(minutes: () => 60, check: () async => resposta);
    expect((await w.checkNow()).hasUpdate, isTrue);
    expect(w.available.value?.latest, '99.0.0');
    expect(w.lastChecked.value, isNotNull);

    resposta = const UpdateInfo(error: 'Sem conexão com o GitHub.');
    await w.checkNow();
    expect(w.available.value?.latest, '99.0.0', reason: 'sem internet não apaga o aviso');

    resposta = const UpdateInfo(latest: kAppVersion);
    await w.checkNow();
    expect(w.available.value, isNull, reason: 'já está na versão mais nova');
    w.dispose();
  });

  test('Vigia: verifica sozinho no intervalo escolhido, e "Nunca" não verifica', () async {
    var chamadas = 0;
    final w = UpdateWatcher(minutes: () => 15, check: () async {
      chamadas++;
      return _nova;
    });
    w.start(firstDelay: const Duration(milliseconds: 10));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(chamadas, 1, reason: 'primeira verificação logo depois de abrir');
    w.stop();

    var nunca = 0;
    final off = UpdateWatcher(minutes: () => 0, check: () async {
      nunca++;
      return _nova;
    });
    off.start(firstDelay: Duration.zero);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(nunca, 0);
    w.dispose();
    off.dispose();
  });

  test('Abre no modo notch por padrão; desligado fica salvo', () async {
    final dir = await Directory.systemTemp.createTemp('notch_settings');
    final f = File('${dir.path}/settings.json');
    try {
      final app = _offline();
      expect(app.startInNotch, isTrue);
      f.writeAsStringSync(jsonEncode({}));
      AppController.settingsFileOverride = f;
      final fresh = AppController()..live = false;
      await fresh.load();
      expect(fresh.startInNotch, isTrue); // quem já usava também passa a abrir no notch
      app.setStartInNotch(false);
      f.writeAsStringSync(jsonEncode(app.toJson()));
      final again = AppController()..live = false;
      await again.load();
      expect(again.startInNotch, isFalse);
    } finally {
      AppController.settingsFileOverride = null;
      dir.deleteSync(recursive: true);
    }
  });

  test('Intervalo de verificação é salvo nas configurações', () async {
    final dir = await Directory.systemTemp.createTemp('upd_settings');
    final f = File('${dir.path}/settings.json');
    try {
      final app = _offline()..setUpdateCheckMinutes(15);
      expect(app.toJson()['updateCheckMinutes'], 15);
      f.writeAsStringSync(jsonEncode(app.toJson()));
      AppController.settingsFileOverride = f;
      final again = AppController()..live = false;
      await again.load();
      expect(again.updateCheckMinutes, 15);
    } finally {
      AppController.settingsFileOverride = null;
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('Selo "Atualização" aparece ao lado do nome e abre a janela', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = _offline();
    await tester.pumpWidget(StephanieApp(controller: app));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Atualização'), findsNothing);

    app.updates.available.value = _nova;
    await tester.pump();
    expect(find.text('Atualização'), findsWidgets);
    // O nome continua no centro da janela (a cópia invisível equilibra o selo).
    final nome = tester.getCenter(find.text(app.dottedName));
    expect((nome.dx - 720).abs(), lessThan(2));

    await tester.tap(find.byWidgetPredicate((w) => w is UpdateBadge && !w.ghost));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Atualizar para a v99.0.0?'), findsOneWidget);
    await tester.tap(find.text('Agora não'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Atualizar para a v99.0.0?'), findsNothing);
  });
}
