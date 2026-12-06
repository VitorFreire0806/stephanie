import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/features/conversation_export.dart';

Conversation _chat() => Conversation(
      id: 'c1',
      created: DateTime(2026, 12, 6, 9, 5),
      messages: [
        const ChatMessage('user', 'Qual a capital de Portugal? / teste: *?'),
        const ChatMessage('assistant', 'Lisboa.', model: 'claude-opus-5-5', tools: ['buscar_memoria']),
        const ChatMessage('assistant', 'Sem conexão.', error: true),
      ],
    )..updated = DateTime(2026, 12, 6, 9, 30);

void main() {
  test('Exportar conversa: Markdown com título, mensagens, modelo e ferramentas', () {
    final md = conversationMarkdown(_chat(),
        assistantName: 'Stephanie',
        projectName: 'Site',
        modelName: (_) => 'Claude',
        now: DateTime(2026, 12, 6, 10, 0));
    expect(md, startsWith('# Qual a capital de Portugal?'));
    expect(md, contains('06/12/2026 09:05'));
    expect(md, contains('Site'));
    expect(md, contains('## Stephanie · claude-opus-5-5'));
    expect(md, contains('Lisboa.'));
    expect(md, contains('buscar_memoria'));
    expect(md, contains('> ⚠️ Sem conexão.')); // erro fica marcado
    expect(md, contains('Stephanie'));
    expect(md.indexOf('Qual a capital'), lessThan(md.indexOf('Lisboa.'))); // na ordem
  });

  test('Exportar conversa: nome de arquivo seguro e sem sobrescrever', () async {
    final name = conversationFileName(_chat());
    expect(name, startsWith('2026-12-06 '));
    expect(name, endsWith('.md'));
    expect(name, isNot(matches(RegExp(r'[\\/:*?"<>|]'))));

    final dir = await Directory.systemTemp.createTemp('export_chat');
    try {
      final a = await exportConversation(_chat(), assistantName: 'Stephanie', into: dir);
      final b = await exportConversation(_chat(), assistantName: 'Stephanie', into: dir);
      expect(a.path, isNot(b.path)); // a segunda vira "(2)"
      expect(b.path, endsWith('(2).md'));
      expect(a.readAsStringSync(), contains('Lisboa.'));
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
