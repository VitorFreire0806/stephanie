import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../ai/ai_models.dart';
import '../ai/http_json.dart';
import 'whisper_installer.dart';

/// Quem transforma a fala do microfone em texto.
enum SttProvider { auto, windows, openai, groq, whisperLocal, openaiCompatible }

extension SttProviderInfo on SttProvider {
  String get label => switch (this) {
        SttProvider.auto => 'Automático',
        SttProvider.windows => 'Fala do Windows',
        SttProvider.openai => 'OpenAI (Whisper)',
        SttProvider.groq => 'Groq (Whisper)',
        SttProvider.whisperLocal => 'whisper.cpp (local)',
        SttProvider.openaiCompatible => 'Servidor compatível',
      };

  String get help => switch (this) {
        SttProvider.auto =>
          'Usa o que estiver disponível: o whisper.cpp local, se configurado; senão a chave da '
              'OpenAI ou do Groq (de um modelo conectado ou da variável de ambiente); senão a fala '
              'do próprio Windows.',
        SttProvider.windows =>
          'Reconhecimento de fala que já vem no Windows: gratuito, sem chave e sem download. '
              'Usa o pacote de fala do idioma (Configurações do Windows > Hora e idioma > Fala).',
        SttProvider.openai =>
          'Transcrição da OpenAI. Usa a chave do modelo GPT conectado, a variável OPENAI_API_KEY '
              'ou a chave digitada aqui.',
        SttProvider.groq =>
          'Whisper do Groq, muito rápido e com cota gratuita. Chave em console.groq.com > API Keys '
              '(ou variável GROQ_API_KEY).',
        SttProvider.whisperLocal =>
          'Roda no computador, sem internet. Baixe o whisper.cpp (github.com/ggml-org/whisper.cpp/releases, '
              'arquivo whisper-bin-x64.zip) e um modelo, por exemplo ggml-small.bin '
              '(huggingface.co/ggerganov/whisper.cpp). Informe os dois caminhos.',
        SttProvider.openaiCompatible =>
          'Qualquer servidor com o endpoint /audio/transcriptions da OpenAI, como '
              'faster-whisper-server, LocalAI ou Speaches.',
      };
}

class SttConfig {
  const SttConfig({
    this.provider = SttProvider.auto,
    this.apiKey = '',
    this.baseUrl = '',
    this.model = '',
    this.whisperExe = '',
    this.whisperModel = '',
    this.language = 'pt',
  });

  final SttProvider provider;
  final String apiKey;
  final String baseUrl;
  final String model;
  final String whisperExe;
  final String whisperModel;

  /// Código do idioma falado (pt, en, es…).
  final String language;

  SttConfig copyWith({
    SttProvider? provider,
    String? apiKey,
    String? baseUrl,
    String? model,
    String? whisperExe,
    String? whisperModel,
    String? language,
  }) =>
      SttConfig(
        provider: provider ?? this.provider,
        apiKey: apiKey ?? this.apiKey,
        baseUrl: baseUrl ?? this.baseUrl,
        model: model ?? this.model,
        whisperExe: whisperExe ?? this.whisperExe,
        whisperModel: whisperModel ?? this.whisperModel,
        language: language ?? this.language,
      );

  Map<String, dynamic> toJson(String Function(String) protect) => {
        'provider': provider.name,
        'apiKey': protect(apiKey),
        'baseUrl': baseUrl,
        'model': model,
        'whisperExe': whisperExe,
        'whisperModel': whisperModel,
        'language': language,
      };

  factory SttConfig.fromJson(
          Map<String, dynamic> j, String Function(String) reveal) =>
      SttConfig(
        provider: SttProvider.values.firstWhere((p) => p.name == j['provider'],
            orElse: () => SttProvider.auto),
        apiKey: reveal(j['apiKey'] as String? ?? ''),
        baseUrl: j['baseUrl'] as String? ?? '',
        model: j['model'] as String? ?? '',
        whisperExe: j['whisperExe'] as String? ?? '',
        whisperModel: j['whisperModel'] as String? ?? '',
        language: j['language'] as String? ?? 'pt',
      );
}

