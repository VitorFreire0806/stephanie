@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/app_state.dart';

/// Orquestração com modelos reais do Ollama (STEPHANIE_LIVE=orquestra):
/// a Stephanie (gemma4) manda tarefas para dois projetos com modelos
/// diferentes (llama3.2:1b e deepseek-r1:1.5b), que rodam ao mesmo tempo.
void main() {
  final on = (Platform.environment['STEPHANIE_LIVE'] ?? '').split(',').contains('orquestra');

  test('Stephanie comanda dois projetos com modelos reais diferentes', () async {
    final app = AppController()
      ..persist = false
      ..live = false;
    AiModelConfig m(String id, String model) => AiModelConfig(
        id: id, name: 'Ollama · $model', provider: AiProvider.ollama, baseUrl: 'http://localhost:11434', model: model);
    app
      ..addModel(m('main', 'gemma4:latest'))
      ..addModel(m('llama', 'llama3.2:1b'))
      ..addModel(m('deep', 'deepseek-r1:1.5b'))
      ..setActiveModel('main');
    // Modelos pequenos, sem ferramentas: só escrevem a resposta.
    app.chat.addProject('Marketing', notes: 'Escreve textos curtos de divulgação.')
      ..modelId = 'llama'
      ..useTools = false;
    app.chat.addProject('Matemática', notes: 'Resolve contas e explica o resultado.')
      ..modelId = 'deep'
      ..useTools = false;
    app.chat.newConversation(keepProject: false);

    final sw = Stopwatch()..start();
    final busy = <int>{};
    app.chat.working.addListener(() => busy.add(app.chat.working.value.length));
    await app.sendMessage(
        'Use os dois projetos ao mesmo tempo: peça ao projeto Marketing um slogan de uma frase para a Tech Lab, '
        'e ao projeto Matemática quanto é 17 vezes 23. Depois me diga os dois resultados.');
    stdout.writeln('    → ${sw.elapsed.inSeconds} s · projetos trabalhando juntos no máximo: ${busy.isEmpty ? 0 : busy.reduce((a, b) => a > b ? a : b)}');
    for (final p in app.chat.projects) {
      final c = app.chat.conversationsOf(p.id).firstOrNull;
      stdout.writeln('    → ${p.name} (${c?.messages.lastOrNull?.model}): ${c?.messages.lastOrNull?.text.replaceAll('\n', ' ')}');
    }
    stdout.writeln('    → Stephanie: ${app.chat.messages.last.text.replaceAll('\n', ' ')}');
    for (final e in app.chat.trace.entries.where((e) => e.kind != TraceKind.thinking)) {
      stdout.writeln('      ${e.time.toIso8601String().substring(11, 19)} ${e.text}');
    }
    expect(app.chat.messages.last.error, isFalse);
    expect(app.chat.projects.every((p) => app.chat.conversationsOf(p.id).isNotEmpty), isTrue);
  }, skip: !on, timeout: const Timeout(Duration(minutes: 15)));
}
