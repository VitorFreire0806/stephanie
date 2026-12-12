// 1.3.5: copiar mensagem, fixar conversa no topo e Ctrl+N.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/main.dart';
import 'package:stephanie/theme.dart';
import 'package:stephanie/widgets/chat_overlay.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

Conversation _c(String id, int day, {bool pinned = false}) => Conversation(
      id: id,
      created: DateTime(2026, 12, day),
      messages: [ChatMessage('user', 'chat $id')],
    )
      ..updated = DateTime(2026, 12, day)
      ..pinned = pinned;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Fixar: as fixadas vêm primeiro e a escolha fica salva', () {
    final chat = ChatSession();
    chat.saved.addAll([_c('velha', 1), _c('nova', 10), _c('meio', 5)]);
    expect(chat.conversationsOf(null).map((c) => c.id), ['nova', 'meio', 'velha']);

    chat.togglePin('velha');
    expect(chat.conversationsOf(null).map((c) => c.id), ['velha', 'nova', 'meio']);

    final volta = Conversation.fromJson(chat.saved.firstWhere((c) => c.id == 'velha').toJson());
    expect(volta.pinned, isTrue);
    expect(Conversation.fromJson(_c('x', 2).toJson()).pinned, isFalse);

    chat.togglePin('velha');
    expect(chat.conversationsOf(null).first.id, 'nova');
  });

  testWidgets('Copiar: o botão da mensagem copia o texto e mostra "Copiado"', (tester) async {
    String? copiado;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copiado = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final p = StephaniePalette.of(StephanieTheme.limao);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatBubble(
            message: const ChatMessage('assistant', 'Lisboa é a capital.', model: 'claude'),
            palette: p,
            maxWidth: 600),
      ),
    ));
    await tester.tap(find.byIcon(Icons.content_copy_rounded));
    await tester.pump();
    expect(copiado, 'Lisboa é a capital.');
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byIcon(Icons.content_copy_rounded), findsOneWidget, reason: 'o ícone volta ao normal');
  });

  testWidgets('Ctrl+N abre uma conversa nova', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = _offline();
    app.chat.current.messages.add(const ChatMessage('user', 'oi'));
    final antes = app.chat.current.id;
    await tester.pumpWidget(StephanieApp(controller: app));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.chat.current.id, isNot(antes));
    expect(app.chat.current.messages, isEmpty);
  });
}