/// Motor já resolvido: qual serviço, com qual chave.
class SttEngine {
  const SttEngine({
    required this.provider,
    required this.description,
    this.apiKey = '',
    this.baseUrl = '',
    this.model = '',
    this.whisperExe = '',
    this.whisperModel = '',
    this.language = 'pt',
  });

  final SttProvider provider;

  /// Texto curto para a tela ("OpenAI, chave do modelo GPT conectado").
  final String description;
  final String apiKey;
  final String baseUrl;
  final String model;
  final String whisperExe;
  final String whisperModel;
  final String language;

  /// Escolhe o motor a partir da configuração, dos modelos conectados e das
  /// variáveis de ambiente. Devolve null se não houver nenhum disponível.
  static SttEngine? resolve(SttConfig c, List<AiModelConfig> models,
      {Map<String, String>? environment,
      String? installedExe,
      String? installedModel}) {
    final env = environment ?? Platform.environment;
    String keyFrom(AiProvider p, String host, String variable) {
      for (final m in models) {
        if (m.provider == p &&
            m.url.contains(host) &&
            m.effectiveKey.isNotEmpty) {
          return m.effectiveKey;
        }
      }
      return env[variable] ?? '';
    }

    SttEngine? local() {
      // Caminhos digitados ou o whisper.cpp instalado pelo próprio app.
      final exe = c.whisperExe.isNotEmpty
          ? c.whisperExe
          : (installedExe ?? WhisperInstaller.findExe());
      final model = c.whisperModel.isNotEmpty
          ? c.whisperModel
          : (installedModel ??
              WhisperInstaller.findModel(WhisperModelSize.small) ??
              WhisperInstaller.findModel(WhisperModelSize.base));
      return exe != null && model != null && exe.isNotEmpty && model.isNotEmpty
          ? SttEngine(
              provider: SttProvider.whisperLocal,
              description: 'whisper.cpp local',
              whisperExe: exe,
              whisperModel: model,
              language: c.language)
          : null;
    }

    SttEngine? openai() {
      final k = c.apiKey.isNotEmpty && c.provider == SttProvider.openai
          ? c.apiKey
          : keyFrom(AiProvider.openai, 'api.openai.com', 'OPENAI_API_KEY');
      return k.isEmpty
          ? null
          : SttEngine(
              provider: SttProvider.openai,
              description: 'OpenAI Whisper',
              apiKey: k,
              baseUrl: 'https://api.openai.com/v1',
              model: c.model.isNotEmpty && c.provider == SttProvider.openai
                  ? c.model
                  : 'whisper-1',
              language: c.language);
    }

    SttEngine? groq() {
      final k = c.apiKey.isNotEmpty && c.provider == SttProvider.groq
          ? c.apiKey
          : keyFrom(AiProvider.openaiCompatible, 'groq.com', 'GROQ_API_KEY');
      return k.isEmpty
          ? null
          : SttEngine(
              provider: SttProvider.groq,
              description: 'Groq Whisper',
              apiKey: k,
              baseUrl: 'https://api.groq.com/openai/v1',
              model: c.model.isNotEmpty && c.provider == SttProvider.groq
                  ? c.model
                  : 'whisper-large-v3-turbo',
              language: c.language);
    }

    SttEngine? windows() => Platform.isWindows
        ? SttEngine(
            provider: SttProvider.windows,
            description: 'fala do Windows',
            language: windowsLanguage(c.language))
        : null;

    switch (c.provider) {
      case SttProvider.auto:
        return local() ?? openai() ?? groq() ?? windows();
      case SttProvider.windows:
        return windows();
      case SttProvider.openai:
        return openai();
      case SttProvider.groq:
        return groq();
      case SttProvider.whisperLocal:
        return local();
      case SttProvider.openaiCompatible:
        return c.baseUrl.isEmpty
            ? null
            : SttEngine(
                provider: SttProvider.openaiCompatible,
                description: 'servidor compatível',
                apiKey: c.apiKey,
                baseUrl: c.baseUrl.replaceAll(RegExp(r'/+$'), ''),
                model: c.model.isEmpty ? 'whisper-1' : c.model,
                language: c.language);
    }
  }

