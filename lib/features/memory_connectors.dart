import 'dart:convert';
import 'dart:io';

import '../knowledge/knowledge_base.dart';
import '../system/secret_store.dart';

// ---------------------------------------------------------------------------
// Obsidian: um cofre é uma pasta de notas Markdown.

class ObsidianConnector {
  ObsidianConnector(this.vault, {this.ownSub = 'Stephanie', this.memoryFile = 'Memória.md'});

  /// Pasta do cofre (vazio = desligado).
  String vault;

  /// Subpasta onde a Stephanie escreve e nome da nota da memória
  /// (no Logseq: pages/ e "Stephanie Memória.md").
  final String ownSub;
  final String memoryFile;
  final _kb = KnowledgeBase();
  DateTime? _indexedAt;

  bool get configured => vault.trim().isNotEmpty && Directory(vault.trim()).existsSync();

  /// Pasta onde a Stephanie escreve (dentro do cofre).
  String get _ownFolder => '${vault.trim()}${Platform.pathSeparator}$ownSub';

  Future<void> _ensureIndex() async {
    if (_indexedAt != null && DateTime.now().difference(_indexedAt!).inMinutes < 5) return;
    _kb.folders = [vault.trim()];
    await _kb.rebuild();
    _indexedAt = DateTime.now();
  }

  int get notes => _kb.files;

  Future<String> search(String query) async {
    if (!configured) return 'As notas não estão conectadas.';
    await _ensureIndex();
    final hits = _kb.search(query, limit: 5);
    return hits.isEmpty ? 'Nada encontrado nas notas.' : _kb.formatHits(hits);
  }

  /// Cria (ou substitui) uma nota em `Stephanie/<título>.md`.
  Future<String> writeNote(String title, String content) async {
    if (!configured) throw StateError('O Obsidian não está conectado.');
    final safe = title.replaceAll(RegExp(r'[\\/:*?"<>|#^\[\]]'), '').trim();
    final f = File('$_ownFolder${Platform.pathSeparator}${safe.isEmpty ? 'Nota' : safe}.md');
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
    _indexedAt = null;
    return f.path;
  }

  /// Espelha a memória numa nota (uma linha por fato).
  Future<void> mirrorMemory(List<String> facts, String instructions) async {
    if (!configured) return;
    final b = StringBuffer('# Memória da Stephanie\n\n');
    if (instructions.trim().isNotEmpty) b.write('## Instruções\n\n${instructions.trim()}\n\n');
    b.write('## Fatos\n\n');
    for (final f in facts) {
      b.write('- $f\n');
    }
    final f = File('$_ownFolder${Platform.pathSeparator}$memoryFile');
    await f.parent.create(recursive: true);
    await f.writeAsString(b.toString());
  }
}

// ---------------------------------------------------------------------------
// Graphiti (Zep): grafo de conhecimento temporal, pelo servidor REST dele.

class GraphitiConnector {
  GraphitiConnector(this.url, this.group);

  String url;
  String group;

  bool get configured => url.trim().isNotEmpty;
  String get _base => url.trim().replaceAll(RegExp(r'/+$'), '');
  String get _group => group.trim().isEmpty ? 'stephanie' : group.trim();

  Future<(int, String)> _post(String path, Map<String, dynamic> body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(Uri.parse('$_base$path'));
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
      final resp = await req.close().timeout(const Duration(seconds: 30));
      return (resp.statusCode, await resp.transform(utf8.decoder).join());
    } finally {
      client.close(force: true);
    }
  }

  /// Guarda um fato como episódio no grafo.
  Future<void> addFact(String fact) async {
    if (!configured) return;
    final (code, body) = await _post('/messages', {
      'group_id': _group,
      'messages': [
        {
          'content': fact,
          'role_type': 'user',
          'role': 'Stephanie',
          'timestamp': DateTime.now().toUtc().toIso8601String(),
        }
      ],
    });
    if (code >= 300) throw StateError('O Graphiti respondeu $code: $body');
  }

  Future<String> search(String query, {int max = 8}) async {
    if (!configured) return 'O Graphiti não está conectado.';
    final (code, body) = await _post('/search', {'query': query, 'group_ids': [_group], 'max_facts': max});
    if (code >= 300) throw StateError('O Graphiti respondeu $code: $body');
    final facts = (jsonDecode(body)['facts'] as List? ?? const [])
        .map((f) => '- ${(f as Map)['fact'] ?? f}')
        .toList();
    return facts.isEmpty ? 'Nada encontrado no grafo.' : facts.join('\n');
  }

  /// Testa a conexão (uma busca vazia).
  Future<String?> test() async {
    try {
      await search('teste', max: 1);
      return null;
    } catch (e) {
      return e is StateError ? e.message : 'Não conectou: $e';
    }
  }
}

