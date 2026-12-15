import 'dart:io';

import '../app_state.dart';
import 'ai_models.dart';
import 'http_json.dart';
import 'subscriptions.dart';

/// Uma IA encontrada neste computador.
class DiscoveredAi {
  DiscoveredAi({
    required this.sourceId,
    required this.label,
    required this.origin,
    required this.provider,
    required this.baseUrl,
    this.keyEnv = '',
    this.models = const [],
    this.ready = false,
    this.problem,
  });

  /// Identifica a origem (env:OPENAI_API_KEY, local:11434, app:lmstudio).
  final String sourceId;
  final String label;

  /// Onde foi achada, em palavras ("variável OPENAI_API_KEY", "Ollama na porta 11434").
  final String origin;
  final AiProvider provider;
  final String baseUrl;
  final String keyEnv;
  final List<String> models;

  /// Respondeu e tem modelos: pode conectar.
  final bool ready;

  /// Por que não está pronta (chave recusada, programa fechado…).
  final String? problem;

  /// Modelo escolhido por padrão.
  String? get suggestedModel => pickModel(provider, models);

  AiModelConfig toConfig({String? model}) => AiModelConfig(
        id: newId(),
        name: provider == AiProvider.subscription ? label : '$label · ${model ?? suggestedModel}',
        provider: provider,
        baseUrl: baseUrl,
        model: model ?? suggestedModel ?? '',
        keyEnv: keyEnv,
        sourceId: sourceId,
        lastOk: true,
      );
}

/// Chaves de API que costumam ficar em variáveis de ambiente.
const _cloudKeys = <(String, String, AiProvider, String)>[
  (
    'ANTHROPIC_API_KEY',
    'Claude',
    AiProvider.anthropic,
    'https://api.anthropic.com'
  ),
  ('OPENAI_API_KEY', 'GPT', AiProvider.openai, 'https://api.openai.com/v1'),
  (
    'GEMINI_API_KEY',
    'Gemini',
    AiProvider.gemini,
    'https://generativelanguage.googleapis.com/v1beta'
  ),
  (
    'GOOGLE_API_KEY',
    'Gemini',
    AiProvider.gemini,
    'https://generativelanguage.googleapis.com/v1beta'
  ),
  ('XAI_API_KEY', 'Grok', AiProvider.xai, 'https://api.x.ai/v1'),
  ('GROK_API_KEY', 'Grok', AiProvider.xai, 'https://api.x.ai/v1'),
  (
    'GROQ_API_KEY',
    'Groq',
    AiProvider.openaiCompatible,
    'https://api.groq.com/openai/v1'
  ),
  (
    'MISTRAL_API_KEY',
    'Mistral',
    AiProvider.openaiCompatible,
    'https://api.mistral.ai/v1'
  ),
  (
    'DEEPSEEK_API_KEY',
    'DeepSeek',
    AiProvider.openaiCompatible,
    'https://api.deepseek.com/v1'
  ),
  (
    'OPENROUTER_API_KEY',
    'OpenRouter',
    AiProvider.openaiCompatible,
    'https://openrouter.ai/api/v1'
  ),
];

/// Programas locais e as portas que eles usam por padrão.
const _localServers = <(int, String, AiProvider)>[
  (11434, 'Ollama', AiProvider.ollama),
  (1234, 'LM Studio', AiProvider.openaiCompatible),
  (1337, 'Jan', AiProvider.openaiCompatible),
  (8080, 'llama.cpp / LocalAI', AiProvider.openaiCompatible),
  (8000, 'vLLM', AiProvider.openaiCompatible),
  (5001, 'KoboldCpp', AiProvider.openaiCompatible),
  (5000, 'text-generation-webui', AiProvider.openaiCompatible),
  (4891, 'GPT4All', AiProvider.openaiCompatible),
];

/// Procura IAs neste computador: chaves de API nas variáveis de ambiente
/// e servidores locais rodando. Não lê arquivos de login de outros programas.
Future<List<DiscoveredAi>> discoverAi(
    {Map<String, String>? environment}) async {
  final env = environment ?? Platform.environment;
  final found = <Future<DiscoveredAi?>>[];

  // 1. Nuvem: chave já configurada pelo usuário numa variável de ambiente.
  final seenProviders = <String>{};
  for (final (variable, label, provider, url) in _cloudKeys) {
    final key = env[variable] ?? '';
    if (key.trim().isEmpty) continue;
    // GEMINI_API_KEY e GOOGLE_API_KEY apontam para o mesmo serviço: fica o primeiro.
    if (!seenProviders.add('$provider|$url')) continue;
    found.add(_checkCloud(variable, label, provider, url, key.trim()));
  }

  // 2. Local: servidores respondendo nas portas conhecidas.
  for (final (port, label, provider) in _localServers) {
    found.add(_checkLocal(port, label, provider));
  }

  final results = [
    for (final r in await Future.wait(found))
      if (r != null) r
  ];

  // 3. Programas instalados mas fechados.
  final running = results.map((r) => r.label).toSet();
  for (final (label, path) in _installedApps()) {
    if (!running.contains(label) &&
        FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) {
      results.add(DiscoveredAi(
        sourceId: 'app:${label.toLowerCase().replaceAll(' ', '')}',
        label: label,
        origin: 'instalado neste computador',
        provider:
            label == 'Ollama' ? AiProvider.ollama : AiProvider.openaiCompatible,
        baseUrl: label == 'Ollama'
            ? 'http://localhost:11434'
            : 'http://localhost:1234/v1',
        problem: label == 'LM Studio'
            ? 'Está fechado. Abra o LM Studio, ative o servidor local (aba Developer) e busque de novo.'
            : 'Está fechado. Abra o $label e busque de novo.',
      ));
    }
  }
  // 4. Assinaturas: o programa oficial (Claude Code, Codex, Gemini CLI,
  // Copilot CLI) instalado. Já entra ligado; quem desligar não volta sozinho.
  results.addAll(discoverSubscriptions());
  return results;
}