  /// O Windows usa códigos completos (pt-BR); "pt" vira o padrão do idioma.
  static String windowsLanguage(String code) {
    final c = code.trim();
    if (c.contains('-')) return c;
    return const {
          'pt': 'pt-BR',
          'en': 'en-US',
          'es': 'es-ES',
          'fr': 'fr-FR',
          'it': 'it-IT',
          'de': 'de-DE'
        }[c] ??
        'pt-BR';
  }

  /// Usa o microfone por conta própria (não recebe arquivos de áudio).
  bool get listensDirectly => provider == SttProvider.windows;

  /// Transforma o áudio WAV em texto.
  Future<String> transcribe(Uint8List wav) async {
    if (listensDirectly) {
      throw StateError('A fala do Windows ouve o microfone diretamente.');
    }
    if (provider == SttProvider.whisperLocal) return _whisperCpp(wav);

    final boundary = 'stephanie${math.Random().nextInt(1 << 30)}';
    final body = BytesBuilder();
    void field(String name, String value) {
      body.add(utf8.encode(
          '--$boundary\r\nContent-Disposition: form-data; name="$name"\r\n\r\n$value\r\n'));
    }

    field('model', model);
    if (language.isNotEmpty) field('language', language);
    field('response_format', 'json');
    body.add(utf8.encode(
        '--$boundary\r\nContent-Disposition: form-data; name="file"; filename="fala.wav"\r\n'
        'Content-Type: audio/wav\r\n\r\n'));
    body.add(wav);
    body.add(utf8.encode('\r\n--$boundary--\r\n'));

    final r = await httpRequest(
      'POST',
      '$baseUrl/audio/transcriptions',
      headers: {
        if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
        'Content-Type': 'multipart/form-data; boundary=$boundary',
      },
      bytesBody: body.takeBytes(),
      timeout: const Duration(minutes: 2),
    );
    if (r.status == 401 || r.status == 403) {
      throw HttpFailure(
          'Chave recusada pelo serviço de transcrição (${r.status}).');
    }
    if (!r.ok) throw HttpFailure(r.errorMessage);
    return (r.json['text'] as String? ?? '').trim();
  }

  /// Nomes que o whisper deve escrever certo (só ASCII: o programa lê os
  /// argumentos na página de código do Windows).
  static String vocabulary = 'Stephanie, Tech Lab.';

  Future<String> _whisperCpp(Uint8List wav) async {
    if (!File(whisperExe).existsSync()) {
      throw const HttpFailure(
          'Programa do whisper.cpp não encontrado nesse caminho.');
    }
    if (!File(whisperModel).existsSync()) {
      throw const HttpFailure('Modelo do whisper.cpp (.bin) não encontrado.');
    }
    final dir = await Directory.systemTemp.createTemp('stephanie_stt');
    try {
      final input = File('${dir.path}${Platform.pathSeparator}fala.wav');
      await input.writeAsBytes(wav);
      final outBase = '${dir.path}${Platform.pathSeparator}texto';
      final r = await Process.run(whisperExe, [
        '-m',
        whisperModel,
        '-f',
        input.path,
        if (language.isNotEmpty) ...['-l', language],
        // Dica de vocabulário: sem ela, sai "Stefanie da Teslab".
        if (vocabulary.isNotEmpty) ...['--prompt', vocabulary],
        '-nt',
        '-otxt',
        '-of',
        outBase,
      ]);
      final out = File('$outBase.txt');
      if (r.exitCode != 0 || !out.existsSync()) {
        final err = (r.stderr as String).trim().split('\n').last;
        throw HttpFailure('O whisper.cpp não conseguiu transcrever. $err');
      }
      return (await out.readAsString()).replaceAll(RegExp(r'\s+'), ' ').trim();
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }
}