// ---------------------------------------------------------------------------
// Code Graph: índice local do código (definições e onde cada nome aparece).

class CodeSymbol {
  const CodeSymbol(this.name, this.kind, this.file, this.line);
  final String name;
  final String kind;
  final String file;
  final int line;
}

class CodeGraphConnector {
  CodeGraphConnector(this.folders);

  List<String> folders;
  final symbols = <CodeSymbol>[];
  final _references = <String, Set<String>>{};
  int files = 0;
  DateTime? indexedAt;

  bool get configured => folders.any((f) => Directory(f).existsSync());

  static const _ext = {'.dart', '.py', '.js', '.jsx', '.ts', '.tsx', '.cs', '.java', '.kt', '.go', '.rs', '.php', '.rb', '.swift', '.cpp', '.c', '.h'};
  static const _skipDirs = {'node_modules', '.git', 'build', 'dist', '.dart_tool', 'venv', '.venv', '__pycache__', 'bin', 'obj', 'target'};
  static final _defs = <(RegExp, String)>[
    (RegExp(r'^\s*(?:abstract\s+|sealed\s+|final\s+|base\s+)*class\s+([A-Za-z_]\w*)'), 'classe'),
    (RegExp(r'^\s*(?:export\s+)?(?:default\s+)?(?:abstract\s+)?(?:public\s+|private\s+|internal\s+)?(?:class|interface|struct|enum|trait|type)\s+([A-Za-z_]\w*)'), 'tipo'),
    (RegExp(r'^\s*(?:async\s+)?def\s+([A-Za-z_]\w*)'), 'função'),
    (RegExp(r'^\s*(?:export\s+)?(?:async\s+)?function\s+([A-Za-z_]\w*)'), 'função'),
    (RegExp(r'^\s*func\s+(?:\([^)]*\)\s*)?([A-Za-z_]\w*)'), 'função'),
    (RegExp(r'^\s*(?:pub\s+)?fn\s+([A-Za-z_]\w*)'), 'função'),
    (RegExp(r'^\s*(?:static\s+)?(?:Future<[^>]*>|Stream<[^>]*>|void|String|int|bool|double|Widget|[A-Z]\w*(?:<[^>]*>)?\??)\s+([a-z_]\w*)\s*\([^;]*$'), 'função'),
  ];

  Future<void> rebuild() async {
    symbols.clear();
    _references.clear();
    files = 0;
    for (final folder in folders) {
      final dir = Directory(folder);
      if (!dir.existsSync()) continue;
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is! File) continue;
        final parts = e.uri.pathSegments;
        if (parts.any(_skipDirs.contains)) continue;
        final lower = e.path.toLowerCase();
        final dot = lower.lastIndexOf('.');
        if (dot < 0 || !_ext.contains(lower.substring(dot))) continue;
        if (files >= 20000) break;
        List<String> lines;
        try {
          if (e.lengthSync() > 1024 * 1024) continue;
          lines = await e.readAsLines();
        } catch (_) {
          continue;
        }
        files++;
        final rel = e.path.substring(folder.length).replaceAll('\\', '/').replaceFirst(RegExp('^/'), '');
        for (var i = 0; i < lines.length; i++) {
          for (final (re, kind) in _defs) {
            final m = re.firstMatch(lines[i]);
            if (m != null && !const {'if', 'for', 'while', 'switch', 'return', 'catch'}.contains(m[1])) {
              symbols.add(CodeSymbol(m[1]!, kind, rel, i + 1));
              break;
            }
          }
          for (final w in RegExp(r'[A-Za-z_]\w{3,}').allMatches(lines[i])) {
            (_references[w[0]!] ??= {}).add(rel);
          }
        }
      }
    }
    indexedAt = DateTime.now();
  }

  /// Onde um nome é definido e em quais arquivos aparece.
  Future<String> search(String query) async {
    if (!configured) return 'Nenhuma pasta de código conectada.';
    if (indexedAt == null || DateTime.now().difference(indexedAt!).inMinutes > 10) await rebuild();
    final q = query.trim().toLowerCase();
    final defs = symbols.where((s) => s.name.toLowerCase() == q).toList();
    final similar = defs.isNotEmpty ? <CodeSymbol>[] : symbols.where((s) => s.name.toLowerCase().contains(q)).take(15).toList();
    final exact = symbols.where((s) => s.name.toLowerCase() == q).map((s) => s.name).firstOrNull;
    final refs = exact == null ? const <String>{} : (_references[exact] ?? const <String>{});
    if (defs.isEmpty && similar.isEmpty) return 'Nenhum símbolo "$query" no código indexado ($files arquivos).';
    return [
      if (defs.isNotEmpty) 'Definido em:',
      for (final s in defs) '- ${s.kind} ${s.name} · ${s.file}:${s.line}',
      if (refs.isNotEmpty) 'Aparece em ${refs.length} arquivo(s): ${refs.take(20).join(', ')}',
      if (similar.isNotEmpty) 'Nomes parecidos:',
      for (final s in similar) '- ${s.kind} ${s.name} · ${s.file}:${s.line}',
    ].join('\n');
  }
}

