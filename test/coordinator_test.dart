import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/tools.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/features/features.dart';
import 'package:stephanie/system/hardware.dart';
import 'package:stephanie/system/migration.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

AiModelConfig _local(String id) => AiModelConfig(
    id: id, name: 'Ollama · $id', provider: AiProvider.ollama, baseUrl: 'http://localhost:11434', model: id);
AiModelConfig _cloud(String id) => AiModelConfig(
    id: id, name: 'Claude', provider: AiProvider.anthropic, baseUrl: AiProvider.anthropic.defaultBaseUrl, model: id, apiKey: 'sk-secreta-123');

void main() {
  test('Coordenadora: modelo local + modelo forte na nuvem = conversa e delega, com poucas ferramentas', () {
    final app = _offline()
      ..addModel(_local('llama3.2:1b'))
      ..addModel(_cloud('claude-opus-5-5'))
      ..setActiveModel('llama3.2:1b');
    final f = app.features;
    // Modelo pequeno (1b) fica com o conjunto enxuto mesmo sem modelo forte.
    expect(f.coordinatorMode, isTrue);
    // Um modelo local grande, sem modelo forte, faz tudo sozinho.
    final big = _offline()
      ..addModel(_local('qwen3:14b'))
      ..setActiveModel('qwen3:14b');
    expect(big.features.coordinatorMode, isFalse);
    expect(Features.isSmallModel(_local('llama3.2:1b')), isTrue);
    expect(Features.isSmallModel(_local('deepseek-r1:1.5b')), isTrue);
    expect(Features.isSmallModel(_local('gemma3:270m')), isTrue);
    expect(Features.isSmallModel(_local('qwen3:8b')), isFalse);
    expect(Features.isSmallModel(_local('gemma4')), isFalse);
    f.heavyModelId = 'claude-opus-5-5';
    expect(f.coordinatorMode, isTrue);
    final names = buildTools(app).map((t) => t.name).toSet();
    expect(names, containsAll(['delegar_ao_projeto', 'adicionar_tarefa', 'data_hora_atual']));
    expect(names, isNot(contains('executar_no_servidor'))); // pesado: delega
    // Poucas ferramentas (+ as de mexer no próprio software e criar agentes).
    expect(names, containsAll(['alterar_configuracao', 'criar_projeto', 'criar_agente']));
    expect(names.length, lessThanOrEqualTo(18));
    // O projeto embutido "Geral" usa o modelo forte.
    expect(f.delegationTargets.single.name, 'Geral');
    expect(f.projectModel(f.generalProject)!.id, 'claude-opus-5-5');
    // Projetos sem modelo próprio também usam o forte.
    final pr = app.chat.addProject('Site');
    expect(f.projectModel(pr)!.id, 'claude-opus-5-5');
    // E o modelo forte trabalha com as ferramentas completas.
    expect(buildTools(app, project: pr).map((t) => t.name), contains('executar_no_servidor'));

    f.assistantRole = 'full';
    expect(f.coordinatorMode, isFalse);
    expect(buildTools(app).map((t) => t.name), contains('executar_no_servidor'));
    // Com a Stephanie na nuvem, o automático faz tudo.
    f.assistantRole = 'auto';
    app.setActiveModel('claude-opus-5-5');
    expect(f.coordinatorMode, isFalse);
  });

  test('Recomendação de modelo local conforme o computador', () {
    expect(adviseLocalModel(const HardwareProfile(ramGb: 4, cores: 4)).model, isNull);
    expect(adviseLocalModel(const HardwareProfile(ramGb: 8, cores: 4)).model, 'llama3.2:1b');
    expect(adviseLocalModel(const HardwareProfile(ramGb: 16, cores: 16, gpu: 'RTX 3050', vramGb: 4)).model, 'llama3.2:3b');
    expect(adviseLocalModel(const HardwareProfile(ramGb: 16, cores: 8, gpu: 'RTX 4070', vramGb: 12)).model, 'qwen3:8b');
    expect(adviseLocalModel(const HardwareProfile(ramGb: 64, cores: 24)).model, 'qwen3:8b');
  });

  test('Levar para outro computador: sem segredos, caminhos do usuário ajustados', () async {
    final here = await Directory.systemTemp.createTemp('mig_here');
    final there = await Directory.systemTemp.createTemp('mig_there');
    // Pasta do usuário e o marcador que a substitui, conforme o sistema.
    final win = Platform.isWindows;
    final appData = win ? Platform.environment['APPDATA']! : Platform.environment['HOME']!;
    final sep = win ? '\\' : '/';
    final token = win ? '%APPDATA%' : r'$HOME';
    String json(String s) => s.replaceAll('\\', '\\\\'); // como o caminho aparece no JSON
    try {
      final app = _offline()
        ..addModel(_cloud('claude-opus-5-5'))
        ..setAssistantName('Stephanie');
      app.features.memory.remember('O Raspberry fica na loja.');
      app.chat.addProject('Site', folder: '$appData${sep}TechLab${sep}Site');
      app.addKnowledgeFolder('$appData${sep}Docs');
      File('${here.path}/conversations.json').writeAsStringSync(jsonEncode({
        'projects': [for (final p in app.chat.projects) p.toJson()],
        'conversations': [],
      }));
      Migration.baseOverride = here;
      final file = await Migration.export(app, into: here);
      final text = file.readAsStringSync();
      expect(text, isNot(contains('sk-secreta-123')));
      expect(text, contains(json('$token${sep}Docs'))); // caminho vira marcador
      expect(text, isNot(contains(json(appData))));
      expect(text, contains('O Raspberry fica na loja.'));

      Migration.baseOverride = there;
      final info = await Migration.inspect(file);
      expect(info['version'], kAppVersion);
      await Migration.import(file);
      final s = jsonDecode(File('${there.path}/settings.json').readAsStringSync()) as Map;
      expect(s['knowledgeFolders'], ['$appData${sep}Docs']); // volta com a pasta deste usuário
      expect((s['models'] as List).single['apiKey'], ''); // chave tem que ser digitada de novo
      final c = jsonDecode(File('${there.path}/conversations.json').readAsStringSync()) as Map;
      expect((c['projects'] as List).single['folder'], '$appData${sep}TechLab${sep}Site');
      await expectLater(Migration.inspect(File('${here.path}/conversations.json')), throwsA(isA<FormatException>()));
    } finally {
      Migration.baseOverride = null;
      here.deleteSync(recursive: true);
      there.deleteSync(recursive: true);
    }
  });
}
