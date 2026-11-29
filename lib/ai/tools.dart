import 'dart:convert';

import '../actions/quick_actions.dart';
import '../app_state.dart';
import '../features/features.dart';
import '../features/self_config.dart';
import '../services/calendar_ics.dart';
import '../services/server_probe.dart';
import '../system/system_monitor.dart';
import '../widgets/panels.dart';
import 'agent.dart';
import 'chat_session.dart';

/// Ferramentas que a Stephanie pode usar durante a conversa.
/// Só leem dados, exceto as que pedem aprovação ([ToolSpec.confirm]).
/// Com [project]: as ferramentas da IA que trabalha naquele projeto.
List<ToolSpec> buildTools(AppController app, {Project? project}) {
  Map<String, dynamic> obj(Map<String, dynamic> props,
          [List<String> required = const []]) =>
      {
        'type': 'object',
        'properties': props,
        if (required.isNotEmpty) 'required': required,
      };
  Map<String, dynamic> str(String description) =>
      {'type': 'string', 'description': description};

  ServerConfig? findServer(String? name) {
    if (app.servers.isEmpty) return null;
    if (name == null || name.trim().isEmpty) return app.selectedServer;
    final n = name.toLowerCase().trim();
    return app.servers.where((s) => s.name.toLowerCase() == n).firstOrNull ??
        app.servers
            .where((s) => s.name.toLowerCase().contains(n))
            .firstOrNull ??
        app.servers.where((s) => s.sshHost.toLowerCase() == n).firstOrNull;
  }

  String describeServer(ServerConfig s, ServerStatus? st) {
    if (st == null) return '${s.name} (${s.address}): ainda sem leitura.';
    if (!st.online) {
      return '${s.name} (${s.address}): FORA DO AR (${st.error ?? 'sem resposta'}).';
    }
    final m = st.metrics ?? const {};
    final parts = <String>[
      'no ar',
      if (st.latencyMs != null) 'resposta ${st.latencyMs} ms',
      if (st.os != null) st.os!,
      if (st.cpu != null) 'CPU ${st.cpu!.round()}%',
      if (st.memFraction != null)
        'memória ${(st.memFraction! * 100).round()}% (${formatBytes(m['mem_used'] as num?)} de ${formatBytes(m['mem_total'] as num?)})',
      if (st.diskFraction != null)
        'disco ${(st.diskFraction! * 100).round()}% (${formatBytes(m['disk_used'] as num?)} de ${formatBytes(m['disk_total'] as num?)})',
      if (st.temp != null) 'temperatura ${st.temp!.round()} °C',
      if (m['uptime'] is num)
        'ligado há ${formatDuration(Duration(seconds: (m['uptime'] as num).toInt()))}',
    ];
    return '${s.name} (${s.address}): ${parts.join(', ')}.';
  }

  DateTime parseDay(String? when) {
    final now = DateTime.now();
    final w = (when ?? 'hoje').toLowerCase().trim();
    if (w.isEmpty || w == 'hoje') return now;
    if (w.contains('amanh')) return now.add(const Duration(days: 1));
    if (w.contains('ontem')) return now.subtract(const Duration(days: 1));
    return DateTime.tryParse(w) ?? now;
  }

  return [
    ToolSpec(
      name: 'data_hora_atual',
      description: 'Data, dia da semana e hora atuais no computador.',
      parameters: obj({}),
      run: (_) async {
        const dias = [
          'segunda',
          'terça',
          'quarta',
          'quinta',
          'sexta',
          'sábado',
          'domingo'
        ];
        final n = DateTime.now();
        return '${dias[n.weekday - 1]}-feira, ${n.toIso8601String().substring(0, 16).replaceFirst('T', ' ')}'
            .replaceFirst('sábado-feira', 'sábado')
            .replaceFirst('domingo-feira', 'domingo');
      },
    ),
    ToolSpec(
      name: 'ler_computador',
      description:
          'Lê agora os sensores deste computador: CPU, memória, disco, temperatura, '
          'bateria e tempo ligado.',
      parameters: obj({}),
      run: (_) async {
        final mon = SystemMonitor();
        await mon.sample();
        await Future<void>.delayed(const Duration(milliseconds: 600));
        final s = await mon.sample();
        return jsonEncode({
          'computador': s.machine,
          'sistema': s.os,
          'processador': s.cpuName,
          'cpu_percent': s.cpu?.round(),
          'memoria': '${formatBytes(s.memUsed)} de ${formatBytes(s.memTotal)}',
          'disco':
              '${formatBytes(s.diskUsed)} de ${formatBytes(s.diskTotal)} (${s.diskLabel})',
          'temperatura_c': s.tempC,
          'bateria_percent': s.battery,
          'carregando': s.charging,
          'ligado_ha': formatDuration(s.uptime),
        });
      },
    ),
    ToolSpec(
      name: 'listar_servidores',
      description: 'Lista os servidores salvos e o último estado de cada um.',
      parameters: obj({}),
      run: (_) async => app.servers.isEmpty
          ? 'Nenhum servidor salvo. Eles são adicionados em Configurações > Servidores.'
          : [
              for (final s in app.servers)
                describeServer(s, app.serverMonitor.statusOf(s.id))
            ].join('\n'),
    ),
    ToolSpec(
      name: 'ler_servidor',
      description:
          'Conecta agora a um servidor salvo e lê CPU, memória, disco, temperatura e '
          'tempo ligado. Sem nome, usa o servidor mostrado no card.',
      parameters: obj({'servidor': str('Nome do servidor salvo (opcional).')}),
      run: (a) async {
        final s = findServer(a['servidor'] as String?);
        if (s == null) {
          return 'Servidor não encontrado. Salvos: ${app.servers.map((s) => s.name).join(', ')}.';
        }
        final st = await app.serverMonitor.check(s);
        return describeServer(s, st);
      },
    ),
    ToolSpec(
      name: 'executar_no_servidor',
      description:
          'Executa um comando de terminal (Linux) num servidor salvo, por SSH, e devolve a '
          'saída. Use para tarefas pedidas pela pessoa (ex.: reiniciar um serviço, ver logs). '
          'A pessoa aprova o comando antes.',
      parameters: obj({
        'servidor': str('Nome do servidor salvo.'),
        'comando': str('Comando exato a executar.'),
      }, [
        'comando'
      ]),
      confirm: (a) {
        final s = findServer(a['servidor'] as String?);
        return 'Executar no servidor ${s?.name ?? a['servidor'] ?? '?'}:\n\n${a['comando']}';
      },
      run: (a) async {
        final s = findServer(a['servidor'] as String?);
        if (s == null) return 'Servidor não encontrado.';
        final (code, out) =
            await app.features.runOnServer(s, '${a['comando']}');
        final text = out.trim().isEmpty ? '(sem saída)' : out.trim();
        return 'Código de saída: $code\n${text.length > 6000 ? '…${text.substring(text.length - 6000)}' : text}';
      },
    ),
    ToolSpec(
      name: 'listar_tarefas',
      description: 'Lista as tarefas do card Tarefas, feitas e pendentes.',
      parameters: obj({}),
      run: (_) async => app.tasks.isEmpty
          ? 'Nenhuma tarefa.'
          : [
              for (final t in app.tasks)
                '${t.done ? '[feita]' : '[pendente]'} ${t.text}'
            ].join('\n'),
    ),
    ToolSpec(
      name: 'adicionar_tarefa',
      description: 'Adiciona uma tarefa ao card Tarefas.',
      parameters: obj({'texto': str('A tarefa, curta e clara.')}, ['texto']),
      run: (a) async {
        app.addTask('${a['texto']}');
        return 'Tarefa adicionada: ${a['texto']}';
      },
    ),
    ToolSpec(
      name: 'concluir_tarefa',
      description:
          'Marca como feita a tarefa cujo texto contém o trecho informado.',
      parameters: obj({'trecho': str('Parte do texto da tarefa.')}, ['trecho']),
      run: (a) async {
        final q = '${a['trecho']}'.toLowerCase();
        final t = app.tasks
            .where((t) => !t.done && t.text.toLowerCase().contains(q))
            .firstOrNull;
        if (t == null) return 'Nenhuma tarefa pendente com "${a['trecho']}".';
        app.toggleTask(t.id);
        return 'Concluída: ${t.text}';
      },
    ),
    ToolSpec(
      name: 'ler_agenda',
      description: 'Compromissos de um dia nas agendas conectadas.',
      parameters: obj({
        'dia': str('"hoje", "amanhã" ou uma data AAAA-MM-DD. Padrão: hoje.')
      }),
      run: (a) async {
        if (app.calendars.isEmpty && app.features.agenda.events.isEmpty) {
          return 'Nenhuma agenda conectada (Configurações > Agendas) e nenhum '
              'compromisso marcado pela assistente.';
        }
        final day = parseWhen(a['dia'] as String? ?? 'hoje') ??
            parseDay(a['dia'] as String?);
        final failed = <String>[];
        final List<AgendaEvent> events =
            await agendaForDay(app, day, failed: failed);
        String two(int v) => v.toString().padLeft(2, '0');
        final lines = [
          for (final e in events)
            '${e.allDay ? 'dia todo' : '${two(e.start.hour)}:${two(e.start.minute)}'} – ${e.title} (${e.calendar.name})',
        ];
        return '${day.toIso8601String().substring(0, 10)}: '
            '${lines.isEmpty ? 'nenhum compromisso.' : '\n${lines.join('\n')}'}'
            '${failed.isEmpty ? '' : '\n(não consegui ler: ${failed.join(', ')})'}';
      },
    ),
    ToolSpec(
      name: 'criar_orcamento',
      description:
          'Gera um orçamento em PDF da Tech Lab e abre o arquivo. Pergunte à pessoa o que '
          'faltar (cliente, itens e valores) antes de chamar.',
      parameters: obj({
        'cliente': str('Nome do cliente.'),
        'contato': str('E-mail ou telefone (opcional).'),
        'itens': {
          'type': 'array',
          'description': 'Itens do orçamento.',
          'items': obj({
            'descricao': str('O que será entregue.'),
            'quantidade': {'type': 'number'},
            'valor': {'type': 'number', 'description': 'Valor unitário.'},
          }, [
            'descricao',
            'quantidade',
            'valor'
          ]),
        },
        'moeda': str('€, R\$ ou US\$ (padrão €).'),
        'validade_dias': {'type': 'integer'},
        'observacoes': str('Prazo, forma de pagamento etc. (opcional).'),
      }, [
        'cliente',
        'itens'
      ]),
      run: (a) => createBudgetFromArgs(app, a),
    ),
    ...app.extraTools(project: project),
    // Mexer no próprio software (idioma, tema, modelos…) e criar projetos e agentes.
    if (project == null) ...selfConfigTools(app),
  ]
      .where((t) => project == null || !_assistantOnly.contains(t.name))
      // Coordenadora (modelo leve): conversa, organiza e delega o resto.
      .where((t) =>
          project != null || !app.features.coordinatorMode || _coordinatorTools.contains(t.name))
      .toList();
}

/// Só a assistente principal usa: a memória é dela, e rotinas e o resumo do
/// dia são da casa toda. Os projetos ficam com menos ferramentas (modelos
/// pequenos se confundem com muitas).
/// O que a coordenadora faz sozinha; o resto ela delega.
const _coordinatorTools = {
  'data_hora_atual', 'listar_tarefas', 'adicionar_tarefa', 'concluir_tarefa',
  'ler_agenda', 'criar_compromisso', 'lembrar', 'listar_memorias', 'esquecer',
  'resumo_do_dia', 'listar_projetos', 'delegar_ao_projeto',
  'ver_configuracoes', 'alterar_configuracao', 'criar_projeto', 'criar_agente', 'delegar_ao_agente',
};

const _assistantOnly = {'lembrar', 'esquecer', 'listar_memorias', 'criar_rotina', 'listar_rotinas', 'resumo_do_dia', 'ver_registro_acoes'};
