import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/theme.dart';
import 'package:stephanie/widgets/particle_network.dart';

var _frames = 0;

/// Quadros desenhados num segundo de uma tela de 60 Hz. O teste só desenha
/// quando alguém pediu um quadro.
Future<int> framesInOneSecond(WidgetTester t) async {
  _frames = 0;
  for (var i = 0; i < 60; i++) {
    await t.pump(const Duration(microseconds: 16667));
  }
  return _frames;
}

void main() {
  testWidgets('A rede calma usa metade dos quadros, pensando usa todos e pausada nenhum', (t) async {
    SchedulerBinding.instance.addPersistentFrameCallback((_) => _frames++);
    final excited = ValueNotifier(false);
    await t.pumpWidget(MaterialApp(
      home: ParticleNetwork(palette: StephaniePalette.of(StephanieTheme.claro), excited: excited),
    ));
    await t.pump(const Duration(seconds: 1));
    expect(await framesInOneSecond(t), inInclusiveRange(20, 35));

    excited.value = true;
    await t.pump(const Duration(milliseconds: 100));
    expect(await framesInOneSecond(t), greaterThan(55));

    excited.value = false;
    await t.tap(find.byIcon(Icons.pause_rounded));
    await framesInOneSecond(t); // o efeito do clique no botão termina
    await t.pump(const Duration(seconds: 1));
    expect(await framesInOneSecond(t), 0);
    expect(t.takeException(), isNull);

    await t.tap(find.byIcon(Icons.play_arrow_rounded));
    await t.pump(const Duration(seconds: 1));
    expect(await framesInOneSecond(t), greaterThan(0));
    await t.pumpWidget(const SizedBox());
    excited.dispose();
  });
}