// ---------------------------------------------------------------------------
// Mem0: memória num servidor (api.mem0.ai ou um Mem0 próprio).

class Mem0Connector {
  String apiKey = '';
  String userId = 'stephanie';
  String baseUrl = 'https://api.mem0.ai';

  bool get configured => apiKey.trim().isNotEmpty;
  String get _base => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Future<(int, String)> _post(String path, Map<String, dynamic> body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(Uri.parse('$_base$path'));
      req.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set(HttpHeaders.authorizationHeader, 'Token ${apiKey.trim()}');
      req.add(utf8.encode(jsonEncode(body)));
      final resp = await req.close().timeout(const Duration(seconds: 30));
      return (resp.statusCode, await resp.transform(utf8.decoder).join());
    } finally {
      client.close(force: true);
    }
  }

  Future<void> addFact(String fact) async {
    if (!configured) return;
    final (code, body) = await _post('/v3/memories/add/', {
      'user_id': userId.trim().isEmpty ? 'stephanie' : userId.trim(),
      'messages': [
        {'role': 'user', 'content': fact}
      ],
    });
    if (code >= 300) throw StateError('O Mem0 respondeu $code: $body');
  }

  Future<String> search(String query, {int max = 8}) async {
    if (!configured) return 'O Mem0 não está conectado.';
    final (code, body) = await _post('/v3/memories/search/', {
      'query': query,
      'filters': {'user_id': userId.trim().isEmpty ? 'stephanie' : userId.trim()},
      'top_k': max,
    });
    if (code >= 300) throw StateError('O Mem0 respondeu $code: $body');
    final results = (jsonDecode(body)['results'] as List? ?? const [])
        .map((r) => '- ${(r as Map)['memory']}')
        .toList();
    return results.isEmpty ? 'Nada encontrado no Mem0.' : results.join('\n');
  }

  Future<String?> test() async {
    try {
      await search('teste', max: 1);
      return null;
    } catch (e) {
      return e is StateError ? e.message : 'Não conectou: $e';
    }
  }
}

// ---------------------------------------------------------------------------
// Notion: busca nas páginas que a integração pode ver.

class NotionConnector {
  String token = '';

  bool get configured => token.trim().isNotEmpty;
  static const _version = '2022-06-28';

