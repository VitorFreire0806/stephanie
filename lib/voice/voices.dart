import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../ai/http_json.dart';
import '../app_state.dart';
import '../i18n/i18n.dart';
import 'neural_voices.dart';

/// De onde vem a voz da Stephanie.
enum VoiceProvider { system, kokoro, piper, openai, elevenlabs, azure }

extension VoiceProviderInfo on VoiceProvider {
  String get label => switch (this) {
        VoiceProvider.system => Platform.isWindows
            ? 'Vozes do Windows (local)'
            : 'Vozes do sistema (local)',
        VoiceProvider.kokoro => 'Kokoro (local, voz neural)',
        VoiceProvider.piper => 'Piper (local, baixada)',
        VoiceProvider.openai => 'OpenAI',
        VoiceProvider.elevenlabs => 'ElevenLabs',
        VoiceProvider.azure => 'Azure (Microsoft)',
      };

  bool get isLocal =>
      this == VoiceProvider.system ||
      this == VoiceProvider.piper ||
      this == VoiceProvider.kokoro;
  bool get needsKey => !isLocal;
  bool get canList =>
      this != VoiceProvider.piper && this != VoiceProvider.kokoro;

  String get help => switch (this) {
        VoiceProvider.system => Platform.isWindows
            ? 'Usa as vozes já instaladas no Windows, sem internet e sem custo. Para ter mais '
                'vozes em português: Configurações do Windows > Hora e idioma > Fala > Adicionar vozes.'
            : 'Usa o espeak-ng (ou o spd-say) do Linux, sem internet. Instale com '
                '"sudo apt install espeak-ng". Para vozes mais naturais, use o Piper.',
        VoiceProvider.kokoro =>
          'Voz neural feminina em português (Dora), no próprio computador e sem internet. '
              'Instale com um clique em "Vozes neurais locais", logo acima.',
        VoiceProvider.piper =>
          'Vozes neurais que rodam no computador, sem internet. Baixe o programa piper '
              '(github.com/rhasspy/piper/releases) e uma voz .onnx com o .onnx.json ao lado '
              '(huggingface.co/rhasspy/piper-voices, pasta pt/pt_BR ou pt_PT). Informe os dois caminhos.',
        VoiceProvider.openai =>
          'Vozes da OpenAI. Use a mesma chave da API (platform.openai.com). O modelo '
              'sugerido é o gpt-4o-mini-tts; mude se a sua conta usar outro.',
        VoiceProvider.elevenlabs =>
          'Vozes muito naturais e vozes clonadas. Chave em elevenlabs.io > Profile > API Keys. '
              'Clique em "Buscar vozes" para escolher.',
        VoiceProvider.azure =>
          'Vozes neurais da Microsoft, como a Francisca (pt-BR-FranciscaNeural) e a '
              'Raquel (pt-PT-RaquelNeural). Crie um recurso "Speech" no portal Azure e copie a chave e a região.',
      };

  /// Valor sugerido para o campo "voz".
  String get suggestedVoice => switch (this) {
        VoiceProvider.azure => 'pt-BR-FranciscaNeural',
        VoiceProvider.openai => 'nova',
        _ => '',
      };
}

class VoiceConfig {
  VoiceConfig({
    required this.id,
    required this.name,
    required this.provider,
    this.voice = '',
    this.apiKey = '',
    this.region = '',
    this.model = '',
    this.piperExe = '',
    this.piperModel = '',
  });

  final String id;
  final String name;
  final VoiceProvider provider;

  /// Nome ou ID da voz no provedor (para o Piper, fica vazio).
  final String voice;
  final String apiKey;

  /// Região do Azure (ex.: brazilsouth, westeurope).
  final String region;

  /// Modelo de voz da OpenAI.
  final String model;
  final String piperExe;
  final String piperModel;

