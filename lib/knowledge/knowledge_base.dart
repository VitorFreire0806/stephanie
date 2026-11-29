import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;


import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import 'pdf_text.dart';

/// Transforma textos em vetores de significado (busca semântica).
abstract class Embedder {
  String get id;

  /// A partir de quanta semelhança um trecho conta como relevante (cada
  /// modelo tem a sua escala).
  double get relevantAt => 0.6;
  Future<List<List<double>>> embed(List<String> texts, {bool query = false});
}

/// Vetores pelo Ollama local. O padrão é o embeddinggemma (~620 MB), que
/// entende português: num teste com 6 perguntas acertou 5, contra 1 do
/// nomic-embed-text e 5 do bge-m3 (que tem o dobro do tamanho).
class OllamaEmbedder implements Embedder {
  OllamaEmbedder({this.model = 'embeddinggemma', this.baseUrl = 'http://localhost:11434'});

  final String model;
  final String baseUrl;

  @override
  String get id => 'ollama:$model';

  @override
  double get relevantAt => model.contains('embeddinggemma')
      ? 0.30
      : model.contains('bge-m3')
          ? 0.48
          : 0.62;

  /// Prefixos de tarefa que cada modelo pede.
  String _prefix(bool query) {
    if (model.contains('embeddinggemma')) {
      return query ? 'task: search result | query: ' : 'title: none | text: ';
    }
    if (model.contains('nomic')) return query ? 'search_query: ' : 'search_document: ';
    return '';
  }

  @override
  Future<List<List<double>>> embed(List<String> texts, {bool query = false}) async {
    final prefix = _prefix(query);
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('$baseUrl/api/embed'));
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode({
        'model': model,
        'input': [for (final t in texts) '$prefix$t'],
      })));
      final resp = await req.close().timeout(const Duration(minutes: 3));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        throw StateError(resp.statusCode == 404
            ? 'O modelo $model não está instalado no Ollama.'
            : 'O Ollama respondeu ${resp.statusCode}.');
      }
      return [
        for (final v in (jsonDecode(body)['embeddings'] as List))
          [for (final x in (v as List)) (x as num).toDouble()]
      ];
    } on SocketException {
      throw StateError('O Ollama não está rodando neste computador.');
    } finally {
      client.close(force: true);
    }
  }
}

/// Um trecho de documento indexado.
class KnowledgeChunk {
  KnowledgeChunk(this.file, this.text, this.terms);

  final String file;
  final String text;
  final Map<String, int> terms;
  int get length => terms.values.fold(0, (a, b) => a + b);

  /// Vetor de significado (só com a busca semântica ligada).
  Float32List? vector;
}

class KnowledgeHit {
  const KnowledgeHit(this.chunk, this.score,
      {this.matched = 0, this.queryTerms = 0, this.similarity, this.relevantAt = 0.6});

  final KnowledgeChunk chunk;
  final double score;

  /// Quantas palavras da pergunta aparecem no trecho, e quantas a pergunta tem.
  final int matched;
  final int queryTerms;

  /// Semelhança de significado (0 a 1), quando a busca semântica está ligada.
  final double? similarity;

  /// Limite de semelhança do modelo de vetores usado.
  final double relevantAt;

  /// O trecho cobre boa parte da pergunta (pelo menos metade das palavras),
  /// ou tem significado bem parecido.
  bool get relevant =>
      (similarity ?? 0) >= relevantAt ||
      (queryTerms > 0 && matched >= (queryTerms / 2).ceil() && matched >= 1);
}

/// Documentos da Tech Lab (propostas, preços, manuais) que a assistente
/// consulta para responder. Tudo fica no computador: o índice é montado
/// aqui e só os trechos relevantes vão para o modelo, na hora da pergunta.
class KnowledgeBase extends ChangeNotifier {
  /// Extensões lidas.
  static const extensions = {
    '.txt',
    '.md',
    '.markdown',
    '.csv',
    '.json',
    '.html',
    '.htm',
    '.docx',
    '.pdf'
  };
  static const _maxFiles = 3000;
  static const _maxFileBytes = 8 * 1024 * 1024;

