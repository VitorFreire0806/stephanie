import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Uma ação que a assistente executou (comando no servidor, rotina, backup…).
class ActionEntry {
  ActionEntry({
    required this.time,
    required this.kind,
    required this.target,
    required this.command,
    required this.ok,
    this.exitCode,
    this.output = '',
    this.origin = '',
  });

  final DateTime time;

  /// "servidor", "rotina", "publicar", "backup"…
  final String kind;

  /// Onde rodou (nome do servidor).
  final String target;
  final String command;
  final bool ok;
  final int? exitCode;

  /// Final da saída (até 2.000 caracteres).
  final String output;

  /// Quem pediu: "conversa", "botão", "rotina: Backup da noite"…
  final String origin;

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        'kind': kind,
        'target': target,
        'command': command,
        'ok': ok,
        'exitCode': exitCode,
        'output': output,
        'origin': origin,
      };

  factory ActionEntry.fromJson(Map<String, dynamic> j) => ActionEntry(
        time: DateTime.tryParse(j['time'] as String? ?? '') ?? DateTime.now(),
        kind: j['kind'] as String? ?? '',
        target: j['target'] as String? ?? '',
        command: j['command'] as String? ?? '',
        ok: j['ok'] as bool? ?? false,
        exitCode: j['exitCode'] as int?,
        output: j['output'] as String? ?? '',
        origin: j['origin'] as String? ?? '',
      );
}

/// Registro de tudo o que a assistente executou, salvo em actions.json.
class ActionLog extends ChangeNotifier {
  ActionLog({this.file});

  /// null = só na memória (testes).
  File? file;
  final entries = <ActionEntry>[];
  static const maxEntries = 500;

  Future<void> load() async {
    final f = file;
    if (f == null || !f.existsSync()) return;
    try {
      final list = jsonDecode(await f.readAsString()) as List;
      entries
        ..clear()
        ..addAll([
          for (final e in list) ActionEntry.fromJson(e as Map<String, dynamic>)
        ]);
      notifyListeners();
    } catch (e) {
      debugPrint('Stephanie: registro de ações ilegível: $e');
    }
  }

  void add(ActionEntry e) {
    final out = e.output.length > 2000
        ? '…${e.output.substring(e.output.length - 2000)}'
        : e.output;
    entries.insert(
        0,
        ActionEntry(
            time: e.time,
            kind: e.kind,
            target: e.target,
            command: e.command,
            ok: e.ok,
            exitCode: e.exitCode,
            output: out,
            origin: e.origin));
    if (entries.length > maxEntries) entries.removeRange(maxEntries, entries.length);
    notifyListeners();
    _save();
  }

  void clear() {
    entries.clear();
    notifyListeners();
    _save();
  }

  Future<void> _save() async {
    final f = file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode([for (final e in entries) e.toJson()]));
    } catch (e) {
      debugPrint('Stephanie: não salvei o registro de ações: $e');
    }
  }

  /// Texto para a assistente ler (últimas [limit] ações).
  String describe({int limit = 15}) {
    if (entries.isEmpty) return 'Nenhuma ação registrada ainda.';
    String two(int v) => v.toString().padLeft(2, '0');
    return [
      for (final e in entries.take(limit))
        '${e.time.year}-${two(e.time.month)}-${two(e.time.day)} ${two(e.time.hour)}:${two(e.time.minute)} '
            '${e.ok ? 'OK' : 'FALHOU'} · ${e.kind} em ${e.target}: ${e.command}'
            '${e.origin.isEmpty ? '' : ' (${e.origin})'}',
    ].join('\n');
  }
}
