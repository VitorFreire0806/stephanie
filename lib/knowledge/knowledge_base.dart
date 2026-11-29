import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

/// Um trecho de documento indexado.
class KnowledgeChunk {
  KnowledgeChunk(this.file, this.text, this.terms);

  final String file;
  final String text;
  final Map<String, int> terms;
  int get length => terms.values.fold(0, (a, b) => a + b);
}

class KnowledgeHit {
  const KnowledgeHit(this.chunk, this.score,
      {this.matched = 0, this.queryTerms = 0});

  final KnowledgeChunk chunk;
  final double score;

  /// Quantas palavras da pergunta aparecem no trecho, e quantas a pergunta tem.
  final int matched;
  final int queryTerms;

  /// O trecho cobre boa parte da pergunta (pelo menos metade das palavras).
  bool get relevant =>
      queryTerms > 0 && matched >= (queryTerms / 2).ceil() && matched >= 1;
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
    '.docx'
  };
  static const _maxFiles = 3000;
  static const _maxFileBytes = 8 * 1024 * 1024;

  List<String> folders = [];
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
