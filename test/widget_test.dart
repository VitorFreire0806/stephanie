import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stephanie/main.dart';
import 'package:stephanie/widgets/panels.dart';
import 'package:stephanie/widgets/particle_network.dart';

void main() {
  testWidgets('Estrutura da Stephanie', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const StephanieApp());
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('S.T.E.P.H.A.N.I.E'), findsOneWidget);
    expect(find.byType(ParticleNetwork), findsOneWidget);
    expect(find.byType(EmptyCard), findsNWidgets(6));
    expect(find.byType(TextField), findsOneWidget);

    // Pausar e retomar
    await tester.tap(find.byIcon(Icons.pause_rounded));
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
  });
}
