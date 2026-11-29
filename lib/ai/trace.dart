import 'package:flutter/foundation.dart';

import '../i18n/i18n.dart';

/// Tipos de linha dos Bastidores (o painel de atividade).
enum TraceKind { question, context, model, thinking, tool, result, answer, error, voice, info }

/// Uma linha dos Bastidores: o que a assistente fez, quando e com que detalhe.
class TraceEntry {
  TraceEntry(this.kind, this.text, {this.detail = '', DateTime? time})
      : time = time ?? DateTime.now();

  final TraceKind kind;
  String text;

  /// Conteúdo completo (argumentos, resultado, raciocínio), aberto ao clicar.
  String detail;
  final DateTime time;
}

/// O que a assistente está fazendo, passo a passo (fica só na memória).
class ActivityTrace extends ChangeNotifier {
  ActivityTrace({this.parent, this.prefix = ''});

  /// Bastidores principais: o rastro de um projeto aparece lá também.
  ActivityTrace? parent;

  /// Ex.: "[Site da Ciontek] ".
  String prefix;

  /// Passa a escrever nos Bastidores [to], com [prefix] em cada linha.
  void redirect(ActivityTrace to, String prefix) {
    parent = to;
    this.prefix = prefix;
  }

  final entries = <TraceEntry>[];
  static const maxEntries = 600;

  TraceEntry add(TraceKind kind, String text, {String detail = ''}) {
    if (parent != null) return parent!.add(kind, '$prefix$text', detail: detail);
    final e = TraceEntry(kind, text, detail: detail);
    entries.add(e);
    if (entries.length > maxEntries) {
      entries.removeRange(0, entries.length - maxEntries);
    }
    notifyListeners();
    return e;
  }

  TraceEntry? _thinking;

  /// O raciocínio chega aos pedaços: junta tudo numa linha só por passo.
  void thinking(String delta) {
    if (delta.isEmpty) return;
    final t = _thinking;
    final list = parent?.entries ?? entries;
    if (t == null || !list.contains(t)) {
      _thinking = add(TraceKind.thinking, tr('raciocínio'), detail: delta);
    } else {
      t.detail += delta;
      (parent ?? this).notifyListeners();
    }
  }

  /// Fecha o bloco de raciocínio atual (o próximo começa numa linha nova).
  void endThinking() => _thinking = null;

  void clear() {
    entries.clear();
    _thinking = null;
    notifyListeners();
  }
}
