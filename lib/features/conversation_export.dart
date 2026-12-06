import 'dart:io';

import '../ai/chat_session.dart';
import '../i18n/i18n.dart';

/// Exporta uma conversa como arquivo Markdown (.md): abre em qualquer editor,
/// no Obsidian e no GitHub. Fica em Documentos\Stephanie\Conversas.

String _two(int v) => v.toString().padLeft(2, '0');
String _date(DateTime d) =>
    '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';

/// O texto Markdown da conversa.
String conversationMarkdown(
  Conversation c, {
  required String assistantName,
  String? projectName,
  String? Function(String? id)? modelName,
  DateTime? now,
}) {
  final b = StringBuffer()
    ..writeln('# ${c.title}')
    ..writeln()
    ..writeln('- ${_date(c.created)}');
  if (projectName != null) b.writeln('- ${tr('Projeto: {0}', [projectName])}');
  final model = modelName?.call(c.modelId);
  if (model != null) b.writeln('- ${tr('Modelo: {0}', [model])}');
  if (c.mission != null && c.mission!.trim().isNotEmpty) b.writeln('- ${c.mission!.trim()}');
  for (final m in c.messages) {
    b
      ..writeln()
      ..writeln(m.fromUser ? '## ${tr('Você')}' : '## $assistantName${m.model == null ? '' : ' · ${m.model}'}')
      ..writeln()
      ..writeln(m.error ? '> ⚠️ ${m.text.trim()}' : m.text.trim());
    if (m.tools.isNotEmpty) {
      b
        ..writeln()
        ..writeln('_${tr('Ferramentas usadas: {0}', [m.tools.join(', ')])}_');
    }
  }
  b
    ..writeln()
    ..writeln('---')
    ..writeln('_${tr('Exportada pela {0} em {1}.', [assistantName, _date(now ?? DateTime.now())])}_');
  return b.toString();
}

/// Nome de arquivo seguro no Windows e no Linux: "2026-12-06 Título da conversa.md".
String conversationFileName(Conversation c) {
  final d = c.updated;
  var t = c.title.replaceAll('…', '').replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.isEmpty) t = 'Conversa';
  if (t.length > 60) t = t.substring(0, 60).trim();
  // O Windows não aceita nome terminando em ponto ou espaço.
  t = t.replaceAll(RegExp(r'[. ]+$'), '');
  return '${d.year}-${_two(d.month)}-${_two(d.day)} $t.md';
}

/// Grava a conversa em [into] (padrão: Documentos\Stephanie\Conversas) e devolve
/// o arquivo. Se já existir um com o mesmo nome, acrescenta (2), (3)…
Future<File> exportConversation(
  Conversation c, {
  required String assistantName,
  String? projectName,
  String? Function(String? id)? modelName,
  Directory? into,
}) async {
  final sep = Platform.pathSeparator;
  final dir = into ?? Directory('${centralFolder()}${sep}Conversas');
  await dir.create(recursive: true);
  final name = conversationFileName(c);
  var f = File('${dir.path}$sep$name');
  for (var i = 2; await f.exists(); i++) {
    f = File('${dir.path}$sep${name.substring(0, name.length - 3)} ($i).md');
  }
  await f.writeAsString(conversationMarkdown(c,
      assistantName: assistantName, projectName: projectName, modelName: modelName));
  return f;
}