  String get summary => switch (provider) {
        VoiceProvider.piper => piperModel.split(RegExp(r'[\\/]')).last,
        VoiceProvider.kokoro => switch (voice) {
            '43' => 'Alex (Kokoro)',
            '44' => 'Santa (Kokoro)',
            _ => 'Dora (Kokoro)',
          },
        _ => voice,
      };

  Map<String, dynamic> toJson(String Function(String) protect) => {
        'id': id,
        'name': name,
        'provider': provider.name,
        'voice': voice,
        'apiKey': protect(apiKey),
        'region': region,
        'model': model,
        'piperExe': piperExe,
        'piperModel': piperModel,
      };

  factory VoiceConfig.fromJson(
      Map<String, dynamic> j, String Function(String) reveal) {
    // Configurações antigas chamavam as vozes do sistema de 'windows'.
    final saved = j['provider'] == 'windows' ? 'system' : j['provider'];
    final provider = VoiceProvider.values
        .firstWhere((p) => p.name == saved, orElse: () => VoiceProvider.system);
    return VoiceConfig(
      id: j['id'] as String? ?? newId(),
      name: j['name'] as String? ?? provider.label,
      provider: provider,
      voice: j['voice'] as String? ?? '',
      apiKey: reveal(j['apiKey'] as String? ?? ''),
      region: j['region'] as String? ?? '',
      model: j['model'] as String? ?? '',
      piperExe: j['piperExe'] as String? ?? '',
      piperModel: j['piperModel'] as String? ?? '',
    );
  }
}

/// Lista vozes disponíveis e fala um texto.
class VoiceEngine {
  const VoiceEngine(this.config);

  final VoiceConfig config;

  Future<List<String>> listVoices() async {
    switch (config.provider) {
      case VoiceProvider.system:
        if (Platform.isLinux) return _linuxVoices();
        final out = await _powershell(r'''
Add-Type -AssemblyName System.Speech
$s = New-Object System.Speech.Synthesis.SpeechSynthesizer
$s.GetInstalledVoices() | Where-Object Enabled | ForEach-Object { $_.VoiceInfo.Name + '|' + $_.VoiceInfo.Culture }''');
        return [
          for (final l in out.split('\n'))
            if (l.trim().isNotEmpty) l.trim().split('|').first,
        ];
      case VoiceProvider.openai:
        // A OpenAI não tem endpoint de listagem de vozes; estas são as vozes publicadas.
        return const [
          'alloy',
          'ash',
          'ballad',
          'coral',
          'echo',
          'fable',
          'nova',
          'onyx',
          'sage',
          'shimmer',
          'verse'
        ];
      case VoiceProvider.elevenlabs:
        final r = await httpRequest(
            'GET', 'https://api.elevenlabs.io/v1/voices',
            headers: {'xi-api-key': config.apiKey});
        _check(r);
        return [
          for (final v in (r.json['voices'] as List))
            '${v['name']} · ${v['voice_id']}',
        ];
      case VoiceProvider.azure:
        final r = await httpRequest('GET',
            'https://${config.region}.tts.speech.microsoft.com/cognitiveservices/voices/list',
            headers: {'Ocp-Apim-Subscription-Key': config.apiKey});
        _check(r);
        final all = [
          for (final v in (r.json as List)) v['ShortName'] as String
        ];
        // Português primeiro.
        all.sort((a, b) {
          final pa = a.startsWith('pt-') ? 0 : 1,
              pb = b.startsWith('pt-') ? 0 : 1;
          return pa != pb ? pa - pb : a.compareTo(b);
        });
        return all;
      case VoiceProvider.piper:
      case VoiceProvider.kokoro:
        return const [];
    }
  }

