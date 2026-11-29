import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../app_state.dart';

/// Modelos de transcrição do whisper.cpp que o app oferece.
enum WhisperModelSize { base, small }

extension WhisperModelSizeInfo on WhisperModelSize {
  String get file => 'ggml-$name.bin';
  String get label => switch (this) {
        WhisperModelSize.base => 'Rápido (141 MB)',
        WhisperModelSize.small => 'Mais preciso (465 MB)',
      };
  String get url =>
      'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$file';
}

/// Baixa e instala o whisper.cpp (programa + modelo) na pasta da Stephanie,
/// para transcrever a fala no próprio computador, sem internet.
class WhisperInstaller extends ChangeNotifier {
  bool busy = false;
  String? status;
  double? progress;
  String? error;

  /// Pasta onde tudo fica: ...\TechLab\Stephanie\whisper
  static Directory get folder => Directory(
      '${AppController.settingsFile.parent.path}${Platform.pathSeparator}whisper');

  static String get _exeName =>
      Platform.isWindows ? 'whisper-cli.exe' : 'whisper-cli';

  /// Pasta da versão para placa de vídeo NVIDIA (CUDA).
  static Directory get gpuFolder => Directory(
      '${AppController.settingsFile.parent.path}${Platform.pathSeparator}whisper-gpu');

