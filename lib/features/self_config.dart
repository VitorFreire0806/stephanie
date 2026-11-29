import 'package:material_ui/material_ui.dart' show Color;

import '../ai/agent.dart';
import '../ai/ai_models.dart';
import '../ai/chat_session.dart';
import '../ai/tools.dart' show buildTools;
import '../app_state.dart';
import '../i18n/i18n.dart';
import '../settings/settings_dialog.dart' show applyDesktopSettings;
import '../system/desktop_shell.dart';
import '../theme.dart';

/// O caminho para a assistente mexer no próprio software, conversando:
/// trocar idioma, tema, voz, modelos e o resto das configurações, e criar
/// projetos com agentes que trabalham ao mesmo tempo. Funciona com qualquer
/// modelo que use ferramentas (é só JSON Schema).
List<ToolSpec> selfConfigTools(AppController app) {
  final f = app.features;

  AiModelConfig? findModel(String q) {
    final t = q.toLowerCase().trim();
    if (t.isEmpty) return null;
    return app.models.where((m) => m.name.toLowerCase() == t || m.model.toLowerCase() == t).firstOrNull ??
        app.models
            .where((m) => m.name.toLowerCase().contains(t) || m.model.toLowerCase().contains(t))
            .firstOrNull;
  }

  Project? findProject(String q) {
    final t = q.toLowerCase().trim();
    final all = app.chat.projects;
    return all.where((p) => p.name.toLowerCase() == t).firstOrNull ??
        all.where((p) => p.name.toLowerCase().contains(t) || t.contains(p.name.toLowerCase())).firstOrNull;
  }

  bool? yes(String v) {
    final t = v.toLowerCase().trim();
    if (const {'sim', 'true', 'ligar', 'ligado', 'liga', 'on', 'yes', 'ativar', 'ativo', '1', 'sí', 'si', 'oui'}.contains(t)) {
      return true;
    }
    if (const {'não', 'nao', 'false', 'desligar', 'desligado', 'desliga', 'off', 'no', 'desativar', '0', 'non'}.contains(t)) {
      return false;
    }
    return null;
  }

  String modelsList() => app.models.isEmpty ? 'nenhum' : app.models.map((m) => '${m.name} (${m.model})').join(', ');

  Future<String> agentWork(Project p, Conversation agent, String task) async {
    final model = app.models.where((m) => m.id == agent.modelId).firstOrNull ?? f.projectModel(p);
    if (model == null) return 'Nenhum modelo de IA conectado para o agente ${agent.agentName}.';
    final answer = await app.chat.delegate(
      p,
      task,
      model: model,
      assistantName: app.assistantName,
      workerTools: () => buildTools(app, project: p),
      workerContext: app.conversationContext,
      agent: agent,
    );
    return 'Agente ${agent.agentName} (projeto ${p.name}, modelo ${model.name}):\n$answer';
  }

  const settingNames = [
    'idioma', 'tema', 'cor', 'nome', 'modelo_principal', 'modelo_pesado', 'papel', 'voz',
    'modo_conversa', 'alertas', 'falar_alertas', 'resumo_do_dia', 'horario_resumo', 'memoria',
    'guardar_memoria_sozinha', 'atalho', 'bandeja', 'fechar_para_bandeja', 'salvar_conversas',
    'interromper_falando',
  ];

  Future<String> change(String key, String value) async {
    final v = value.trim();
    switch (key) {
      case 'idioma':
        final l = AppLanguageInfo.parse(v);
        if (l == null) return 'Idioma "$v" não existe. Idiomas: ${AppLanguage.values.map((x) => x.nativeName).join(', ')}.';
        app.setLanguage(l);
        return 'Idioma trocado para ${l.nativeName}. A partir de agora responda em ${l.promptName}.';
      case 'tema':
        final t = v.toLowerCase();
        final theme = t.contains('clar') || t.contains('light') || t.contains('branc')
            ? StephanieTheme.claro
            : t.contains('lim') || t.contains('verde')
                ? StephanieTheme.limao
                : t.contains('verm') || t.contains('red')
                    ? StephanieTheme.vermelho
                    : t.contains('azul') || t.contains('blue')
                        ? StephanieTheme.azul
                        : t.contains('person') || t.contains('custom') || t.contains('rosa') || t.contains('cor')
                            ? StephanieTheme.personalizado
                            : null;
        if (theme == null) return 'Tema "$v" não existe. Temas: claro, limão, vermelho, azul, personalizado.';
        app.setTheme(theme);
        return 'Tema trocado para ${theme.name}.';
      case 'cor':
        final c = parseColor(v);
        if (c == null) return 'Não entendi a cor "$v". Use um nome (rosa, roxo, laranja…) ou #RRGGBB.';
        app.setCustomColor(c);
        return 'Tema personalizado com a cor #${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}.';
      case 'nome':
        if (v.isEmpty) return 'Diga o nome novo.';
        app.setAssistantName(v);
        return 'Agora meu nome é ${app.assistantName}.';
      case 'modelo_principal':
        final m = findModel(v);
        if (m == null) return 'Modelo "$v" não está conectado. Modelos: ${modelsList()}.';
        app.setActiveModel(m.id);
        return 'Modelo principal agora é ${m.name}.';
      case 'modelo_pesado':
        if (yes(v) == false || v.toLowerCase() == 'nenhum') {
          f.update((x) => x.heavyModelId = null);
          return 'Sem modelo pesado.';
        }
        final m = findModel(v);
        if (m == null) return 'Modelo "$v" não está conectado. Modelos: ${modelsList()}.';
        f.update((x) => x.heavyModelId = m.id);
        return 'Modelo pesado (trabalho difícil e projetos) agora é ${m.name}.';
      case 'papel':
        final t = v.toLowerCase();
        final role = t.contains('coord') ? 'coordinator' : t.contains('full') || t.contains('sozinha') || t.contains('tudo') ? 'full' : t.contains('auto') ? 'auto' : null;
        if (role == null) return 'Papéis: automático, coordenadora, faz tudo sozinha.';
        f.update((x) => x.assistantRole = role);
        return 'Papel: $role.';
      case 'voz':
        final t = v.toLowerCase();
        final voice = app.voices.where((x) => x.name.toLowerCase() == t).firstOrNull ??
            app.voices.where((x) => x.name.toLowerCase().contains(t) || x.voice.toLowerCase().contains(t)).firstOrNull;
        if (voice == null) return 'Voz "$v" não existe. Vozes: ${app.voices.map((x) => x.name).join(', ')}.';
        app.setActiveVoice(voice.id);
        return 'Voz trocada para ${voice.name}.';
      case 'modo_conversa':
        final b = yes(v);
        if (b == null) return 'Use sim ou não.';
        if (app.voiceConversation != b) app.toggleConversation();
        return b ? 'Modo conversa ligado: respondo falando.' : 'Modo conversa desligado.';
      case 'alertas':
        final b = yes(v);
        if (b == null) return 'Use sim ou não.';
        app.setAlertsEnabled(b);
        return b ? 'Avisos ligados.' : 'Avisos desligados.';
      case 'falar_alertas':
        final b = yes(v);
        if (b == null) return 'Use sim ou não.';
        app.setSpeakAlerts(b);
        return b ? 'Vou falar os avisos.' : 'Não vou mais falar os avisos.';
      case 'resumo_do_dia':
        final b = yes(v);
        if (b == null) return 'Use sim ou não.';
        f.update((x) => x.briefingEnabled = b);
        return b ? 'Resumo do dia ligado.' : 'Resumo do dia desligado.';
      case 'horario_resumo':
        final m = RegExp(r'(\d{1,2})\s*(?:[:hH]\s*(\d{1,2}))?').firstMatch(v);
        final h = int.tryParse(m?[1] ?? '');
        final min = int.tryParse(m?[2] ?? '0') ?? 0;
        if (h == null || h > 23 || min > 59) return 'Horário inválido. Use HH:MM.';
        f.update((x) => x
          ..briefingEnabled = true
          ..briefingHour = h
          ..briefingMinute = min);
        return 'Resumo do dia às ${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}.';
      case 'memoria':
        final b = yes(v);
        if (b == null) return 'Use sim ou não.';
        f.memory.setEnabled(b);
        return b ? 'Memória ligada.' : 'Memória desligada.';
      case 'guardar_memoria_sozinha':
        final b = yes(v);
        if (b == null) return 'Use sim ou não.';
        f.memory.configure(autoSave: b);
        return b ? 'Vou guardar sozinha o que for importante.' : 'Só guardo quando você pedir (em Configurações > Memória).';
      case 'atalho':
        final t = v.toLowerCase().replaceAll(' ', '');
        final h = kHotkeys.where((x) => x.id == t || x.label.toLowerCase().replaceAll(' ', '') == t).firstOrNull ??
            (yes(v) == false || t.contains('sem') || t.contains('nenhum') ? hotkeyById('none') : null);
        if (h == null) return 'Atalhos: ${kHotkeys.map((x) => x.label).join(', ')}.';
        f.update((x) => x.hotkey = h.id);
        final ok = await applyDesktopSettings(app);
        return ok ? 'Atalho: ${h.label}.' : '${h.label} já é usado por outro programa; escolha outro.';
      case 'bandeja':
      case 'fechar_para_bandeja':
        final b = yes(v);
        if (b == null) return 'Use sim ou não.';
        f.update((x) => key == 'bandeja' ? x.trayEnabled = b : x.closeToTray = b);
        await applyDesktopSettings(app);
        return 'Pronto.';
      case 'salvar_conversas':
        final b = yes(v);
        if (b == null) return 'Use sim ou não.';
        app.setSaveConversations(b);
        return b ? 'As conversas ficam salvas.' : 'As conversas não serão mais salvas.';
      case 'interromper_falando':
        final b = yes(v);
        if (b == null) return 'Use sim ou não.';
        f.update((x) => x.bargeIn = b);
        return b ? 'Pode falar por cima que eu paro.' : 'Não paro mais quando você fala por cima.';
    }
    return 'Configuração "$key" não existe. Configurações: ${settingNames.join(', ')}.';
  }

  return [
    ToolSpec(
      name: 'ver_configuracoes',
      description: 'Mostra as configurações atuais do próprio software (idioma, tema, nome, modelos, voz, avisos…).',
      parameters: _obj({}),
      run: (_) async => [
        'idioma: ${app.language.nativeName}',
        'tema: ${app.theme.name}${app.theme == StephanieTheme.personalizado ? ' (cor #${(app.customColor.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')})' : ''}',
        'nome: ${app.assistantName}',
        'modelo_principal: ${app.activeModel?.name ?? 'nenhum'}',
        'modelo_pesado: ${f.heavyModel?.name ?? 'nenhum'}',
        'papel: ${f.assistantRole}',
        'voz: ${app.voices.where((v) => v.id == app.activeVoiceId).firstOrNull?.name ?? 'padrão'}',
        'modo_conversa: ${app.voiceConversation ? 'sim' : 'não'}',
        'alertas: ${app.alertsEnabled ? 'sim' : 'não'} · falar_alertas: ${app.speakAlerts ? 'sim' : 'não'}',
        'resumo_do_dia: ${f.briefingEnabled ? 'sim, às ${f.briefingHour}:${f.briefingMinute.toString().padLeft(2, '0')}' : 'não'}',
        'memoria: ${f.memory.enabled ? 'sim' : 'não'} (${f.memory.facts.length} fatos) · guardar_memoria_sozinha: ${f.memory.autoSave ? 'sim' : 'não'}',
        'atalho: ${hotkeyById(f.hotkey).label} · bandeja: ${f.trayEnabled ? 'sim' : 'não'} · fechar_para_bandeja: ${f.closeToTray ? 'sim' : 'não'}',
        'salvar_conversas: ${app.saveConversations ? 'sim' : 'não'} · interromper_falando: ${f.bargeIn ? 'sim' : 'não'}',
        'modelos conectados: ${modelsList()}',
        'vozes: ${app.voices.map((v) => v.name).join(', ')}',
      ].join('\n'),
    ),
    ToolSpec(
      name: 'alterar_configuracao',
      description:
          'Muda uma configuração do próprio software quando a pessoa pede ("muda para inglês", "tema claro", '
          '"cor roxa", "usa o Claude como modelo pesado", "desliga os avisos"). Para mudar várias, chame várias vezes.',
      parameters: _obj({
        'configuracao': {'type': 'string', 'enum': settingNames, 'description': 'Qual configuração.'},
        'valor': _str('Valor novo: idioma (ex.: English, Español), tema (claro, limão, vermelho, azul, personalizado), '
            'cor (rosa, roxo ou #RRGGBB), nome de modelo ou voz, horário HH:MM, ou sim/não.'),
      }, ['configuracao', 'valor']),
      run: (a) => change('${a['configuracao']}', '${a['valor'] ?? ''}'),
    ),
    ToolSpec(
      name: 'criar_projeto',
      description: 'Cria um projeto (aparece no painel Projetos). Depois dá para criar agentes nele com criar_agente.',
      parameters: _obj({
        'nome': _str('Nome do projeto.'),
        'modelo': _str('Modelo de IA do projeto (opcional; padrão: o modelo pesado).'),
        'pasta': _str('Pasta própria no computador (opcional; padrão: a pasta central).'),
        'instrucoes': _str('Instruções do projeto, lembradas em toda conversa dele (opcional).'),
      }, ['nome']),
      run: (a) async {
        final name = '${a['nome']}'.trim();
        final existing = findProject(name);
        if (existing != null && existing.name.toLowerCase() == name.toLowerCase()) {
          return 'O projeto ${existing.name} já existe.';
        }
        final p = app.chat.addProject(name, folder: '${a['pasta'] ?? ''}', notes: '${a['instrucoes'] ?? ''}');
        final mq = '${a['modelo'] ?? ''}';
        final m = findModel(mq);
        if (m != null) {
          p.modelId = m.id;
          app.chat.updateProject(p);
        }
        return 'Projeto ${p.name} criado (modelo: ${f.projectModel(p)?.name ?? 'nenhum'}).'
            '${mq.isNotEmpty && m == null ? ' O modelo "$mq" não está conectado; ficou o padrão.' : ''}';
      },
    ),
    ToolSpec(
      name: 'criar_agente',
      description:
          'Cria um agente (um chat com nome e missão) dentro de um projeto e já coloca ele para trabalhar. '
          'Para vários agentes trabalharem AO MESMO TEMPO, chame esta ferramenta várias vezes na mesma resposta. '
          'Escreva a missão completa: o agente não vê esta conversa. Devolve o primeiro resultado do agente.',
      parameters: _obj({
        'projeto': _str('Nome do projeto (crie antes com criar_projeto, se não existir).'),
        'nome': _str('Nome curto do agente (ex.: Pesquisador, Redator).'),
        'missao': _str('O que o agente deve fazer, com todo o contexto.'),
        'modelo': _str('Modelo de IA do agente (opcional; padrão: o do projeto).'),
      }, ['projeto', 'nome', 'missao']),
      timeout: const Duration(minutes: 20),
      run: (a) async {
        final p = findProject('${a['projeto']}');
        if (p == null) {
          return 'Projeto "${a['projeto']}" não existe. Crie com criar_projeto. Projetos: ${app.chat.projects.map((x) => x.name).join(', ')}.';
        }
        final m = findModel('${a['modelo'] ?? ''}');
        final agent = app.chat.addAgent(p, '${a['nome']}', '${a['missao']}', modelId: m?.id);
        return agentWork(p, agent, '${a['missao']}');
      },
    ),
    ToolSpec(
      name: 'delegar_ao_agente',
      description: 'Manda uma tarefa nova para um agente que já existe num projeto (ele lembra o que já fez).',
      parameters: _obj({
        'projeto': _str('Nome do projeto.'),
        'agente': _str('Nome do agente.'),
        'tarefa': _str('A tarefa, com todo o contexto.'),
      }, ['projeto', 'agente', 'tarefa']),
      timeout: const Duration(minutes: 20),
      run: (a) async {
        final p = findProject('${a['projeto']}');
        if (p == null) return 'Projeto "${a['projeto']}" não existe.';
        final q = '${a['agente']}'.toLowerCase().trim();
        final agents = app.chat.agentsOf(p.id);
        final agent = agents.where((c) => c.agentName!.toLowerCase() == q).firstOrNull ??
            agents.where((c) => c.agentName!.toLowerCase().contains(q)).firstOrNull;
        if (agent == null) {
          return 'O projeto ${p.name} não tem o agente "${a['agente']}". Agentes: ${agents.map((c) => c.agentName).join(', ')}.';
        }
        return agentWork(p, agent, '${a['tarefa']}');
      },
    ),
  ];
}

Map<String, dynamic> _obj(Map<String, dynamic> props, [List<String> req = const []]) =>
    {'type': 'object', 'properties': props, if (req.isNotEmpty) 'required': req};
Map<String, dynamic> _str(String d) => {'type': 'string', 'description': d};

/// Cor por nome (pt/en) ou hexadecimal (#RRGGBB).
Color? parseColor(String s) {
  final t = s.toLowerCase().trim();
  final hex = RegExp(r'#?([0-9a-f]{6})\b').firstMatch(t);
  if (hex != null) return Color(0xFF000000 | int.parse(hex[1]!, radix: 16));
  const named = {
    'rosa': 0xFFFF4FA3, 'pink': 0xFFFF4FA3, 'roxo': 0xFF8B5CF6, 'lilás': 0xFFB794F6, 'lilas': 0xFFB794F6,
    'purple': 0xFF8B5CF6, 'violeta': 0xFF7C3AED, 'laranja': 0xFFFF8A1F, 'orange': 0xFFFF8A1F,
    'amarelo': 0xFFFFD23F, 'yellow': 0xFFFFD23F, 'dourado': 0xFFE0B341, 'verde': 0xFF22C55E,
    'green': 0xFF22C55E, 'ciano': 0xFF22D3EE, 'turquesa': 0xFF14B8A6, 'cyan': 0xFF22D3EE,
    'azul': 0xFF3B82F6, 'blue': 0xFF3B82F6, 'vermelho': 0xFFEF4444, 'red': 0xFFEF4444,
    'branco': 0xFFF5F5F5, 'white': 0xFFF5F5F5, 'cinza': 0xFF9CA3AF, 'gray': 0xFF9CA3AF,
  };
  for (final e in named.entries) {
    if (t.contains(e.key)) return Color(e.value);
  }
  return null;
}


// ---------------------------------------------------------------------------
// Caminho direto: ordens claras sem passar pelo modelo

/// "Pronto!" em cada idioma (a resposta já sai no idioma novo).
const _languageDone = {
  AppLanguage.ptPT: 'Feito! A partir de agora falo português de Portugal.',
  AppLanguage.ptBR: 'Pronto! A partir de agora falo português do Brasil.',
  AppLanguage.en: 'Done! From now on I speak English.',
  AppLanguage.es: '¡Listo! A partir de ahora hablo español.',
  AppLanguage.fr: 'C\'est fait ! Désormais je parle français.',
  AppLanguage.it: 'Fatto! D\'ora in poi parlo italiano.',
  AppLanguage.de: 'Erledigt! Ab jetzt spreche ich Deutsch.',
  AppLanguage.uk: 'Готово! Відтепер я розмовляю українською.',
  AppLanguage.ru: 'Готово! Теперь я говорю по-русски.',
  AppLanguage.ja: '完了しました！これからは日本語で話します。',
  AppLanguage.zh: '好了！从现在起我说中文。',
};

final _verb = RegExp(
    r'^\s*(?:(?:ok|ei|hey|oi|olá|ola)[,!\s]+)?(?:stephanie[,!\s]+)?(?:por favor[,\s]+|please[,\s]+)?'
    r'(?:mud[ae]|troc[ae]|tro[qc]ue|coloc[ae]|coloque|alter[ae]|p[õo]e|ponha|bot[ae]|deix[ae]|us[ae]|'
    r'switch|change|set|put|use|make|cambi[ae]|pon|pasa|mets?|change[sz]?|passe|passa)\b',
    caseSensitive: false,
    unicode: true);

final _speakIn = RegExp(
    r'^\s*(?:stephanie[,!\s]+)?(?:a partir de agora\s+|agora\s+|from now on\s+)?'
    r'(?:fal[ae]|respond[ae]|speak|answer|habla|responde|parle|parla|sprich)\s+(?:sempre\s+)?(?:em|in|en|auf)\s+(.+?)[.!?\s]*$',
    caseSensitive: false,
    unicode: true);

/// Resolve sem modelo as ordens claras de idioma, tema e cor. Devolve a
/// resposta, ou null quando não é uma dessas ordens (aí o modelo responde).
Future<String?> quickSelfCommand(AppController app, String text) async {
  final t = text.trim();
  if (t.isEmpty || t.length > 120 || t.contains('?')) return null;
  final low = t.toLowerCase();

  // Idioma: "muda o idioma para inglês", "fale em espanhol", "switch to English".
  final speak = _speakIn.firstMatch(t);
  if (speak != null || (_verb.hasMatch(t) && RegExp(r'idioma|l[íi]ngua|language|langue|lingua|sprache', unicode: true).hasMatch(low))) {
    final target = speak?.group(1) ??
        RegExp(r'(?:para|pro|pra|to|into|em|in|en|al|a|auf)\s+(?:o\s+|a\s+|el\s+|le\s+|l\x27)?([^\s].*?)[.!\s]*$', caseSensitive: false, unicode: true)
            .allMatches(t)
            .lastOrNull
            ?.group(1);
    final lang = target == null ? null : AppLanguageInfo.parse(target);
    if (lang == null) return null;
    app.setLanguage(lang);
    return _languageDone[lang];
  }
  if (!_verb.hasMatch(t)) return null;

  // Tema: "coloca o tema claro", "muda para o tema azul".
  if (RegExp(r'\btema\b|\btheme\b|\bmodo\b|\bmode\b', unicode: true).hasMatch(low)) {
    final theme = RegExp(r'clar|light|branc|white').hasMatch(low)
        ? StephanieTheme.claro
        : RegExp(r'lim[ãa]o|lime').hasMatch(low)
            ? StephanieTheme.limao
            : RegExp(r'vermelh|\bred\b|rojo').hasMatch(low)
                ? StephanieTheme.vermelho
                : RegExp(r'azul|blue').hasMatch(low)
                    ? StephanieTheme.azul
                    : RegExp(r'personaliz|custom|rosa|pink').hasMatch(low)
                        ? StephanieTheme.personalizado
                        : null;
    if (theme == null) return null;
    app.setTheme(theme);
    return tr('Pronto: tema {0}.', [_themeName(theme)]);
  }

  // Cor do tema personalizável: "muda a cor para roxo", "cor #12AB34".
  if (RegExp(r'\bcor\b|\bcolou?r\b|\bcouleur\b|\bfarbe\b', unicode: true).hasMatch(low)) {
    final c = parseColor(low.substring(RegExp(r'\bcor\b|\bcolou?r\b|\bcouleur\b|\bfarbe\b').firstMatch(low)!.end));
    if (c == null) return null;
    app.setCustomColor(c);
    return tr('Pronto: a interface agora usa a cor {0}.',
        ['#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}']);
  }
  return null;
}

String _themeName(StephanieTheme t) => switch (t) {
      StephanieTheme.claro => tr('Claro'),
      StephanieTheme.limao => tr('Limão'),
      StephanieTheme.vermelho => tr('Vermelho'),
      StephanieTheme.azul => tr('Azul royal'),
      StephanieTheme.personalizado => tr('Personalizável'),
    };