  /// Fala o texto pelos alto-falantes.
  Future<void> speak(String text) async {
    switch (config.provider) {
      case VoiceProvider.system:
        if (Platform.isLinux) return _linuxSpeak(text, config.voice);
        final voice = config.voice.replaceAll("'", "''");
        final t = text.replaceAll("'", "''");
        await _runTracked('''
Add-Type -AssemblyName System.Speech
\$s = New-Object System.Speech.Synthesis.SpeechSynthesizer
${voice.isEmpty ? '' : "\$s.SelectVoice('$voice')"}
\$s.Speak('$t')''');
        return;
      case VoiceProvider.kokoro:
      case VoiceProvider.piper:
      case VoiceProvider.openai:
      case VoiceProvider.elevenlabs:
      case VoiceProvider.azure:
        final wav = _tempWav();
        await synthesizeTo(text, wav);
        return _play(wav);
    }
  }

  /// Gera o áudio num WAV temporário (para tocar com [playFile]).
  Future<File> synthesizeToTemp(String text) async {
    final f = _tempWav();
    await synthesizeTo(text, f);
    return f;
  }

  /// Toca um WAV e apaga o arquivo depois.
  static Future<void> playFile(File wav) => _play(wav);

  /// Apaga um WAV que não vai mais ser tocado.
  static void discard(File wav) {
    try {
      if (wav.existsSync()) wav.deleteSync();
    } catch (_) {}
  }

  /// Gera o áudio falado num arquivo WAV (usado para narrar vídeos).
  Future<void> synthesizeTo(String text, File out) async {
    switch (config.provider) {
      case VoiceProvider.system:
        if (Platform.isLinux) {
          try {
            final r = await Process.run('espeak-ng', [
              '-v',
              config.voice.isEmpty ? 'pt-br' : config.voice,
              '-w',
              out.path,
              text
            ]);
            if (r.exitCode != 0) {
              throw const HttpFailure('O espeak-ng não gerou o áudio.');
            }
            return;
          } on ProcessException {
            throw const HttpFailure(
                'Instale o espeak-ng: sudo apt install espeak-ng');
          }
        }
        final voice = config.voice.replaceAll("'", "''");
        final t = text.replaceAll("'", "''");
        final path = out.path.replaceAll("'", "''");
        await _powershell('''
Add-Type -AssemblyName System.Speech
\$s = New-Object System.Speech.Synthesis.SpeechSynthesizer
${voice.isEmpty ? '' : "\$s.SelectVoice('$voice')"}
\$s.SetOutputToWaveFile('$path')
\$s.Speak('$t')
\$s.Dispose()''');
        if (!out.existsSync()) {
          throw const HttpFailure('A voz do Windows não gerou o áudio.');
        }
        return;
      case VoiceProvider.kokoro:
        final dll = config.piperExe.trim(), dir = config.piperModel.trim();
        if (!File(dll).existsSync() || !Directory(dir).existsSync()) {
          throw const HttpFailure(
              'A voz Kokoro não está instalada. Instale em Configurações > Vozes.');
        }
        // A Kokoro fala estes idiomas; nos outros, entra a voz do sistema.
        final (lang, female) = switch (I18n.language) {
          AppLanguage.ptBR || AppLanguage.ptPT => ('pt-br', 42), // pf_dora
          AppLanguage.en => ('en-us', 3), // af_heart
          AppLanguage.es => ('es', 28), // ef_dora
          AppLanguage.fr => ('fr-fr', 30), // ff_siwis
          AppLanguage.it => ('it', 35), // if_sara
          AppLanguage.ja => ('ja', 37), // jf_alpha
          AppLanguage.zh => ('cmn', 45), // zf_xiaobei
          _ => ('', 0),
        };
        if (lang.isEmpty) {
          return VoiceEngine(VoiceConfig(
                  id: 'system', name: 'system', provider: VoiceProvider.system))
              .synthesizeTo(text, out);
        }
        final chosen = int.tryParse(config.voice) ?? 42;
        // Vozes do português (42 a 44) viram a voz feminina do idioma escolhido.
        final speaker = lang == 'pt-br' || chosen < 42 || chosen > 44 ? chosen : female;
        try {
          await KokoroTts.synthesize(
              dll: dll,
              modelDir: dir,
              speaker: speaker,
              text: text,
              lang: lang,
              out: out);
        } on StateError catch (e) {
          throw HttpFailure(e.message);
        }
        return;
      case VoiceProvider.piper:
        final exe = config.piperExe.trim(), model = config.piperModel.trim();
        if (!File(exe).existsSync()) {
          throw const HttpFailure(
              'Programa piper não encontrado nesse caminho.');
        }
        if (!File(model).existsSync()) {
          throw const HttpFailure('Arquivo de voz .onnx não encontrado.');
        }
        final p = await Process.start(
            exe, ['--model', model, '--output_file', out.path]);
        p.stdin.add(utf8.encode(text));
        await p.stdin.close();
        final err = await p.stderr.transform(utf8.decoder).join();
        if (await p.exitCode != 0 || !out.existsSync()) {
          throw HttpFailure(
              'O Piper não conseguiu gerar o áudio. ${err.trim().split('\n').last}');
        }
        return;
      case VoiceProvider.openai:
        final r = await httpRequest(
            'POST', 'https://api.openai.com/v1/audio/speech',
            headers: {
              'Authorization': 'Bearer ${config.apiKey}'
            },
            jsonBody: {
              'model': config.model.isEmpty ? 'gpt-4o-mini-tts' : config.model,
              'voice': config.voice.isEmpty ? 'nova' : config.voice,
              'input': text,
              'response_format': 'wav',
            });
        _check(r);
        await out.writeAsBytes(r.bytes);
        return;
      case VoiceProvider.elevenlabs:
        final id = config.voice.contains('·')
            ? config.voice.split('·').last.trim()
            : config.voice.trim();
        final r = await httpRequest('POST',
            'https://api.elevenlabs.io/v1/text-to-speech/$id?output_format=pcm_22050',
            headers: {'xi-api-key': config.apiKey},
            jsonBody: {'text': text, 'model_id': 'eleven_multilingual_v2'});
        _check(r);
        await out.writeAsBytes(_wavFromPcm(r.bytes, 22050));
        return;
      case VoiceProvider.azure:
        final voice =
            config.voice.isEmpty ? 'pt-BR-FranciscaNeural' : config.voice;
        final lang = voice.split('-').take(2).join('-');
        final ssml =
            '<speak version="1.0" xml:lang="$lang"><voice name="$voice">'
            '${const HtmlEscape().convert(text)}</voice></speak>';
        final r = await httpRequest('POST',
            'https://${config.region}.tts.speech.microsoft.com/cognitiveservices/v1',
            headers: {
              'Ocp-Apim-Subscription-Key': config.apiKey,
              'Content-Type': 'application/ssml+xml',
              'X-Microsoft-OutputFormat': 'riff-24khz-16bit-mono-pcm',
            },
            rawBody: ssml);
        _check(r);
        await out.writeAsBytes(r.bytes);
        return;
    }
  }

