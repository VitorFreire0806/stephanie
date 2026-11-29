import 'dart:io';

import '../app_state.dart';

/// Baixa [url] para [target], avisando o progresso (bytes recebidos, total).
/// Grava primeiro num arquivo .part, para não deixar arquivo pela metade.
Future<void> downloadFile(String url, File target,
    {void Function(int got, int total)? onProgress}) async {
  final client = HttpClient()..userAgent = 'Stephanie/$kAppVersion';
  final part = File('${target.path}.part');
  try {
    final req = await client.getUrl(Uri.parse(url));
    final resp = await req.close();
    if (resp.statusCode != 200) {
      throw StateError('Download recusado (${resp.statusCode}).');
    }
    final total = resp.contentLength;
    var got = 0;
    final sink = part.openWrite();
    var last = DateTime.now();
    try {
      await for (final chunk in resp) {
        sink.add(chunk);
        got += chunk.length;
        if (onProgress != null &&
            DateTime.now().difference(last).inMilliseconds > 150) {
          last = DateTime.now();
          onProgress(got, total);
        }
      }
    } finally {
      await sink.close();
    }
    if (total > 0 && got < total) {
      throw StateError('O download foi interrompido.');
    }
    if (target.existsSync()) target.deleteSync();
    await part.rename(target.path);
  } on SocketException {
    throw StateError('Sem conexão com a internet (ou ela caiu no meio).');
  } finally {
    client.close(force: true);
  }
}

/// Descompacta .zip, .tar.gz ou .tar.bz2 com o tar do sistema
/// (o Windows 10 e 11 já trazem o tar).
Future<void> extractArchive(File archive, Directory to) async {
  await to.create(recursive: true);
  final n = archive.path.toLowerCase();
  final flags = n.endsWith('.bz2')
      ? '-xjf'
      : (n.endsWith('.gz') || n.endsWith('.tgz'))
          ? '-xzf'
          : '-xf';
  final r = await Process.run('tar', [flags, archive.path, '-C', to.path]);
  if (r.exitCode != 0) {
    throw StateError(
        'Não consegui descompactar ${archive.uri.pathSegments.last}.');
  }
}

/// Texto curto do progresso: "Baixando a voz… 40 de 126 MB".
String progressLabel(String label, int got, int total) {
  final mb = (got / 1048576).toStringAsFixed(0);
  return total > 0
      ? '$label $mb de ${(total / 1048576).toStringAsFixed(0)} MB'
      : '$label $mb MB';
}

/// Procura um arquivo pelo nome dentro de uma pasta (e subpastas).
String? findFileNamed(Directory dir, String name) {
  if (!dir.existsSync()) return null;
  final want = name.toLowerCase();
  for (final f in dir.listSync(recursive: true).whereType<File>()) {
    if (f.uri.pathSegments.last.toLowerCase() == want) return f.path;
  }
  return null;
}
