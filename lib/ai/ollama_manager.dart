import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Um modelo sugerido na loja.
class CatalogModel {
  const CatalogModel(this.name, this.title, this.sizeGb, this.description,
      {this.tags = const []});

  /// Nome no Ollama (ex.: llama3.2:3b).
  final String name;
  final String title;

  /// Tamanho aproximado do download, em GB.
  final double sizeGb;
  final String description;
  final List<String> tags;

  /// Memória recomendada: o modelo inteiro na RAM mais folga para o sistema.
  double get ramGb => sizeGb * 1.4 + 2;
}

/// Modelos conhecidos e bem testados em português. A pessoa também pode
/// digitar qualquer outro nome da biblioteca do Ollama (ollama.com/library).
const kModelCatalog = <CatalogModel>[
  CatalogModel('llama3.2:1b', 'Llama 3.2 1B', 1.3,
      'Bem leve e rápido. Bom para computadores simples e respostas curtas.',
      tags: ['leve']),
  CatalogModel('llama3.2:3b', 'Llama 3.2 3B', 2.0,
      'Leve, rápido e bom em conversa. Ótimo ponto de partida.',
      tags: ['leve', 'conversa']),
  CatalogModel('qwen2.5:3b', 'Qwen 2.5 3B', 1.9,
      'Leve e bom em português e em seguir instruções.',
      tags: ['leve']),
  CatalogModel('gemma3:4b', 'Gemma 3 4B', 3.3,
      'Do Google. Equilibrado, entende imagens e vários idiomas.',
      tags: ['conversa', 'imagens']),
  CatalogModel('qwen2.5:7b', 'Qwen 2.5 7B', 4.7,
      'Muito bom em português, raciocínio e programação.',
      tags: ['conversa', 'código']),
  CatalogModel('mistral:7b', 'Mistral 7B', 4.1, 'Clássico, rápido e versátil.',
      tags: ['conversa']),
  CatalogModel('deepseek-r1:8b', 'DeepSeek-R1 8B', 4.9,
      'Pensa antes de responder: melhor para problemas difíceis, porém mais lento.',
      tags: ['raciocínio']),
  CatalogModel('qwen2.5-coder:7b', 'Qwen 2.5 Coder 7B', 4.7,
      'Especializado em programação.',
      tags: ['código']),
  CatalogModel('gemma3:12b', 'Gemma 3 12B', 8.1,
      'Mais inteligente; precisa de bastante memória.',
      tags: ['conversa', 'imagens']),
  CatalogModel('phi4:14b', 'Phi-4 14B', 9.1,
      'Da Microsoft. Forte em raciocínio e matemática.',
      tags: ['raciocínio']),
];

enum OllamaState { checking, notInstalled, stopped, running }

/// Progresso de um download.
class PullProgress {
  PullProgress(this.model);

  final String model;
  String status = 'Começando…';
  int completed = 0;
  int total = 0;
  String? error;
  bool done = false;

  double? get fraction =>
      total > 0 ? (completed / total).clamp(0.0, 1.0) : null;
}

/// Instala o Ollama, baixa, lista e apaga modelos, tudo pela API local dele.
class OllamaManager extends ChangeNotifier {
  OllamaManager({this.baseUrl = 'http://localhost:11434'});

  final String baseUrl;

  OllamaState state = OllamaState.checking;
  String? version;

  /// Modelos instalados: nome → tamanho em bytes.
  Map<String, int> installed = {};
  final pulls = <String, PullProgress>{};
  final _clients = <String, HttpClient>{};

  /// Mensagem da instalação do Ollama (null quando não está instalando).
  String? installStatus;
  bool installing = false;

  /// Avisado quando um download termina com sucesso.
  void Function(String model)? onModelReady;

  static String get _appExe =>
      '${Platform.environment['LOCALAPPDATA'] ?? ''}\\Programs\\Ollama\\ollama app.exe';

  bool get isInstalledOnDisk {
    if (Platform.isWindows) return File(_appExe).existsSync();
    for (final p in ['/usr/local/bin/ollama', '/usr/bin/ollama']) {
      if (File(p).existsSync()) return true;
    }
    return false;
  }