  /// Vozes do espeak-ng, com as de português primeiro.
  static Future<List<String>> _linuxVoices() async {
    try {
      final r = await Process.run('espeak-ng', ['--voices']);
      final names = <String>[];
      for (final line in (r.stdout as String).split('\n').skip(1)) {
        final cols = line.trim().split(RegExp(r'\s+'));
        if (cols.length >= 2) names.add(cols[1]);
      }
      names.sort((a, b) {
        final pa = a.startsWith('pt') ? 0 : 1, pb = b.startsWith('pt') ? 0 : 1;
        return pa != pb ? pa - pb : a.compareTo(b);
      });
      return names;
    } on ProcessException {
      throw const HttpFailure(
          'Instale o espeak-ng: sudo apt install espeak-ng');
    }
  }

  /// Fala com o espeak-ng; se não houver, tenta o spd-say.
  static Future<void> _linuxSpeak(String text, String voice) async {
    try {
      await Process.run(
          'espeak-ng', ['-v', voice.isEmpty ? 'pt-br' : voice, text]);
      return;
    } on ProcessException {
      // segue para o spd-say
    }
    try {
      await Process.run('spd-say', ['-w', '-l', 'pt', text]);
    } on ProcessException {
      throw const HttpFailure(
          'Nenhuma voz do sistema encontrada. Instale o espeak-ng: sudo apt install espeak-ng');
    }
  }

