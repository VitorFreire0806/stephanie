@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/knowledge/knowledge_base.dart';

/// Compara modelos de vetores do Ollama em perguntas em português
/// (STEPHANIE_LIVE=embed). Só palavras diferentes das do texto.
void main() {
  final on = (Platform.environment['STEPHANIE_LIVE'] ?? '').split(',').contains('embed');
  const docs = {
    'precos.md': 'Tabela de preços: site institucional a partir de 1.450 euros; loja online a partir de 3.900 euros.',
    'suporte.md': 'O suporte técnico atende de segunda a sexta, das 9h às 18h, pelo WhatsApp.',
    'garantia.md': 'Os equipamentos têm garantia de 12 meses contra defeitos de fábrica.',
    'alarmes.md': 'Instalamos centrais de alarme de incêndio com detectores de fumaça e sirenes.',
    'hospedagem.md': 'A hospedagem inclui certificado SSL, backup diário e e-mail profissional.',
    'pagamento.md': 'Aceitamos transferência, MB Way e cartão; 50% na aprovação e 50% na entrega.',
  };
  const questions = {
    'quanto fica fazer uma página da empresa?': 'precos.md',
    'até que horas posso pedir ajuda?': 'suporte.md',
    'o aparelho estragou, cobre?': 'garantia.md',
    'vocês trabalham com prevenção de fogo?': 'alarmes.md',
    'meus arquivos do site ficam guardados se der problema?': 'hospedagem.md',
    'posso parcelar? como pago?': 'pagamento.md',
  };

  for (final model in ['nomic-embed-text', 'embeddinggemma', 'bge-m3']) {
    test('vetores: $model', () async {
      final kb = KnowledgeBase()..embedder = OllamaEmbedder(model: model);
      docs.forEach(kb.addText);
      final sw = Stopwatch()..start();
      await kb.embedAll();
      expect(kb.embedError, isNull);
      var right = 0;
      for (final q in questions.entries) {
        final h = (await kb.searchSmart(q.key, limit: 1)).first;
        final ok = h.chunk.file == q.value;
        if (ok) right++;
        stdout.writeln('    $model: "${q.key}" → ${h.chunk.file} ${ok ? 'OK' : 'ERRO'} (${((h.similarity ?? 0) * 100).round()}%)');
      }
      stdout.writeln('    → $model: $right/${questions.length} certas em ${sw.elapsedMilliseconds} ms');
    }, skip: !on, timeout: const Timeout(Duration(minutes: 5)));
  }
}