  List<String> folders = [];

  /// Busca por significado (null = só por palavras).
  Embedder? embedder;

  /// Onde os vetores ficam guardados (para não recalcular a cada abertura).
  File? vectorCache;
  String? embedError;
  int embedded = 0;
  final List<KnowledgeChunk> _chunks = [];
  final Map<String, int> _df = {};
  bool indexing = false;
  int files = 0;
  int skipped = 0;
  DateTime? indexedAt;

  bool get isEmpty => _chunks.isEmpty;
  int get chunkCount => _chunks.length;

  /// Lê as pastas de novo e monta o índice.
  Future<void> rebuild() async {
    if (indexing) return;
    indexing = true;
    notifyListeners();
    _chunks.clear();
    _df.clear();
    files = 0;
    skipped = 0;
    try {
      for (final folder in folders) {
        final dir = Directory(folder);
        if (!await dir.exists()) continue;
        await for (final e in dir.list(recursive: true, followLinks: false)) {
          if (files >= _maxFiles) break;
          if (e is! File) continue;
          final lower = e.path.toLowerCase();
          final ext = lower.contains('.')
              ? lower.substring(lower.lastIndexOf('.'))
              : '';
          // Arquivos temporários do Office (~$arquivo.docx) ficam de fora.
          if (!extensions.contains(ext) ||
              e.uri.pathSegments.last.startsWith(r'~$')) {
            continue;
          }
          try {
            if (await e.length() > _maxFileBytes) {
              skipped++;
              continue;
            }
            final text = await extractText(e, ext);
            if (text.trim().isEmpty) continue;
            for (final piece in splitChunks(text)) {
              _add(KnowledgeChunk(e.path, piece, termCounts(piece)));
            }
            files++;
          } catch (_) {
            skipped++;
          }
        }
      }
      indexedAt = DateTime.now();
    } finally {
      indexing = false;
      notifyListeners();
    }
    await embedAll();
  }

  /// Calcula os vetores que faltam (reaproveita o que está no cache).
  Future<void> embedAll() async {
    final e = embedder;
    embedError = null;
    embedded = 0;
    if (e == null || _chunks.isEmpty) return;
    final cache = await _loadCache(e.id);
    final missing = <KnowledgeChunk>[];
    for (final c in _chunks) {
      final v = cache[_hash(c.text)];
      if (v != null) {
        c.vector = v;
        embedded++;
      } else {
        missing.add(c);
      }
    }
    notifyListeners();
    try {
      for (var i = 0; i < missing.length; i += 24) {
        final batch = missing.sublist(i, math.min(i + 24, missing.length));
        final vecs = await e.embed([for (final c in batch) c.text]);
        for (var k = 0; k < batch.length && k < vecs.length; k++) {
          final v = _normalize(vecs[k]);
          batch[k].vector = v;
          cache[_hash(batch[k].text)] = v;
          embedded++;
        }
        notifyListeners();
      }
      await _saveCache(e.id, cache);
    } catch (err) {
      embedError = err is StateError ? err.message : '$err';
      notifyListeners();
    }
  }