  Future<(int, String)> _req(String method, String path, [Map<String, dynamic>? body]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.openUrl(method, Uri.parse('https://api.notion.com/v1$path'));
      req.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer ${token.trim()}')
        ..set('Notion-Version', _version);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final resp = await req.close().timeout(const Duration(seconds: 30));
      return (resp.statusCode, await resp.transform(utf8.decoder).join());
    } finally {
      client.close(force: true);
    }
  }

  static String _title(Map p) {
    for (final v in (p['properties'] as Map? ?? const {}).values) {
      if (v is Map && v['type'] == 'title') {
        return (v['title'] as List? ?? const []).map((t) => (t as Map)['plain_text'] ?? '').join();
      }
    }
    return 'Sem título';
  }

  Future<String> _pageText(String id) async {
    final (code, body) = await _req('GET', '/blocks/$id/children?page_size=60');
    if (code >= 300) return '';
    final lines = <String>[];
    for (final b in (jsonDecode(body)['results'] as List? ?? const [])) {
      final m = b as Map;
      final inner = m[m['type']] as Map?;
      final rt = inner?['rich_text'] as List?;
      if (rt != null && rt.isNotEmpty) lines.add(rt.map((t) => (t as Map)['plain_text'] ?? '').join());
    }
    final t = lines.join('\n');
    return t.length > 1500 ? '${t.substring(0, 1500)}…' : t;
  }

  Future<String> search(String query) async {
    if (!configured) return 'O Notion não está conectado.';
    final (code, body) = await _req('POST', '/search', {
      'query': query,
      'page_size': 5,
      'filter': {'property': 'object', 'value': 'page'},
    });
    if (code >= 300) throw StateError('O Notion respondeu $code: $body');
    final pages = (jsonDecode(body)['results'] as List? ?? const []).cast<Map>();
    if (pages.isEmpty) return 'Nada encontrado no Notion (a integração só vê as páginas compartilhadas com ela).';
    final out = <String>[];
    for (final p in pages.take(3)) {
      out.add('[${_title(p)}] ${p['url'] ?? ''}\n${await _pageText('${p['id']}')}');
    }
    for (final p in pages.skip(3)) {
      out.add('[${_title(p)}] ${p['url'] ?? ''}');
    }
    return out.join('\n\n---\n\n');
  }

  Future<String?> test() async {
    try {
      final (code, body) = await _req('GET', '/users/me');
      return code < 300 ? null : 'O Notion respondeu $code: $body';
    } catch (e) {
      return 'Não conectou: $e';
    }
  }
}

/// Todos os conectores de memória (salvos nas configurações).
class MemoryConnectors {
  MemoryConnectors(this._changed);

  final void Function() _changed;
  final obsidian = ObsidianConnector('');
  final graphiti = GraphitiConnector('', 'stephanie');
  final codeGraph = CodeGraphConnector([]);
  final logseq = ObsidianConnector('', ownSub: 'pages', memoryFile: 'Stephanie Memória.md');
  final mem0 = Mem0Connector();
  final notion = NotionConnector();

  void load(Map<String, dynamic>? j) {
    if (j == null) return;
    obsidian.vault = j['obsidian'] as String? ?? '';
    graphiti
      ..url = j['graphitiUrl'] as String? ?? ''
      ..group = j['graphitiGroup'] as String? ?? 'stephanie';
    codeGraph.folders = [for (final f in (j['codeGraph'] as List? ?? const [])) f as String];
    logseq.vault = j['logseq'] as String? ?? '';
    mem0
      ..apiKey = SecretStore.reveal(j['mem0Key'] as String? ?? '')
      ..userId = j['mem0User'] as String? ?? 'stephanie'
      ..baseUrl = j['mem0Url'] as String? ?? 'https://api.mem0.ai';
    notion.token = SecretStore.reveal(j['notionToken'] as String? ?? '');
  }

  Map<String, dynamic> toJson() => {
        'obsidian': obsidian.vault,
        'graphitiUrl': graphiti.url,
        'graphitiGroup': graphiti.group,
        'codeGraph': codeGraph.folders,
        'logseq': logseq.vault,
        'mem0Key': mem0.apiKey.isEmpty ? '' : SecretStore.protect(mem0.apiKey),
        'mem0User': mem0.userId,
        'mem0Url': mem0.baseUrl,
        'notionToken': notion.token.isEmpty ? '' : SecretStore.protect(notion.token),
      };

  void changed() => _changed();

  /// Um fato novo vai também para os conectores ligados (sem travar a conversa).
  Future<void> onFact(String fact, List<String> all, String instructions) async {
    try {
      await obsidian.mirrorMemory(all, instructions);
    } catch (_) {}
    try {
      await graphiti.addFact(fact);
    } catch (_) {}
    try {
      await logseq.mirrorMemory(all, instructions);
    } catch (_) {}
    try {
      await mem0.addFact(fact);
    } catch (_) {}
  }
}
