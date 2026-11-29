@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/ai/agent.dart';
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/ollama_manager.dart';
import 'package:stephanie/features/features.dart';
import 'package:stephanie/features/screen.dart';
import 'package:stephanie/knowledge/knowledge_base.dart';
import 'package:stephanie/knowledge/pdf_text.dart';
import 'package:stephanie/voice/neural_voices.dart';
import 'package:stephanie/voice/speech_to_text.dart';
import 'package:stephanie/voice/voices.dart';
import 'package:stephanie/voice/whisper_installer.dart';

/// Bateria real: baixa e instala de verdade, usa a internet, o Ollama e a
/// placa de vídeo. Só roda com STEPHANIE_LIVE=1 (ex.: STEPHANIE_LIVE=voz,sites).
void main() {
  final live = Platform.environment['STEPHANIE_LIVE'] ?? '';
  bool on(String part) => live == '1' || live.split(',').contains(part);
  void log(String s) => stdout.writeln('    → $s');
  const frase = 'Olá, eu sou a Stephanie, da Tech Lab. Você tem três tarefas pendentes hoje.';
  final out = Directory('${Directory.systemTemp.path}/stephanie_live')..createSync(recursive: true);

  test('Voz Kokoro (Dora): instala e fala', () async {
    final inst = NeuralVoiceInstaller();
    final sw = Stopwatch()..start();
    final cfg = await inst.install(kNeuralVoices.firstWhere((v) => v.id == 'kokoro-dora'));
    log('instalada em ${sw.elapsed.inSeconds} s');
    sw.reset();
    final wav = File('${out.path}/dora.wav');
    await VoiceEngine(cfg).synthesizeTo(frase, wav);
    log('1ª frase: ${sw.elapsedMilliseconds} ms, ${wav.lengthSync()} bytes');
    expect(wav.lengthSync(), greaterThan(100000));
    KokoroTts.shutdown();
  }, skip: !on('voz'), timeout: const Timeout(Duration(minutes: 15)));

  test('Voz Piper (Faber): instala e fala', () async {
    final cfg = await NeuralVoiceInstaller().install(kNeuralVoices.firstWhere((v) => v.id == 'piper-faber'));
    final sw = Stopwatch()..start();
    final wav = File('${out.path}/faber.wav');
    await VoiceEngine(cfg).synthesizeTo(frase, wav);
    log('${sw.elapsedMilliseconds} ms, ${wav.lengthSync()} bytes');
    expect(wav.lengthSync(), greaterThan(100000));
  }, skip: !on('voz'), timeout: const Timeout(Duration(minutes: 10)));

  test('Whisper na placa de vídeo: instala e transcreve a fala da Dora', () async {
    final wav = File('${out.path}/dora.wav');
    if (!wav.existsSync()) return markTestSkipped('rode antes o teste da voz');
    final model = WhisperInstaller.findModel(WhisperModelSize.small) ?? WhisperInstaller.findModel(WhisperModelSize.base);
    final cpuExe = File('${WhisperInstaller.folder.path}/Release/whisper-cli.exe');
    final inst = WhisperInstaller();
    final sw = Stopwatch()..start();
    final gpuExe = WhisperInstaller.findGpuExe() ?? await inst.installGpu();
    log('placa de vídeo instalada (${sw.elapsed.inSeconds} s): $gpuExe');
    final bytes = await wav.readAsBytes();
    Future<(String, int)> run(String exe) async {
      final e = SttEngine.resolve(
          SttConfig(provider: SttProvider.whisperLocal, whisperExe: exe, whisperModel: model!, language: 'pt'), const []);
      final t = Stopwatch()..start();
      final text = await e!.transcribe(bytes);
      return (text.trim(), t.elapsedMilliseconds);
    }

    if (cpuExe.existsSync()) {
      final (t, ms) = await run(cpuExe.path);
      log('processador: $ms ms → "$t"');
    }
    final (t, ms) = await run(gpuExe);
    log('placa de vídeo: $ms ms → "$t"');
    expect(t.toLowerCase(), contains('três tarefas pendentes'));
    expect(t, contains('Stephanie da Tech Lab'));
  }, skip: !on('whisper'), timeout: const Timeout(Duration(minutes: 30)));

  test('Sites reais: no ar, certificado vencido, certificado falso e domínio', () async {
    final ok = await probeSite(SiteConfig(id: '1', name: 'GitHub', url: 'https://github.com'));
    log(ok.describe(SiteConfig(id: '1', name: 'GitHub', url: 'https://github.com')));
    expect(ok.online, isTrue);
    expect(ok.sslDays, greaterThan(0));
    expect(ok.domainDays, greaterThan(30));
    final expired = await probeSite(SiteConfig(id: '2', name: 'Expirado', url: 'https://expired.badssl.com'));
    log(expired.describe(SiteConfig(id: '2', name: 'Expirado', url: 'https://expired.badssl.com')));
    expect(expired.online, isFalse);
    expect(expired.sslProblem, isNotNull);
    final selfSigned = await probeSite(SiteConfig(id: '3', name: 'Falso', url: 'https://self-signed.badssl.com'));
    log(selfSigned.describe(SiteConfig(id: '3', name: 'Falso', url: 'https://self-signed.badssl.com')));
    expect(selfSigned.sslProblem, isNotNull);
  }, skip: !on('sites'), timeout: const Timeout(Duration(minutes: 3)));

  test('Captura da tela', () async {
    // A captura é nativa (programa do app): fora do app não há como testar.
    final img = await captureScreen().catchError((_) => Uint8List(0));
    if (img.isEmpty) return markTestSkipped('a captura roda dentro do app (testada no app aberto)');
    File('${out.path}/tela.jpg').writeAsBytesSync(img);
    log('${img.length} bytes');
    expect(img.sublist(0, 2), [0xFF, 0xD8]); // JPEG
  }, skip: !on('tela'), timeout: const Timeout(Duration(minutes: 1)));

  test('PDF real (orçamento gerado pelo app)', () async {
    final dir = Directory('${Platform.environment['USERPROFILE']}/Documents/TechLab/Orçamentos');
    final pdf = dir.existsSync() ? dir.listSync().whereType<File>().where((f) => f.path.endsWith('.pdf')).firstOrNull : null;
    if (pdf == null) return markTestSkipped('nenhum orçamento em PDF');
    final own = PdfText.extractBytes(await pdf.readAsBytes());
    final tool = await PdfText.extract(pdf);
    log('leitor próprio: ${own.replaceAll('\n', ' | ').substring(0, own.length.clamp(0, 160))}');
    log('pdftotext: ${tool.replaceAll(RegExp(r'\s+'), ' ').substring(0, tool.length.clamp(0, 160))}');
    expect(own, contains('Orçamento'));
    expect(own, contains('Total'));
  }, skip: !on('pdf'));

  test('Ollama: busca por significado com nomic-embed-text', () async {
    final sw0 = Stopwatch()..start();
    await OllamaManager().pullOrThrow('embeddinggemma');
    log('embeddinggemma pronto em ${sw0.elapsed.inSeconds} s (baixado pelo app)');
    final emb = OllamaEmbedder();
    final kb = KnowledgeBase()..embedder = emb;
    kb
      ..addText('precos.md', 'Tabela: site institucional a partir de 1.450 euros; loja online a partir de 3.900 euros.')
      ..addText('suporte.md', 'O suporte técnico atende de segunda a sexta, das 9h às 18h, pelo WhatsApp.')
      ..addText('garantia.md', 'Os equipamentos têm garantia de 12 meses contra defeitos de fábrica.');
    await kb.embedAll();
    log('vetores: ${kb.embedded}/${kb.chunkCount} ${kb.embedError ?? ''}');
    expect(kb.embedError, isNull);
    for (final q in ['quanto fica fazer uma página da empresa?', 'até que horas posso pedir ajuda?', 'o aparelho estragou, cobre?']) {
      final h = (await kb.searchSmart(q, limit: 1)).first;
      log('"$q" → ${h.chunk.file} (significado ${(h.similarity! * 100).round()}%)');
    }
    expect((await kb.searchSmart('quanto fica fazer uma página da empresa?', limit: 1)).first.chunk.file, 'precos.md');
    expect((await kb.searchSmart('até que horas posso pedir ajuda?', limit: 1)).first.chunk.file, 'suporte.md');
  }, skip: !on('ollama'), timeout: const Timeout(Duration(minutes: 5)));

  test('Ollama pelo protocolo da OpenAI (/v1): conversa e ferramenta', () async {
    final model = Platform.environment['STEPHANIE_OLLAMA_MODEL'] ?? 'gemma4:latest';
    final client = AgentClient(AiModelConfig(
        id: 'o', name: 'o', provider: AiProvider.openaiCompatible, baseUrl: 'http://localhost:11434/v1', model: model));
    var called = false;
    final tool = ToolSpec(
        name: 'data_hora_atual',
        description: 'Data e hora atuais.',
        parameters: const {'type': 'object', 'properties': {}},
        run: (_) async {
          called = true;
          return '2026-11-30 10:15';
        });
    final msgs = [AgentMsg.user('Que horas são agora? Use a ferramenta.')];
    final sw = Stopwatch()..start();
    var text = '';
    for (var i = 0; i < 3; i++) {
      final r = await client.turn(msgs, system: 'Responda em português, curto.', tools: [tool], onText: (_) {});
      if (r.calls.isEmpty) {
        text = r.text;
        break;
      }
      msgs.add(AgentMsg.assistant(r.text, calls: r.calls, raw: r.raw));
      for (final c in r.calls) {
        msgs.add(AgentMsg.tool(c.id, c.name, await tool.run(c.args)));
      }
    }
    log('${sw.elapsed.inSeconds} s · ferramenta usada: $called · resposta: $text');
    expect(called, isTrue);
    expect(text, contains('10'));
  }, skip: !on('ollama'), timeout: const Timeout(Duration(minutes: 5)));

  test('Ollama com visão: descreve a captura da tela', () async {
    final model = Platform.environment['STEPHANIE_VISION_MODEL'] ?? 'gemma4:latest';
    final show = await HttpClient().postUrl(Uri.parse('http://localhost:11434/api/show'));
    show.headers.contentType = ContentType.json;
    show.write(jsonEncode({'model': model}));
    final info = jsonDecode(await (await show.close()).transform(utf8.decoder).join()) as Map;
    final caps = (info['capabilities'] as List?) ?? const [];
    log('capacidades de $model: $caps');
    if (!caps.contains('vision')) return markTestSkipped('$model não enxerga imagens');
    final img = File('${out.path}/tela.jpg');
    if (!img.existsSync()) return markTestSkipped('sem captura da tela salva');
    final client = AgentClient(AiModelConfig(
        id: 'v', name: 'v', provider: AiProvider.ollama, baseUrl: 'http://localhost:11434', model: model));
    final sw = Stopwatch()..start();
    final r = await client.turn([
      AgentMsg.user('Em uma frase: que programa aparece nesta captura de tela?',
          images: [AgentImage.fromBytes(img.readAsBytesSync())])
    ], system: 'Responda em português.', onText: (_) {});
    log('${sw.elapsed.inSeconds} s → ${r.text.trim()}');
    expect(r.text.trim(), isNotEmpty);
  }, skip: !on('visao'), timeout: const Timeout(Duration(minutes: 8)));
}