/// Os programas de assinatura instalados, prontos para conversar.
List<DiscoveredAi> discoverSubscriptions() {
  final finder = ToolFinder();
  return [
    for (final t in SubTool.values)
      if (finder.find(t) != null)
        DiscoveredAi(
          sourceId: subscriptionSource(t),
          label: t.modelName,
          origin: t.tool,
          provider: AiProvider.subscription,
          baseUrl: '',
          models: [t.name],
          ready: true,
        ),
  ];
}

Future<DiscoveredAi?> _checkCloud(String variable, String label,
    AiProvider provider, String url, String key) async {
  final cfg = AiModelConfig(
      id: 'probe',
      name: label,
      provider: provider,
      baseUrl: url,
      model: '',
      keyEnv: variable);
  try {
    final models = await AiClient(cfg).listModels();
    return DiscoveredAi(
      sourceId: 'env:$variable',
      label: label,
      origin: 'chave na variável $variable',
      provider: provider,
      baseUrl: url,
      keyEnv: variable,
      models: models,
      ready: models.isNotEmpty,
      problem: models.isEmpty
          ? 'A chave funciona, mas não há modelos disponíveis.'
          : null,
    );
  } catch (e) {
    return DiscoveredAi(
      sourceId: 'env:$variable',
      label: label,
      origin: 'chave na variável $variable',
      provider: provider,
      baseUrl: url,
      keyEnv: variable,
      problem: e is HttpFailure ? e.message : 'Não respondeu.',
    );
  }
}

Future<DiscoveredAi?> _checkLocal(
    int port, String label, AiProvider provider) async {
  final base = provider == AiProvider.ollama
      ? 'http://127.0.0.1:$port'
      : 'http://127.0.0.1:$port/v1';
  try {
    final r = await httpRequest(
      'GET',
      provider == AiProvider.ollama ? '$base/api/tags' : '$base/models',
      timeout: const Duration(seconds: 3),
      connectTimeout: const Duration(milliseconds: 600),
    );
    if (!r.ok) return null;
    final j = r.json;
    final models = provider == AiProvider.ollama
        ? [for (final m in (j['models'] as List)) m['name'] as String]
        : [for (final m in (j['data'] as List)) m['id'] as String];
    return DiscoveredAi(
      sourceId: 'local:$port',
      label: label,
      origin: 'rodando neste computador (porta $port)',
      provider: provider,
      baseUrl: base.replaceFirst('127.0.0.1', 'localhost'),
      models: models,
      ready: models.isNotEmpty,
      problem:
          models.isEmpty ? 'Está aberto, mas sem nenhum modelo baixado.' : null,
    );
  } catch (_) {
    return null; // porta fechada ou outro programa: ignora
  }
}

List<(String, String)> _installedApps() {
  final env = Platform.environment;
  if (Platform.isWindows) {
    final local = env['LOCALAPPDATA'] ?? '', home = env['USERPROFILE'] ?? '';
    return [
      ('Ollama', '$local\\Programs\\Ollama\\ollama.exe'),
      ('LM Studio', '$home\\.lmstudio'),
      ('Jan', '$local\\Programs\\jan\\Jan.exe'),
    ];
  }
  final home = env['HOME'] ?? '';
  return [
    ('Ollama', '/usr/local/bin/ollama'),
    ('LM Studio', '$home/.lmstudio'),
  ];
}

/// Escolhe um bom modelo padrão dentro da lista encontrada.
String? pickModel(AiProvider provider, List<String> models) {
  if (models.isEmpty) return null;
  String? best(bool Function(String) test) {
    final m = models.where(test).toList()..sort();
    return m.isEmpty ? null : m.last;
  }

  switch (provider) {
    case AiProvider.anthropic:
      if (models.contains('claude-opus-5-5')) return 'claude-opus-5-5';
      return best((m) => m.contains('opus')) ?? models.first;
    case AiProvider.openai:
      return best((m) =>
              RegExp(r'^gpt-\d').hasMatch(m) &&
              !m.contains('audio') &&
              !m.contains('realtime')) ??
          models.first;
    case AiProvider.gemini:
      return best((m) => m.contains('pro') && !m.contains('vision')) ??
          models.first;
    case AiProvider.xai:
      return best((m) =>
              m.startsWith('grok') &&
              !m.contains('image') &&
              !m.contains('vision')) ??
          models.first;
    case AiProvider.subscription:
      return models.first;
    case AiProvider.ollama:
    case AiProvider.openaiCompatible:
      // Evita modelos só de embeddings.
      return models.firstWhere((m) => !m.contains('embed'),
          orElse: () => models.first);
  }
}

/// Ordem de preferência para escolher o modelo ativo quando há vários.
int providerRank(AiProvider p) => switch (p) {
      AiProvider.anthropic => 0,
      AiProvider.openai => 1,
      AiProvider.gemini => 2,
      AiProvider.xai => 3,
      AiProvider.openaiCompatible => 4,
      AiProvider.ollama => 5,
      AiProvider.subscription => 6,
    };
