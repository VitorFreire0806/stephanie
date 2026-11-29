import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/main.dart';
import 'package:stephanie/widgets/particle_network.dart';
import 'package:stephanie/widgets/projects_panel.dart';
import 'package:stephanie/widgets/activity_panel.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

void main() {
  testWidgets('Botões da esquerda abrem o terminal e os projetos', (tester) async {
    final app = _offline();
    app.chat.addProject('Site da Ciontek');
    app.chat.trace
      ..add(TraceKind.question, 'Que horas são?')
      ..add(TraceKind.tool, 'data_hora_atual', detail: '{}')
      ..thinking('Vou ver a hora.');
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(StephanieApp(controller: app));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byIcon(Icons.insights_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ActivityPanel), findsOneWidget);
    expect(find.textContaining('data_hora_atual'), findsOneWidget);
    expect(find.text('Vou ver a hora.'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.folder_copy_outlined));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ProjectsPanel), findsOneWidget);
    expect(find.text('Site da Ciontek'), findsOneWidget);
    expect(app.leftPanel, LeftPanel.projects);

    await tester.tap(find.descendant(of: find.byType(NetworkButton), matching: find.byIcon(Icons.folder_copy_outlined)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.leftPanel, LeftPanel.none);
    expect(tester.takeException(), isNull);
  });
}