  /// Versão para placa NVIDIA já instalada.
  static String? findGpuExe() {
    final dir = gpuFolder;
    if (!dir.existsSync()) return null;
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      if (f.uri.pathSegments.last.toLowerCase() == _exeName) return f.path;
    }
    return null;
  }

  static bool? _nvidia;

  /// Há placa de vídeo NVIDIA (o nvidia-smi responde)?
  static Future<bool> hasNvidia() async {
    if (_nvidia != null) return _nvidia!;
    if (!Platform.isWindows) return _nvidia = false;
    try {
      final r = await Process.run('nvidia-smi', ['--query-gpu=name', '--format=csv,noheader']);
      return _nvidia = r.exitCode == 0 && (r.stdout as String).trim().isNotEmpty;
    } catch (_) {
      return _nvidia = false;
    }
  }

  /// Instala a versão do whisper.cpp que usa a placa NVIDIA (CUDA 12).
  Future<String> installGpu() async {
    if (busy) throw StateError('Já está instalando.');
    busy = true;
    error = null;
    _set('Procurando a versão para placa de vídeo…', null);
    try {
      final url = await _binaryUrl(asset: RegExp(r'^whisper-(bin-win-cuda-12|cublas-12)[\w.-]*-x64\.zip$'));
      final archive = File('${Directory.systemTemp.path}${Platform.pathSeparator}stephanie-whisper-gpu.zip');
      await _download(url, archive, 'Baixando o whisper.cpp (placa de vídeo)…');
      _set('Instalando…', null);
      await gpuFolder.create(recursive: true);
      await _extract(archive, gpuFolder);
      try {
        await archive.delete();
      } catch (_) {}
      final exe = findGpuExe();
      if (exe == null) throw StateError('O pacote baixado não tem o $_exeName.');
      _set('Instalado: a transcrição agora usa a placa de vídeo.', 1);
      return exe;
    } catch (e) {
      error = e is StateError ? e.message : 'Falha na instalação: $e';
      _set(error!, null);
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Programa já instalado (procura dentro da pasta).
  static String? findExe() {
    final gpu = findGpuExe();
    if (gpu != null) return gpu;
    final dir = folder;
    if (!dir.existsSync()) return null;
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      final n = f.uri.pathSegments.last.toLowerCase();
      if (n == _exeName) return f.path;
    }
    return null;
  }

  static String? findModel(WhisperModelSize size) {
    final f = File('${folder.path}${Platform.pathSeparator}${size.file}');
    return f.existsSync() && f.lengthSync() > 1000000 ? f.path : null;
  }

  /// Instala o programa (se faltar) e o modelo escolhido.
  /// Devolve (programa, modelo) ou lança uma mensagem de erro.
  Future<(String, String)> install(WhisperModelSize size) async {
    if (busy) throw StateError('Já está instalando.');
    busy = true;
    error = null;
    _set('Procurando a versão mais recente…', null);
    try {
      await folder.create(recursive: true);
      var exe = findExe();
      if (exe == null) {
        final url = await _binaryUrl();
        final archive = File(
            '${Directory.systemTemp.path}${Platform.pathSeparator}stephanie-whisper${Platform.isWindows ? '.zip' : '.tar.gz'}');
        await _download(url, archive, 'Baixando o whisper.cpp…');
        _set('Instalando o programa…', null);
        await _extract(archive, folder);
        try {
          await archive.delete();
        } catch (_) {}
        exe = findExe();
        if (exe == null) {
          throw StateError('O pacote baixado não tem o $_exeName.');
        }
        if (!Platform.isWindows) await Process.run('chmod', ['+x', exe]);
      }
      var model = findModel(size);
      if (model == null) {
        final target =
            File('${folder.path}${Platform.pathSeparator}${size.file}');
        final part = File('${target.path}.part');
        await _download(
            size.url, part, 'Baixando o modelo de voz (${size.label})…');
        await part.rename(target.path);
        model = target.path;
      }
      _set('Instalado.', 1);
      return (exe, model);
    } catch (e) {
      error = e is StateError ? e.message : 'Falha na instalação: $e';
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void _set(String s, double? p) {
    status = s;
    progress = p;
    notifyListeners();
  }

  /// Os binários oficiais ficam nas releases numeradas (bNNNN) do projeto.
  Future<String> _binaryUrl({RegExp? asset}) async {
    final want = asset ??
        RegExp('^${RegExp.escape(Platform.isWindows ? 'whisper-bin-x64.zip' : 'whisper-bin-ubuntu-x64.tar.gz')}\$');
    final client = HttpClient()..userAgent = 'Stephanie/$kAppVersion';
    try {
      final req = await client.getUrl(Uri.parse(
          'https://api.github.com/repos/ggml-org/whisper.cpp/releases?per_page=15'));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final resp = await req.close().timeout(const Duration(seconds: 20));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        throw StateError('O GitHub respondeu ${resp.statusCode}.');
      }
      for (final rel in (jsonDecode(body) as List)) {
        for (final a in (rel['assets'] as List)) {
          if (want.hasMatch(a['name'] as String)) {
            return a['browser_download_url'] as String;
          }
        }
      }
      throw StateError('Não achei o pacote do whisper.cpp nas versões publicadas.');
    } on SocketException {
      throw StateError('Sem conexão com a internet.');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _download(String url, File target, String label) async {
    final client = HttpClient()..userAgent = 'Stephanie/$kAppVersion';
    try {
      final req = await client.getUrl(Uri.parse(url));
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw StateError('Download recusado (${resp.statusCode}).');
      }
      final total = resp.contentLength;
      var got = 0;
      final sink = target.openWrite();
      var last = DateTime.now();
      try {
        await for (final chunk in resp) {
          sink.add(chunk);
          got += chunk.length;
          if (DateTime.now().difference(last) >
              const Duration(milliseconds: 150)) {
            last = DateTime.now();
            final mb = (got / 1048576).toStringAsFixed(0);
            final tot = total > 0
                ? ' de ${(total / 1048576).toStringAsFixed(0)} MB'
                : ' MB';
            _set('$label $mb$tot', total > 0 ? got / total : null);
          }
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got < total) {
        throw StateError('O download foi interrompido.');
      }
    } on SocketException {
      throw StateError('A conexão caiu durante o download.');
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> _extract(File archive, Directory to) async {
    final ProcessResult r;
    if (Platform.isWindows) {
      final src = archive.path.replaceAll("'", "''"),
          dst = to.path.replaceAll("'", "''");
      r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        "Expand-Archive -LiteralPath '$src' -DestinationPath '$dst' -Force",
      ]);
    } else {
      r = await Process.run('tar', ['-xzf', archive.path, '-C', to.path]);
    }
    if (r.exitCode != 0) {
      throw StateError('Não consegui descompactar o whisper.cpp.');
    }
  }
}
