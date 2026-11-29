import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../voice/voices.dart';

/// Pasta dos vídeos: Vídeos\TechLab\Stephanie.
Directory videosFolder() {
  final home = Platform.environment['USERPROFILE'] ??
      Platform.environment['HOME'] ??
      '.';
  final sep = Platform.pathSeparator;
  return Directory('$home${sep}Videos${sep}TechLab${sep}Stephanie');
}

/// Procura o ffmpeg no PATH ou onde o winget costuma instalar.
String? findFfmpeg() {
  try {
    final r =
        Process.runSync(Platform.isWindows ? 'where' : 'which', ['ffmpeg']);
    if (r.exitCode == 0) {
      final first = (r.stdout as String).split('\n').first.trim();
      if (first.isNotEmpty) return first;
    }
  } catch (_) {}
  if (Platform.isWindows) {
    final local = Platform.environment['LOCALAPPDATA'] ?? '';
    final link = File('$local\\Microsoft\\WinGet\\Links\\ffmpeg.exe');
    if (link.existsSync()) return link.path;
    final pkgs = Directory('$local\\Microsoft\\WinGet\\Packages');
    if (pkgs.existsSync()) {
      for (final d in pkgs.listSync().whereType<Directory>()) {
        if (!d.path.contains('FFmpeg')) continue;
        for (final f in d.listSync(recursive: true).whereType<File>()) {
          if (f.path
              .toLowerCase()
              .endsWith('${Platform.pathSeparator}ffmpeg.exe')) {
            return f.path;
          }
        }
      }
    }
  }
  return null;
}

/// Instala o ffmpeg pelo winget (Windows). No Linux devolve o comando.
Future<String?> installFfmpeg() async {
  if (!Platform.isWindows) return 'No Linux, rode: sudo apt install ffmpeg';
  try {
    final r = await Process.run('winget', [
      'install',
      '--id',
      'Gyan.FFmpeg',
      '-e',
      '--silent',
      '--accept-package-agreements',
      '--accept-source-agreements',
    ]).timeout(const Duration(minutes: 15));
    if (findFfmpeg() != null) return null;
    return 'A instalação do ffmpeg não terminou (código ${r.exitCode}).';
  } on ProcessException {
    return 'O winget não está disponível. Baixe o ffmpeg em ffmpeg.org.';
  }
}

/// Divide o texto em partes curtas (serviços de voz têm limite por pedido).
List<String> splitForSpeech(String text, {int max = 1200}) {
  final parts = <String>[];
  final buf = StringBuffer();
  for (final s in text.split(RegExp(r'(?<=[.!?…])\s+|\n+'))) {
    final t = s.trim();
    if (t.isEmpty) continue;
    if (buf.length + t.length + 1 > max && buf.isNotEmpty) {
      parts.add(buf.toString());
      buf.clear();
    }
    buf.write(buf.isEmpty ? t : ' $t');
  }
  if (buf.isNotEmpty) parts.add(buf.toString());
  return parts;
}

/// Junta vários WAV PCM com o mesmo formato num só.
Uint8List concatWav(List<Uint8List> wavs) {
  if (wavs.length == 1) return wavs.first;
  Uint8List? header;
  final pcm = BytesBuilder();
  for (final w in wavs) {
    final b = ByteData.sublistView(w);
    var i = 12;
    while (i + 8 <= w.length) {
      final id = String.fromCharCodes(w.sublist(i, i + 4));
      final size = b.getUint32(i + 4, Endian.little);
      if (id == 'fmt ' && header == null) {
        header = Uint8List.fromList(w.sublist(0, i + 8 + size));
      }
      if (id == 'data') {
        pcm.add(w.sublist(i + 8, (i + 8 + size).clamp(0, w.length)));
        break;
      }
      i += 8 + size + (size.isOdd ? 1 : 0);
    }
  }
  final data = pcm.takeBytes();
  final h = header ?? Uint8List(36);
  final out = BytesBuilder()
    ..add(h)
    ..add('data'.codeUnits)
    ..add((ByteData(4)..setUint32(0, data.length, Endian.little))
        .buffer
        .asUint8List())
    ..add(data);
  final bytes = out.takeBytes();
  ByteData.sublistView(bytes).setUint32(4, bytes.length - 8, Endian.little);
  return bytes;
}

/// Gera a narração (a assistente se apresenta primeiro) e, com ffmpeg, o vídeo.
/// Devolve o arquivo final (MP4, ou WAV se não houver ffmpeg).
Future<File> makeVideo({
  required String title,
  required String script,
  required VoiceConfig voice,
  required String assistantName,
  required void Function(String status) onStatus,
}) async {
  final dir = videosFolder();
  await dir.create(recursive: true);
  final safe = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
  final base =
      '${dir.path}${Platform.pathSeparator}${safe.isEmpty ? 'video' : safe}';
  final tmp = await Directory.systemTemp.createTemp('stephanie_video');
  try {
    // A assistente abre todo vídeo.
    final text = 'Olá, eu sou a $assistantName, da Tech Lab. ${script.trim()}';
    final parts = splitForSpeech(text);
    final wavs = <Uint8List>[];
    for (var i = 0; i < parts.length; i++) {
      onStatus('Gravando a narração (${i + 1} de ${parts.length})…');
      final f = File('${tmp.path}${Platform.pathSeparator}parte$i.wav');
      await VoiceEngine(voice).synthesizeTo(parts[i], f);
      wavs.add(await f.readAsBytes());
    }
    final narration = File('$base.wav');
    await narration.writeAsBytes(concatWav(wavs));

    final ffmpeg = findFfmpeg();
    if (ffmpeg == null) return narration;

    onStatus('Montando o vídeo…');
    final logo = File('${tmp.path}${Platform.pathSeparator}logo.png');
    final data = await rootBundle.load('assets/branding/techlab-tl-512.png');
    await logo.writeAsBytes(data.buffer.asUint8List());
    final titleFile = File('${tmp.path}${Platform.pathSeparator}titulo.txt');
    await titleFile
        .writeAsString(title.trim().isEmpty ? 'Tech Lab' : title.trim());
    String esc(String p) => p.replaceAll('\\', '/').replaceAll(':', r'\:');
    final font = Platform.isWindows
        ? r'C:\Windows\Fonts\segoeuib.ttf'
        : '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf';
    final out = File('$base.mp4');
    final r = await Process.run(ffmpeg, [
      '-y',
      '-f',
      'lavfi',
      '-i',
      'color=c=0x0B0C0F:s=1920x1080:r=30',
      '-i',
      logo.path,
      '-i',
      narration.path,
      '-filter_complex',
      '[1:v]scale=280:-1[lg];[0:v][lg]overlay=(W-w)/2:H*0.2[bg];'
          "[bg]drawtext=fontfile='${esc(font)}':textfile='${esc(titleFile.path)}':"
          'fontcolor=white:fontsize=64:x=(w-text_w)/2:y=h*0.62,'
          'drawbox=x=(iw-360)/2:y=ih*0.62+96:w=360:h=6:color=0xC5FF3D:t=fill[v]',
      '-map',
      '[v]',
      '-map',
      '2:a',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-shortest',
      out.path,
    ]);
    if (r.exitCode != 0 || !out.existsSync()) {
      final err = (r.stderr as String)
          .trim()
          .split('\n')
          .where((l) => l.trim().isNotEmpty);
      throw StateError(
          'O ffmpeg não montou o vídeo: ${err.isEmpty ? r.exitCode : err.last}');
    }
    return out;
  } finally {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  }
}