  static String _hash(String s) {
    // FNV-1a de 64 bits: só para reconhecer o mesmo trecho de novo.
    var h = 0xcbf29ce484222325;
    for (final c in utf8.encode(s)) {
      h ^= c;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return h.toRadixString(16);
  }

  static Float32List _normalize(List<double> v) {
    var n = 0.0;
    for (final x in v) {
      n += x * x;
    }
    n = math.sqrt(n);
    return Float32List.fromList([for (final x in v) n == 0 ? 0 : x / n]);
  }

  Future<Map<String, Float32List>> _loadCache(String id) async {
    final f = vectorCache;
    if (f == null || !f.existsSync()) return {};
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      if (j['model'] != id) return {};
      return {
        for (final e in (j['v'] as Map<String, dynamic>).entries)
          e.key: base64Decode(e.value as String).buffer.asFloat32List()
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveCache(String id, Map<String, Float32List> cache) async {
    final f = vectorCache;
    if (f == null) return;
    final alive = {for (final c in _chunks) _hash(c.text)};
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode({
      'model': id,
      'v': {
        for (final e in cache.entries)
          if (alive.contains(e.key)) e.key: base64Encode(e.value.buffer.asUint8List())
      },
    }));
  }

  /// Busca por palavras e, se ligada, por significado (as duas listas se
  /// juntam pela posição de cada trecho em cada uma).
  Future<List<KnowledgeHit>> searchSmart(String query, {int limit = 5}) async {
    final words = search(query, limit: 30);
    final e = embedder;
    if (e == null || embedded == 0) return words.take(limit).toList();
    List<double> q;
    try {
      q = (await e.embed([query], query: true)).first;
    } catch (_) {
      return words.take(limit).toList();
    }
    final qv = _normalize(q);
    final sem = <(KnowledgeChunk, double)>[];
    for (final c in _chunks) {
      final v = c.vector;
      if (v == null || v.length != qv.length) continue;
      var dot = 0.0;
      for (var i = 0; i < v.length; i++) {
        dot += v[i] * qv[i];
      }
      sem.add((c, dot));
    }
    sem.sort((a, b) => b.$2.compareTo(a.$2));
    final score = <KnowledgeChunk, double>{};
    final simOf = {for (final s in sem) s.$1: s.$2};
    final wordHit = {for (final h in words) h.chunk: h};
    // Pela palavra, pesa o quanto da pergunta o trecho cobre (uma palavra
    // solta como "site" não deve vencer o significado).
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      final coverage = w.queryTerms == 0 ? 0 : w.matched / w.queryTerms;
      score[w.chunk] = (score[w.chunk] ?? 0) + coverage / (60 + i);
    }
    for (var i = 0; i < sem.length && i < 30; i++) {
      score[sem[i].$1] = (score[sem[i].$1] ?? 0) + 1 / (60 + i);
    }
    final ranked = score.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final qTerms = termCounts(query).length;
    return [
      for (final r in ranked.take(limit))
        KnowledgeHit(r.key, r.value * 100,
            matched: wordHit[r.key]?.matched ?? 0,
            queryTerms: qTerms,
            similarity: simOf[r.key],
            relevantAt: e.relevantAt),
    ];
  }

  void _add(KnowledgeChunk c) {
    _chunks.add(c);
    for (final t in c.terms.keys) {
      _df[t] = (_df[t] ?? 0) + 1;
    }
  }

  /// Adiciona texto direto (usado nos testes).
  @visibleForTesting
  void addText(String file, String text) {
    for (final piece in splitChunks(text)) {
      _add(KnowledgeChunk(file, piece, termCounts(piece)));
    }
  }

  /// Busca BM25 pelos trechos mais relevantes.
  List<KnowledgeHit> search(String query, {int limit = 5}) {
    final q = termCounts(query).keys.toList();
    if (q.isEmpty || _chunks.isEmpty) return const [];
    final n = _chunks.length;
    final avg = _chunks.fold<int>(0, (a, c) => a + c.length) / n;
    const k1 = 1.4, b = 0.75;
    final hits = <KnowledgeHit>[];
    for (final c in _chunks) {
      var score = 0.0;
      var matched = 0;
      for (final t in q) {
        final tf = c.terms[t];
        if (tf == null) continue;
        matched++;
        final df = _df[t] ?? 0;
        final idf = math.log(1 + (n - df + 0.5) / (df + 0.5));
        score +=
            idf * (tf * (k1 + 1)) / (tf + k1 * (1 - b + b * c.length / avg));
      }
      if (score > 0) {
        hits.add(
            KnowledgeHit(c, score, matched: matched, queryTerms: q.length));
      }
    }
    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits.take(limit).toList();
  }

  /// Texto pronto para entregar ao modelo.
  String formatHits(List<KnowledgeHit> hits) {
    if (hits.isEmpty) return 'Nada encontrado nos documentos da Tech Lab.';
    return [
      for (final h in hits)
        '[${h.chunk.file.split(Platform.pathSeparator).last}]\n${h.chunk.text.trim()}',
    ].join('\n\n---\n\n');
  }

  // -------------------------------------------------------------------------

  static Future<String> extractText(File f, String ext) async {
    switch (ext) {
      case '.pdf':
        return PdfText.extract(f);
      case '.docx':
        final archive = ZipDecoder().decodeBytes(await f.readAsBytes());
        final doc = archive.findFile('word/document.xml');
        if (doc == null) return '';
        final xml = utf8.decode(doc.content, allowMalformed: true);
        return htmlToText(xml
            .replaceAll(RegExp(r'</w:p>'), '\n')
            .replaceAll(RegExp(r'<w:tab/>'), '\t'));
      case '.html':
      case '.htm':
        return htmlToText(await f
            .readAsString()
            .catchError((_) => latin1.decode(f.readAsBytesSync())));
      default:
        try {
          return await f.readAsString();
        } catch (_) {
          return latin1.decode(await f.readAsBytes());
        }
    }
  }

  static String htmlToText(String html) => html
      .replaceAll(
          RegExp(r'<(script|style)[\s\S]*?</\1>', caseSensitive: false), ' ')
      .replaceAll(
          RegExp(r'<br\s*/?>|</(p|div|li|h\d|tr)>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n\s*\n+'), '\n\n');

  /// Trechos de ~900 caracteres, quebrando em parágrafos, com sobreposição.
  static List<String> splitChunks(String text,
      {int size = 900, int overlap = 150}) {
    final clean = text.replaceAll('\r', '').trim();
    if (clean.length <= size) return clean.isEmpty ? const [] : [clean];
    final out = <String>[];
    var start = 0;
    while (start < clean.length) {
      var end = math.min(start + size, clean.length);
      if (end < clean.length) {
        final para = clean.lastIndexOf('\n', end);
        final dot = clean.lastIndexOf('. ', end);
        final cut = math.max(para, dot);
        if (cut > start + size ~/ 2) end = cut + 1;
      }
      out.add(clean.substring(start, end).trim());
      if (end >= clean.length) break;
      start = math.max(end - overlap, start + 1);
    }
    return out.where((c) => c.isNotEmpty).toList();
  }

  static const _stop = {
    'a',
    'o',
    'as',
    'os',
    'de',
    'da',
    'do',
    'das',
    'dos',
    'e',
    'em',
    'no',
    'na',
    'nos',
    'nas',
    'um',
    'uma',
    'uns',
    'umas',
    'para',
    'por',
    'com',
    'sem',
    'que',
    'se',
    'ao',
    'aos',
    'ou',
    'mais',
    'como',
    'qual',
    'quais',
    'quanto',
    'quanta',
    'sao',
    'ser',
    'foi',
    'tem',
    'ter',
    'isso',
    'esse',
    'essa',
    'este',
    'esta',
    'nosso',
    'nossa',
    'nossos',
    'nossas',
    'meu',
    'minha',
    'seu',
    'sua',
    'the',
    'of',
    'and',
    'to',
    'in',
    'is',
    'for',
    'on',
    'eu',
    'voce',
    'ela',
    'ele',
    'me',
    'te',
    'lhe',
  };

  /// Palavras normalizadas (sem acento, minúsculas) e quantas vezes aparecem.
  static Map<String, int> termCounts(String text) {
    final norm = text
        .toLowerCase()
        .replaceAll(RegExp('[áàâãä]'), 'a')
        .replaceAll(RegExp('[éèêë]'), 'e')
        .replaceAll(RegExp('[íìîï]'), 'i')
        .replaceAll(RegExp('[óòôõö]'), 'o')
        .replaceAll(RegExp('[úùûü]'), 'u')
        .replaceAll('ç', 'c');
    final out = <String, int>{};
    for (final m in RegExp(r'[a-z0-9]+').allMatches(norm)) {
      var w = m[0]!;
      if (w.length < 2 || _stop.contains(w)) continue;
      // Plural simples: "sites" ~ "site", "precos" ~ "preco".
      if (w.length > 4 && w.endsWith('s')) w = w.substring(0, w.length - 1);
      out[w] = (out[w] ?? 0) + 1;
    }
    return out;
  }
}
