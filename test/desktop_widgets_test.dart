import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/widgets/desktop_widgets.dart';

const _screen = Size(1920, 1040);

AppController _app() => AppController()
  ..persist = false
  ..live = false;

void main() {
  test('lugar automático: ninguém fica em cima de ninguém nem fora da tela', () {
    for (final screen in [_screen, const Size(1280, 680)]) {
      final at = layoutWidgets(DesktopWidgetKind.values, const {}, screen);
      final rects = [for (final e in at.entries) e.value & e.key.size];
      for (var i = 0; i < rects.length; i++) {
        expect((Offset.zero & screen).contains(rects[i].topLeft), isTrue);
        expect(rects[i].right <= screen.width && rects[i].bottom <= screen.height, isTrue);
        for (var j = i + 1; j < rects.length; j++) {
          expect(rects[i].overlaps(rects[j]), isFalse, reason: '$i e $j em $screen');
        }
      }
    }
  });

  test('posição salva numa tela maior volta para dentro da tela', () {
    final at = layoutWidgets([DesktopWidgetKind.clock], {DesktopWidgetKind.clock: const Offset(3000, 2000)}, _screen);
    final r = at[DesktopWidgetKind.clock]! & DesktopWidgetKind.clock.size;
    expect(r.right <= _screen.width && r.bottom <= _screen.height, isTrue);
  });

  test('ações dos widgets chegam ao app', () {
    final app = _app()..addTask('Comprar sensor');
    app.widgetsHost.handle({'do': 'task', 'id': app.tasks.last.id});
    expect(app.tasks.last.done, isTrue);
    app.widgetsHost.handle({
      'do': 'layout',
      'items': [
        {'k': 'clock', 'x': 100, 'y': 50},
      ],
    });
    expect(app.desktopWidgets[DesktopWidgetKind.clock], const Offset(100, 50));
    app.widgetsHost.handle({'do': 'remove', 'k': 'clock'});
    expect(app.desktopWidgets.containsKey(DesktopWidgetKind.clock), isFalse);
    app.widgetsHost.handle({'do': 'timer'});
    expect(app.focusTimers.timerRunning, isTrue);
    app.focusTimers.resetTimer();
    app.dispose();
  });

  testWidgets('desenha, conclui tarefa, arrasta e tira da tela', (tester) async {
    tester.view.physicalSize = _screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = _app()..addTask('Comprar sensor');
    app.worldClocks = ['Asia/Tokyo', 'America/New_York', 'Europe/London', 'Europe/Paris'];
    final actions = <Map<String, dynamic>>[];
    var shape = <Rect>[];
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: WidgetBoard(
          data: WidgetBoardData(app.widgetsHost.data()),
          onAction: actions.add,
          onShape: (r) => shape = r,
          clock: () => DateTime(2026, 12, 23, 14, 5),
        ),
      ),
    ));
    await tester.pump();
    final clock = find.text('14:05').first; // Londres pode ter a mesma hora
    expect(clock, findsOneWidget);
    expect(shape.length, DesktopWidgetKind.values.length);

    await tester.tap(find.text('Comprar sensor'));
    expect(actions.last['do'], 'task');

    await tester.drag(clock, const Offset(-600, 200));
    await tester.pump();
    await tester.pump();
    expect(actions.last['do'], 'layout');
    expect((actions.last['items'] as List).length, DesktopWidgetKind.values.length);
    expect(shape.length, DesktopWidgetKind.values.length);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });
}