  Future<void> refresh() async {
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 2);
      try {
        final v = await _getJson(client, '/api/version');
        version = v['version'] as String?;
        final tags = await _getJson(client, '/api/tags');
        installed = {
          for (final m in (tags['models'] as List))
            m['name'] as String: (m['size'] as num?)?.toInt() ?? 0,
        };
        state = OllamaState.running;
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      installed = {};
      state =
          isInstalledOnDisk ? OllamaState.stopped : OllamaState.notInstalled;
    }
    notifyListeners();
  }

  Future<Map<String, dynamic>> _getJson(HttpClient c, String path) async {
    final req = await c.getUrl(Uri.parse('$baseUrl$path'));
    final resp = await req.close().timeout(const Duration(seconds: 4));
    final body = await resp.transform(utf8.decoder).join();
    return jsonDecode(body) as Map<String, dynamic>;
  }

  /// Abre o Ollama que já está instalado.
  Future<void> start() async {
    try {
      if (Platform.isWindows) {
        await Process.start(_appExe, [], mode: ProcessStartMode.detached);
      } else {
        await Process.start('ollama', ['serve'],
            mode: ProcessStartMode.detached);
      }
    } catch (_) {}
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 750));
      await refresh();
      if (state == OllamaState.running) return;
    }
  }

  /// Instala o Ollama. No Windows usa o winget (instalador oficial da
  /// Microsoft); no Linux devolve o comando para a pessoa rodar.
  Future<String?> install() async {
    if (!Platform.isWindows) {
      return 'No Linux, rode no terminal:\ncurl -fsSL https://ollama.com/install.sh | sh';
    }
    installing = true;
    installStatus =
        'Baixando e instalando o Ollama… O Windows pode pedir permissão.';
    notifyListeners();
    try {
      final r = await Process.run('winget', [
        'install',
        '--id',
        'Ollama.Ollama',
        '-e',
        '--silent',
        '--accept-package-agreements',
        '--accept-source-agreements',
      ]).timeout(const Duration(minutes: 15));
      if (r.exitCode != 0 && !isInstalledOnDisk) {
        final out = '${r.stdout}\n${r.stderr}'
            .trim()
            .split('\n')
            .where((l) => l.trim().isNotEmpty);
        return 'A instalação não terminou (código ${r.exitCode}). ${out.isEmpty ? '' : out.last}';
      }
      installStatus = 'Instalado. Abrindo o Ollama…';
      notifyListeners();
      await start();
      return state == OllamaState.running
          ? null
          : 'Instalado, mas o Ollama não abriu. Abra pelo menu Iniciar.';
    } on ProcessException {
      return 'O winget não está disponível. Baixe o instalador em ollama.com/download.';
    } on TimeoutException {
      return 'A instalação demorou demais. Confira se apareceu alguma janela do Windows.';
    } finally {
      installing = false;
      installStatus = null;
      notifyListeners();
    }
  }

  /// O modelo já está baixado no Ollama?
  Future<bool> isInstalled(String model) async {
    await refresh();
    return installed.keys.any((k) => k == model || k.startsWith('$model:'));
  }

  /// Baixa e lança erro se não terminar (para quem precisa esperar).
  Future<void> pullOrThrow(String model) async {
    await pull(model);
    final err = pulls[model]?.error;
    if (err != null) throw StateError(err);
  }

  /// Baixa um modelo, acompanhando o progresso.
  Future<void> pull(String model) async {
    final name = model.trim();
    if (name.isEmpty || pulls[name]?.done == false) return;
    final progress = PullProgress(name);
    pulls[name] = progress;
    notifyListeners();
    final client = HttpClient();
    _clients[name] = client;
    try {
      final req = await client.postUrl(Uri.parse('$baseUrl/api/pull'));
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode({'model': name, 'stream': true})));
      final resp = await req.close();
      await for (final line
          in resp.transform(utf8.decoder).transform(const LineSplitter())) {
        if (line.trim().isEmpty) continue;
        applyPullLine(progress, jsonDecode(line) as Map<String, dynamic>);
        notifyListeners();
        if (progress.error != null) break;
      }
      if (progress.error == null && !progress.done) {
        progress.error = 'O download parou antes de terminar.';
      }
    } catch (e) {
      progress.error ??=
          _clients.containsKey(name) ? 'Falha no download: $e' : 'Cancelado.';
    } finally {
      _clients.remove(name)?.close(force: true);
      if (progress.done) {
        pulls.remove(name);
        await refresh();
        onModelReady?.call(name);
      }
      notifyListeners();
    }
  }

  /// Interpreta uma linha de progresso da API /api/pull.
  static void applyPullLine(PullProgress p, Map<String, dynamic> j) {
    if (j['error'] != null) {
      final e = j['error'] as String;
      p.error = e.contains('file does not exist') || e.contains('not found')
          ? 'Esse modelo não existe na biblioteca do Ollama. Confira o nome.'
          : e;
      return;
    }
    final status = j['status'] as String? ?? '';
    if (j['total'] is num) {
      p.total = (j['total'] as num).toInt();
      p.completed = (j['completed'] as num?)?.toInt() ?? 0;
    }
    p.status = switch (status) {
      'pulling manifest' => 'Preparando…',
      'verifying sha256 digest' => 'Verificando o arquivo…',
      'writing manifest' => 'Instalando…',
      'success' => 'Pronto',
      _ when status.startsWith('pulling') => 'Baixando…',
      _ => status,
    };
    if (status == 'success') p.done = true;
  }

  void cancel(String model) {
    final c = _clients.remove(model);
    c?.close(force: true);
    pulls[model]?.error = 'Cancelado.';
    notifyListeners();
  }

  void dismiss(String model) {
    pulls.remove(model);
    notifyListeners();
  }

  Future<String?> delete(String model) async {
    final client = HttpClient();
    try {
      final req = await client.deleteUrl(Uri.parse('$baseUrl/api/delete'));
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode({'model': model})));
      final resp = await req.close();
      await resp.drain<void>();
      if (resp.statusCode != 200) {
        return 'O Ollama não conseguiu apagar (${resp.statusCode}).';
      }
      await refresh();
      return null;
    } catch (e) {
      return 'Falha ao apagar: $e';
    } finally {
      client.close(force: true);
    }
  }

  @override
  void dispose() {
    for (final c in _clients.values) {
      c.close(force: true);
    }
    super.dispose();
  }
}
