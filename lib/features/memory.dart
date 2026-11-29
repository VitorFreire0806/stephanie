import '../app_state.dart';

/// Algo que a pessoa contou e a assistente deve lembrar depois.
class MemoryFact {
  MemoryFact({required this.id, required this.text, required this.created});

  final String id;
  final String text;
  final DateTime created;

  Map<String, dynamic> toJson() =>
      {'id': id, 'text': text, 'created': created.toIso8601String()};

  factory MemoryFact.fromJson(Map<String, dynamic> j) => MemoryFact(
        id: j['id'] as String? ?? newId(),
        text: j['text'] as String? ?? '',
        created:
            DateTime.tryParse(j['created'] as String? ?? '') ?? DateTime.now(),
      );
}

/// Memória de longo prazo: fatos curtos, salvos nas configurações e
/// lembrados em toda conversa.
class MemoryStore {
  MemoryStore(this._changed);

  final void Function() _changed;
  final facts = <MemoryFact>[];

  /// Desligada, a assistente não lembra nem guarda nada novo.
  bool enabled = true;

  /// A própria assistente guarda o que achar importante (ferramenta lembrar).
  bool autoSave = true;

  /// Quantos fatos guardar no máximo (os mais antigos saem).
  int maxFacts = 500;

  /// Quantos fatos (os mais recentes) entram em cada conversa.
  int contextFacts = 80;

  /// Instruções permanentes: valem em toda conversa (tom, regras, preferências).
  String instructions = '';

  /// Avisado a cada fato novo (conectores: Obsidian, Graphiti).
  void Function(MemoryFact f)? onFact;

  void load(Map<String, dynamic>? j) {
    if (j == null) return;
    enabled = j['enabled'] as bool? ?? true;
    autoSave = j['autoSave'] as bool? ?? true;
    maxFacts = j['maxFacts'] as int? ?? 500;
    contextFacts = j['contextFacts'] as int? ?? 80;
    instructions = j['instructions'] as String? ?? '';
    facts
      ..clear()
      ..addAll([
        for (final f in (j['facts'] as List? ?? const []))
          MemoryFact.fromJson(f as Map<String, dynamic>)
      ]);
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'autoSave': autoSave,
        'maxFacts': maxFacts,
        'contextFacts': contextFacts,
        'instructions': instructions,
        'facts': [for (final f in facts) f.toJson()],
      };

  void configure({bool? autoSave, int? maxFacts, int? contextFacts, String? instructions}) {
    this.autoSave = autoSave ?? this.autoSave;
    this.maxFacts = (maxFacts ?? this.maxFacts).clamp(10, 10000);
    this.contextFacts = (contextFacts ?? this.contextFacts).clamp(0, 500);
    this.instructions = instructions ?? this.instructions;
    _trim();
    _changed();
  }

  void _trim() {
    if (facts.length > maxFacts) facts.removeRange(0, facts.length - maxFacts);
  }

  /// Guarda um fato. Se já houver um igual (ou quase), não repete.
  MemoryFact? remember(String text) {
    final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return null;
    final norm = _norm(t);
    for (final f in facts) {
      if (_norm(f.text) == norm) return f;
    }
    final f = MemoryFact(id: newId(), text: t, created: DateTime.now());
    facts.add(f);
    _trim();
    _changed();
    onFact?.call(f);
    return f;
  }

  /// Esquece os fatos que contêm o trecho. Devolve quantos saíram.
  int forget(String part) {
    final q = _norm(part);
    if (q.isEmpty) return 0;
    final before = facts.length;
    facts.removeWhere((f) => _norm(f.text).contains(q));
    final n = before - facts.length;
    if (n > 0) _changed();
    return n;
  }

  void remove(String id) {
    facts.removeWhere((f) => f.id == id);
    _changed();
  }

  void setEnabled(bool v) {
    enabled = v;
    _changed();
  }

  /// O que entra no começo de toda conversa.
  String? context() {
    final parts = <String>[
      if (instructions.trim().isNotEmpty)
        'Instruções permanentes da pessoa (siga sempre):\n${instructions.trim()}',
    ];
    if (enabled && facts.isNotEmpty && contextFacts > 0) {
      final recent = facts.length > contextFacts ? facts.sublist(facts.length - contextFacts) : facts;
      parts.add('O que você já sabe sobre a pessoa e o trabalho dela (memória de conversas '
          'anteriores; use quando ajudar, sem repetir tudo):\n'
          '${recent.map((f) => '- ${f.text}').join('\n')}');
    }
    return parts.isEmpty ? null : parts.join('\n\n');
  }

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N} ]', unicode: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