  void _check(HttpResult r) {
    if (r.ok) return;
    if (r.status == 401 || r.status == 403) {
      throw HttpFailure('Chave inválida ou sem permissão (${r.status}).');
    }
    throw HttpFailure(r.errorMessage);
  }

  static File _tempWav() => File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}stephanie_${DateTime.now().microsecondsSinceEpoch}.wav');

  /// Toca um áudio WAV em memória (ex.: o sinal de que a assistente acordou).
  static Future<void> playWavBytes(Uint8List wav) async {
    final f = _tempWav();
    await f.writeAsBytes(wav);
    await _play(f);
  }

  /// Processo que está tocando ou falando agora (para poder interromper).
  static Process? _current;
  static bool _stopped = false;

  /// Para na hora o que estiver sendo falado (ex.: a pessoa começou a falar).
  static void stopPlayback() {
    _stopped = true;
    _current?.kill();
    _current = null;
  }

  /// Zera o pedido de parar antes de uma nova fala.
  static void resetStop() => _stopped = false;

  static bool get wasStopped => _stopped;

  static Future<int> _start(String exe, List<String> args) async {
    if (_stopped) return -1;
    final p = await Process.start(exe, args);
    _current = p;
    p.stdout.drain<void>();
    p.stderr.drain<void>();
    final code = await p.exitCode;
    if (identical(_current, p)) _current = null;
    return code;
  }

  static Future<void> _runTracked(String script) async {
    if (!Platform.isWindows) throw const HttpFailure('Disponível só no Windows.');
    final code = await _start(
        'powershell', ['-NoProfile', '-NonInteractive', '-Command', script]);
    if (code > 0 && !_stopped) {
      throw const HttpFailure('A voz do Windows não conseguiu falar.');
    }
  }

  static Future<void> _play(File wav) async {
    try {
      if (Platform.isWindows) {
        final path = wav.path.replaceAll("'", "''");
        await _start('powershell', [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "(New-Object System.Media.SoundPlayer '$path').PlaySync()"
        ]);
      } else if (Platform.isMacOS) {
        await _start('afplay', [wav.path]);
      } else {
        final code = await _start('paplay', [wav.path]);
        if (code != 0 && !_stopped) await _start('aplay', [wav.path]);
      }
    } finally {
      try {
        await wav.delete();
      } catch (_) {}
    }
  }

  static Future<String> _powershell(String script) async {
    if (!Platform.isWindows) {
      throw const HttpFailure('Disponível só no Windows.');
    }
    final r = await Process.run(
        'powershell', ['-NoProfile', '-NonInteractive', '-Command', script],
        stdoutEncoding: utf8);
    if (r.exitCode != 0) {
      throw HttpFailure((r.stderr as String).trim().split('\n').first);
    }
    return r.stdout as String;
  }

  /// Monta um cabeçalho WAV em volta de áudio PCM 16 bits mono.
  static Uint8List _wavFromPcm(Uint8List pcm, int rate) {
    final h = ByteData(44);
    void str(int o, String s) {
      for (var i = 0; i < 4; i++) {
        h.setUint8(o + i, s.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    h.setUint32(4, 36 + pcm.length, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little);
    h.setUint16(22, 1, Endian.little);
    h.setUint32(24, rate, Endian.little);
    h.setUint32(28, rate * 2, Endian.little);
    h.setUint16(32, 2, Endian.little);
    h.setUint16(34, 16, Endian.little);
    str(36, 'data');
    h.setUint32(40, pcm.length, Endian.little);
    return (BytesBuilder()
          ..add(h.buffer.asUint8List())
          ..add(pcm))
        .takeBytes();
  }
}
