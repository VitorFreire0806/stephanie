import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../actions/budget.dart';
import '../ai/ai_models.dart';
import '../ai/discovery.dart';
import '../ai/ollama_manager.dart';
import '../ai/http_json.dart';
import '../app_state.dart';
import '../features/features.dart';
import '../knowledge/knowledge_base.dart';
import '../services/calendar_ics.dart';
import '../services/server_probe.dart';
import '../services/updates.dart';
import '../system/desktop_shell.dart';
import '../system/secret_store.dart';
import '../system/system_monitor.dart';
import '../theme.dart';
import '../voice/clap_detector.dart';
import '../voice/mic_recorder.dart';
import '../voice/neural_voices.dart';
import '../voice/speech_to_text.dart';
import '../voice/voice_loop.dart';
import '../voice/voices.dart';
import '../voice/whisper_installer.dart';
import '../voice/windows_dictation.dart';
import '../widgets/panels.dart';

part 'ai_tabs.dart';
part 'store_tab.dart';
part 'knowledge_tab.dart';
part 'features_tabs.dart';

enum SettingsTab {
  geral,
  modelos,
  loja,
  vozes,
  agendas,
  servidores,
  sites,
  email,
  clientes,
  conhecimento,
  memoria,
  rotinas,
  registro,
  servicos,
  cards,
  versao
}

extension on SettingsTab {
  String get label => switch (this) {
        SettingsTab.geral => 'Geral',
        SettingsTab.modelos => 'Modelos de IA',
        SettingsTab.loja => 'Baixar modelos',
        SettingsTab.vozes => 'Vozes',
        SettingsTab.agendas => 'Agendas',
        SettingsTab.servidores => 'Servidores',
        SettingsTab.sites => 'Sites',
        SettingsTab.email => 'E-mail',
        SettingsTab.clientes => 'Clientes',
        SettingsTab.conhecimento => 'Conhecimento',
        SettingsTab.memoria => 'Memória',
        SettingsTab.rotinas => 'Rotinas',
        SettingsTab.registro => 'Registro de ações',
        SettingsTab.servicos => 'Serviços',
        SettingsTab.cards => 'Cards',
        SettingsTab.versao => 'Versão',
      };

  IconData get icon => switch (this) {
        SettingsTab.geral => Icons.badge_outlined,
        SettingsTab.modelos => Icons.auto_awesome_rounded,
        SettingsTab.loja => Icons.download_for_offline_outlined,
        SettingsTab.vozes => Icons.record_voice_over_outlined,
        SettingsTab.agendas => Icons.event_rounded,
        SettingsTab.servidores => Icons.dns_rounded,
        SettingsTab.sites => Icons.language_rounded,
        SettingsTab.email => Icons.mail_outline_rounded,
        SettingsTab.clientes => Icons.people_alt_outlined,
        SettingsTab.conhecimento => Icons.menu_book_outlined,
        SettingsTab.memoria => Icons.psychology_outlined,
        SettingsTab.rotinas => Icons.schedule_rounded,
        SettingsTab.registro => Icons.receipt_long_outlined,
        SettingsTab.servicos => Icons.hub_rounded,
        SettingsTab.cards => Icons.dashboard_customize_rounded,
        SettingsTab.versao => Icons.history_rounded,
      };
}

Future<void> showSettings(BuildContext context,
    {SettingsTab tab = SettingsTab.geral}) {
  return showDialog<void>(
    context: context,
    builder: (_) => SettingsDialog(initialTab: tab),
  );
}

class SettingsDialog extends StatefulWidget {
  const SettingsDialog({super.key, this.initialTab = SettingsTab.geral});

  final SettingsTab initialTab;

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  late SettingsTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final screen = MediaQuery.sizeOf(context);
    return Dialog(
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: p.border),
      ),
      child: SizedBox(
        width: (screen.width - 80).clamp(600.0, 940.0),
        height: (screen.height - 80).clamp(460.0, 700.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Menu lateral
            Container(
              width: 200,
              padding: const EdgeInsets.fromLTRB(14, 22, 14, 14),
              decoration: BoxDecoration(
                  border: Border(right: BorderSide(color: p.border))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 10, bottom: 18),
                    child: Text('Configurações',
                        style: TextStyle(
                            color: p.text,
                            fontSize: 17,
                            fontWeight: FontWeight.w600)),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                  for (final t in SettingsTab.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Material(
                        color: t == _tab
                            ? p.accent.withValues(alpha: 0.12)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => setState(() => _tab = t),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            child: Row(
                              children: [
                                Icon(t.icon,
                                    size: 18,
                                    color: t == _tab ? p.accent : p.mutedText),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(t.label,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          color:
                                              t == _tab ? p.text : p.mutedText,
                                          fontSize: 14)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('Fechar', style: TextStyle(color: p.mutedText)),
                  ),
                ],
              ),
            ),
            // Conteúdo
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(28, 26, 28, 28),
                child: switch (_tab) {
                  SettingsTab.geral => const _GeneralTab(),
                  SettingsTab.modelos => const _ModelsTab(),
                  SettingsTab.loja => const _StoreTab(),
                  SettingsTab.vozes => const _VoicesTab(),
                  SettingsTab.agendas => const _AgendasTab(),
                  SettingsTab.servidores => const _ServersTab(),
                  SettingsTab.sites => const _SitesTab(),
                  SettingsTab.email => const _EmailTab(),
                  SettingsTab.clientes => const _ClientsTab(),
                  SettingsTab.conhecimento => const _KnowledgeTab(),
                  SettingsTab.memoria => const _MemoryTab(),
                  SettingsTab.rotinas => const _RoutinesTab(),
                  SettingsTab.registro => const _LogTab(),
                  SettingsTab.servicos => const _ServicesTab(),
                  SettingsTab.cards => const _CardsTab(),
                  SettingsTab.versao => const _VersionTab(),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Peças comuns das abas

class _Title extends StatelessWidget {
  const _Title(this.title, this.subtitle);

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  color: p.text, fontSize: 20, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(subtitle,
              style: TextStyle(color: p.mutedText, fontSize: 13, height: 1.4)),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Text(label.toUpperCase(),
          style: TextStyle(
              color: p.mutedText,
              fontSize: 11,
              letterSpacing: 1.6,
              fontWeight: FontWeight.w600)),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.text.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: child,
    );
  }
}

InputDecoration _input(StephaniePalette p, String label, {String? hint}) =>
    InputDecoration(
      labelText: label,
      hintText: hint,
      isDense: true,
      labelStyle: TextStyle(color: p.mutedText),
      hintStyle: TextStyle(color: p.mutedText.withValues(alpha: 0.6)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: p.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: p.accent),
      ),
    );

ButtonStyle _primary(StephaniePalette p) => FilledButton.styleFrom(
      backgroundColor: p.accent,
      foregroundColor:
          p.brightness == Brightness.dark && p.accent.computeLuminance() > 0.4
              ? Colors.black
              : Colors.white,
    );

Widget _listRow(StephaniePalette p,
    {required Widget leading,
    required String title,
    String? subtitle,
    Widget? trailing}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        leading,
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(color: p.text, fontSize: 14)),
              if (subtitle != null)
                Text(subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.mutedText, fontSize: 12)),
            ],
          ),
        ),
        if (trailing != null) trailing,
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Agendas

class _AgendasTab extends StatefulWidget {
  const _AgendasTab();

  @override
  State<_AgendasTab> createState() => _AgendasTabState();
}

class _AgendasTabState extends State<_AgendasTab> {
  static const _colors = [
    0xFF2F6BFF,
    0xFFC5FF3D,
    0xFFFF5A5F,
    0xFFFFB547,
    0xFF4ADE80,
    0xFFB57CFF
  ];

  CalendarProvider _provider = CalendarProvider.google;
  final _name = TextEditingController();
  final _url = TextEditingController();
  int _color = _colors.first;
  String? _message;
  bool _error = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final url = _url.text.trim();
    if (!RegExp(r'^(https?|webcals?)://').hasMatch(url)) {
      setState(() {
        _message =
            'Cole o link completo da agenda (começa com https:// ou webcal://).';
        _error = true;
      });
      return;
    }
    final cal = CalendarSource(
      id: newId(),
      name: _name.text.trim().isEmpty ? _provider.label : _name.text.trim(),
      provider: _provider,
      url: url,
      color: _color,
    );
    setState(() {
      _busy = true;
      _message = 'Testando o link…';
      _error = false;
    });
    try {
      final events = await fetchEventsForDay(cal, DateTime.now());
      if (!mounted) return;
      AppScope.read(context).addCalendar(cal);
      _name.clear();
      _url.clear();
      setState(() {
        _message = 'Agenda conectada. ${events.length} compromisso(s) hoje.';
        _error = false;
      });
    } catch (e) {
      setState(() {
        _message =
            'Não consegui ler essa agenda. Confira se o link é o endereço iCal (.ics) e se está acessível.';
        _error = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Title(
            'Agendas',
            'Conecte quantas agendas quiser. Os compromissos de hoje aparecem no card Agenda. '
                'A conexão é só de leitura, pelo link iCal (.ics) de cada agenda.'),
        if (app.calendars.isNotEmpty) ...[
          const _Section('Conectadas'),
          _Box(
            child: Column(
              children: [
                for (final c in app.calendars)
                  _listRow(p,
                      leading: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                              color: Color(c.color), shape: BoxShape.circle)),
                      title: c.name,
                      subtitle: c.provider.label,
                      trailing: IconButton(
                        tooltip: 'Remover',
                        onPressed: () => app.removeCalendar(c.id),
                        icon: Icon(Icons.delete_outline_rounded,
                            color: p.mutedText, size: 20),
                      )),
              ],
            ),
          ),
        ],
        const _Section('Adicionar agenda'),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final pr in CalendarProvider.values)
                    ChoiceChip(
                      label: Text(pr.label),
                      selected: pr == _provider,
                      onSelected: (_) => setState(() => _provider = pr),
                      selectedColor: p.accent.withValues(alpha: 0.18),
                      labelStyle: TextStyle(
                          color: pr == _provider ? p.text : p.mutedText,
                          fontSize: 12),
                      side: BorderSide(
                          color: pr == _provider ? p.accent : p.border),
                      backgroundColor: Colors.transparent,
                      showCheckmark: false,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded, size: 16, color: p.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(_provider.help,
                          style: TextStyle(
                              color: p.text, fontSize: 12, height: 1.4)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _name,
                style: TextStyle(color: p.text),
                decoration:
                    _input(p, 'Nome', hint: 'Ex.: Trabalho, Pessoal, Equipe'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _url,
                style: TextStyle(color: p.text),
                decoration:
                    _input(p, 'Link iCal (.ics)', hint: 'https://…/basic.ics'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text('Cor',
                      style: TextStyle(color: p.mutedText, fontSize: 13)),
                  const SizedBox(width: 12),
                  for (final c in _colors)
                    GestureDetector(
                      onTap: () => setState(() => _color = c),
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: c == _color ? p.text : Colors.transparent,
                              width: 1.5),
                        ),
                        child: Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                                color: Color(c), shape: BoxShape.circle)),
                      ),
                    ),
                  const Spacer(),
                  FilledButton(
                    style: _primary(p),
                    onPressed: _busy ? null : _add,
                    child: const Text('Testar e conectar'),
                  ),
                ],
              ),
              if (_message != null) ...[
                const SizedBox(height: 10),
                Text(_message!,
                    style: TextStyle(
                        color:
                            _error ? StephaniePalette.bad : StephaniePalette.ok,
                        fontSize: 12)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Os links ficam salvos apenas neste computador. Trate-os como senha: '
          'quem tiver o link consegue ver a agenda.',
          style: TextStyle(color: p.mutedText, fontSize: 11),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Servidores

class _ServersTab extends StatefulWidget {
  const _ServersTab();

  @override
  State<_ServersTab> createState() => _ServersTabState();
}

class _ServersTabState extends State<_ServersTab> {
  ServerConnection _mode = ServerConnection.ssh;
  bool _usePassword = false;
  final _name = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController(text: '22');
  final _user = TextEditingController();
  final _keyPath = TextEditingController();
  final _passphrase = TextEditingController();
  final _password = TextEditingController();
  final _url = TextEditingController();
  final _metrics = TextEditingController();
  final _token = TextEditingController();
  final _publish = TextEditingController();
  final _backup = TextEditingController();
  String? _message;
  bool _error = false;
  bool _busy = false;

  /// Servidor salvo que está sendo editado (null = adicionando um novo).
  ServerConfig? _editing;

  List<TextEditingController> get _all => [
        _name,
        _host,
        _user,
        _keyPath,
        _passphrase,
        _password,
        _url,
        _metrics,
        _token,
        _publish,
        _backup,
      ];

  @override
  void dispose() {
    for (final c in [..._all, _port]) {
      c.dispose();
    }
    super.dispose();
  }

  void _show(String m, bool error) => setState(() {
        _message = m;
        _error = error;
      });

  void _edit(ServerConfig s) => setState(() {
        _editing = s;
        _mode = s.connection;
        _usePassword = s.sshPassword.isNotEmpty;
        _name.text = s.name;
        _host.text = s.sshHost;
        _port.text = '${s.sshPort}';
        _user.text = s.sshUser;
        _keyPath.text = s.sshKeyPath;
        _passphrase.text = s.sshPassphrase;
        _password.text = s.sshPassword;
        _url.text = s.url;
        _metrics.text = s.metricsUrl;
        _token.text = s.token;
        _publish.text = s.publishCommand;
        _backup.text = s.backupCommand;
        _message = null;
      });

  void _cancelEdit() => setState(() {
        _editing = null;
        for (final c in _all) {
          c.clear();
        }
        _port.text = '22';
        _message = null;
      });

  ServerConfig? _draft() {
    if (_mode == ServerConnection.ssh) {
      final host = _host.text.trim(), user = _user.text.trim();
      final port = int.tryParse(_port.text.trim()) ?? 0;
      if (host.isEmpty || user.isEmpty) {
        _show('Informe o endereço do servidor e o usuário.', true);
        return null;
      }
      if (port <= 0 || port > 65535) {
        _show('Porta inválida.', true);
        return null;
      }
      if (_usePassword && _password.text.isEmpty) {
        _show('Digite a senha do usuário.', true);
        return null;
      }
      return ServerConfig(
        id: _editing?.id ?? newId(),
        name: _name.text.trim().isEmpty ? host : _name.text.trim(),
        connection: ServerConnection.ssh,
        sshHost: host,
        sshPort: port,
        sshUser: user,
        sshKeyPath:
            _usePassword ? '' : _keyPath.text.trim().replaceAll('"', ''),
        sshPassphrase: _usePassword ? '' : _passphrase.text,
        sshPassword: _usePassword ? _password.text : '',
        publishCommand: _publish.text.trim(),
        backupCommand: _backup.text.trim(),
      );
    }
    final url = _url.text.trim(), metrics = _metrics.text.trim();
    final ok = RegExp(r'^https?://');
    if (!ok.hasMatch(url) || (metrics.isNotEmpty && !ok.hasMatch(metrics))) {
      _show(
          'Use endereços completos, começando com http:// ou https://.', true);
      return null;
    }
    return ServerConfig(
      id: _editing?.id ?? newId(),
      name: _name.text.trim().isEmpty ? Uri.parse(url).host : _name.text.trim(),
      connection: ServerConnection.http,
      url: url,
      metricsUrl: metrics,
      token: _token.text.trim(),
    );
  }

  Future<void> _add() async {
    final s = _draft();
    if (s == null) return;
    final editing = _editing;
    // Mesmo endereço: a chave gravada continua valendo (servidor falso é recusado).
    if (editing != null &&
        editing.sshHost == s.sshHost &&
        editing.sshPort == s.sshPort) {
      s.hostKey = editing.hostKey;
    }
    setState(() => _busy = true);
    _show(s.isSsh ? 'Conectando por SSH…' : 'Testando…', false);
    final st = await probeServer(s);
    if (!mounted) return;
    setState(() => _busy = false);

    // Por SSH, só adiciona se o login funcionar: assim a senha errada não fica salva.
    if (s.isSsh && !st.online) {
      _show(
          switch (st.error) {
            'login recusado' =>
              'Login recusado. Confira usuário, senha ou chave.',
            'porta SSH fechada' =>
              'O servidor recusou a conexão na porta ${s.sshPort}. O SSH está ativo?',
            'sem resposta' =>
              'O servidor não respondeu. Confira o endereço e a rede.',
            _ => 'Não conectou (${st.error ?? 'erro'}).',
          },
          true);
      return;
    }
    if (st.newHostKey != null) s.hostKey = st.newHostKey!;
    final app = AppScope.read(context);
    if (editing != null) {
      app.updateServer(s);
    } else {
      app.addServer(s);
    }
    app.serverMonitor.record(s.id, st);
    for (final c in _all) {
      c.clear();
    }
    _port.text = '22';
    _editing = null;
    final m = st.metrics;
    _show(
        s.isSsh
            ? 'Conectado por SSH em ${st.latencyMs} ms'
                '${m?['hostname'] != null ? ' · ${m!['hostname']}' : ''}'
                '${st.os != null ? ' · ${st.os}' : ''}.'
            : st.online
                ? 'Servidor adicionado: no ar${st.latencyMs != null ? ' (${st.latencyMs} ms)' : ''}'
                    '${m != null ? ', com métricas' : ''}.'
                : 'Servidor adicionado, mas não respondeu agora (${st.error ?? 'erro'}). O card continua tentando.',
        !st.online);
  }

  Widget _savedRow(AppController app, StephaniePalette p, ServerConfig s) {
    final mon = app.serverMonitor;
    final st = mon.statusOf(s.id);
    final testing = mon.isTesting(s.id);
    final shown = app.selectedServer?.id == s.id;
    return _listRow(p,
        leading: _activeMark(p, shown, () => app.selectServer(s.id)),
        title: s.name,
        subtitle: s.isSsh
            ? 'SSH · ${s.address}${s.hostKey.isEmpty ? '' : ' · ${s.hostKey.split(' ').last}'}'
            : s.url + (s.metricsUrl.isNotEmpty ? '  ·  métricas' : ''),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (testing)
              StatusPill('conectando…', tone: PillTone.neutral, palette: p)
            else if (st != null)
              st.online
                  ? StatusPill('no ar', tone: PillTone.ok, palette: p)
                  : StatusPill(st.error ?? 'fora do ar',
                      tone: PillTone.bad, palette: p),
            IconButton(
              tooltip: 'Reconectar',
              onPressed: testing ? null : () => mon.check(s),
              icon: Icon(Icons.refresh_rounded, color: p.mutedText, size: 20),
            ),
            IconButton(
              tooltip: 'Editar',
              onPressed: () => _edit(s),
              icon: Icon(Icons.edit_outlined, color: p.mutedText, size: 20),
            ),
            IconButton(
              tooltip: 'Remover',
              onPressed: () {
                if (_editing?.id == s.id) _cancelEdit();
                app.removeServer(s.id);
              },
              icon: Icon(Icons.delete_outline_rounded,
                  color: p.mutedText, size: 20),
            ),
          ],
        ));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final ssh = _mode == ServerConnection.ssh;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Title(
            'Servidores',
            'Qualquer pessoa pode acompanhar o próprio servidor: Raspberry Pi, VPS ou NAS. '
                'Por SSH, a Stephanie entra no servidor e lê CPU, memória, disco, temperatura e '
                'tempo ligado, sem instalar nada nele.'),
        if (app.servers.isNotEmpty) ...[
          const _Section('Servidores salvos'),
          ListenableBuilder(
            listenable: app.serverMonitor,
            builder: (context, _) => _Box(
              child: Column(
                children: [
                  for (final s in app.servers) _savedRow(app, p, s),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Text(
              'O marcado é o que aparece no card. No card, toque no nome para trocar.',
              style: TextStyle(color: p.mutedText, fontSize: 11),
            ),
          ),
        ],
        _Section(_editing == null
            ? 'Adicionar servidor'
            : 'Editando: ${_editing!.name}'),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _providerChips<ServerConnection>(
                p: p,
                values: ServerConnection.values,
                selected: _mode,
                label: (v) =>
                    v == ServerConnection.ssh ? 'SSH (recomendado)' : 'HTTP',
                onSelected: (v) => setState(() {
                  _mode = v;
                  _message = null;
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                  controller: _name,
                  style: TextStyle(color: p.text),
                  decoration: _input(p, 'Nome (opcional)',
                      hint: 'Ex.: Raspberry do escritório')),
              const SizedBox(height: 10),
              if (ssh) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                          controller: _host,
                          style: TextStyle(color: p.text),
                          decoration: _input(p, 'Endereço',
                              hint: '192.168.1.50 ou servidor.meudominio.com')),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 90,
                      child: TextField(
                          controller: _port,
                          style: TextStyle(color: p.text),
                          decoration: _input(p, 'Porta')),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                    controller: _user,
                    style: TextStyle(color: p.text),
                    decoration:
                        _input(p, 'Usuário', hint: 'pi, ubuntu, root…')),
                const SizedBox(height: 12),
                _providerChips<bool>(
                  p: p,
                  values: const [false, true],
                  selected: _usePassword,
                  label: (v) => v ? 'Senha' : 'Chave SSH',
                  onSelected: (v) => setState(() => _usePassword = v),
                ),
                const SizedBox(height: 10),
                if (_usePassword)
                  TextField(
                      controller: _password,
                      obscureText: true,
                      style: TextStyle(color: p.text),
                      decoration: _input(p, 'Senha'))
                else ...[
                  TextField(
                      controller: _keyPath,
                      style: TextStyle(color: p.text),
                      decoration: _input(
                          p, 'Arquivo da chave privada (opcional)',
                          hint:
                              'Vazio = usa a chave padrão em .ssh (id_ed25519, id_rsa…)')),
                  const SizedBox(height: 10),
                  TextField(
                      controller: _passphrase,
                      obscureText: true,
                      style: TextStyle(color: p.text),
                      decoration:
                          _input(p, 'Senha da chave (só se ela tiver)')),
                ],
                const SizedBox(height: 14),
                Text('Ações rápidas (opcional)',
                    style: TextStyle(
                        color: p.mutedText,
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                TextField(
                    controller: _publish,
                    style: TextStyle(color: p.text, fontFamily: 'Consolas'),
                    decoration: _input(p, 'Comando para "Publicar site"',
                        hint: 'cd /var/www/meusite && git pull')),
                const SizedBox(height: 10),
                TextField(
                    controller: _backup,
                    style: TextStyle(color: p.text, fontFamily: 'Consolas'),
                    decoration: _input(p, 'Comando para "Fazer backup"',
                        hint: '/home/pi/backup.sh')),
              ] else ...[
                TextField(
                    controller: _url,
                    style: TextStyle(color: p.text),
                    decoration: _input(p, 'Endereço',
                        hint: 'https://meusite.com ou http://192.168.1.50')),
                const SizedBox(height: 10),
                TextField(
                    controller: _metrics,
                    style: TextStyle(color: p.text),
                    decoration: _input(p, 'Métricas (opcional)',
                        hint: 'http://192.168.1.50:8787/metrics')),
                const SizedBox(height: 10),
                TextField(
                    controller: _token,
                    obscureText: true,
                    style: TextStyle(color: p.text),
                    decoration: _input(p, 'Token das métricas (opcional)')),
              ],
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (_editing != null) ...[
                    TextButton(
                      onPressed: _busy ? null : _cancelEdit,
                      child: Text('Cancelar edição',
                          style: TextStyle(color: p.mutedText)),
                    ),
                    const SizedBox(width: 8),
                  ],
                  FilledButton(
                    style: _primary(p),
                    onPressed: _busy ? null : _add,
                    child: Text(_editing != null
                        ? 'Testar e salvar'
                        : (ssh
                            ? 'Conectar e adicionar'
                            : 'Testar e adicionar')),
                  ),
                ],
              ),
              _resultText(_message, _error),
              _keyNotice(p),
            ],
          ),
        ),
        const _Section('Como funciona'),
        _Box(
          child: Text(
            ssh
                ? 'Na primeira conexão, a Stephanie guarda a impressão digital da chave do servidor. '
                    'Se ela mudar depois (servidor reinstalado ou alguém se passando por ele), a conexão '
                    'é recusada. Remova e adicione de novo se a mudança for esperada. '
                    'A Stephanie só lê informações do sistema (/proc, df); não altera nada no servidor.'
                : 'Por HTTP, a Stephanie só sabe se o endereço responde. Para ter as métricas, rode no '
                    'servidor o agente do repositório (agent/stephanie_agent.py) e informe o endereço '
                    '/metrics dele. Por SSH isso não é necessário.',
            style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.45),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Serviços

class _ServicesTab extends StatelessWidget {
  const _ServicesTab();

  static const _services = [
    (
      Icons.code_rounded,
      'GitHub',
      'Repositórios, commits e pull requests. Conecta por login do GitHub (OAuth).'
    ),
    (
      Icons.mail_outline_rounded,
      'E-mail',
      'Gmail ou Outlook: resumo da caixa de entrada e rascunhos. Conecta por login da conta.'
    ),
    (
      Icons.chat_bubble_outline_rounded,
      'WhatsApp',
      'Mensagens de clientes. Conecta pela API oficial do WhatsApp Business.'
    ),
    (
      Icons.photo_camera_outlined,
      'Instagram',
      'Posts, comentários e métricas. Conecta por conta profissional (Meta).'
    ),
    (
      Icons.webhook_rounded,
      'Webhooks',
      'Qualquer outro sistema: a Stephanie recebe e envia avisos por URL.'
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Title(
            'Serviços',
            'Outros serviços que a assistente vai poder usar. Modelos de IA, vozes, agendas e '
                'servidores já funcionam nas abas próprias; os serviços abaixo entram nas próximas versões.'),
        LayoutBuilder(builder: (context, box) {
          final w = (box.maxWidth - 12) / 2;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final (icon, name, desc) in _services)
                SizedBox(
                  width: w,
                  child: _Box(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(icon, size: 18, color: p.accent),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text(name,
                                    style: TextStyle(
                                        color: p.text,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600))),
                            StatusPill('em breve',
                                tone: PillTone.neutral, palette: p),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(desc,
                            style: TextStyle(
                                color: p.mutedText, fontSize: 12, height: 1.4)),
                      ],
                    ),
                  ),
                ),
            ],
          );
        }),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Cards

class _CardsTab extends StatelessWidget {
  const _CardsTab();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    String where(CardKind k) {
      final l = app.left.indexOf(k), r = app.right.indexOf(k);
      if (l >= 0) return 'Esquerda · posição ${l + 1}';
      if (r >= 0) return 'Direita · posição ${r + 1}';
      return 'Oculto';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Title(
            'Cards',
            'Arraste um card pelo título para trocá-lo de lugar, inclusive de um lado para o outro. '
                'O × no canto do card o exclui da tela; aqui você o traz de volta.'),
        _Box(
          child: Column(
            children: [
              for (final k in CardKind.values)
                _listRow(p,
                    leading: Icon(k.icon,
                        size: 18,
                        color: app.hidden.contains(k) ? p.mutedText : p.accent),
                    title: k.title,
                    subtitle: where(k),
                    trailing: app.hidden.contains(k)
                        ? TextButton(
                            onPressed: () => app.showCard(k),
                            child: Text('Mostrar',
                                style: TextStyle(color: p.accent)))
                        : TextButton(
                            onPressed: () => app.hideCard(k),
                            child: Text('Excluir',
                                style: TextStyle(color: p.mutedText)))),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: app.resetLayout,
            icon: Icon(Icons.restart_alt_rounded, size: 18, color: p.accent),
            label: Text('Restaurar disposição padrão',
                style: TextStyle(color: p.text)),
            style: OutlinedButton.styleFrom(side: BorderSide(color: p.border)),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Versão

class _VersionTab extends StatefulWidget {
  const _VersionTab();

  @override
  State<_VersionTab> createState() => _VersionTabState();
}

class _VersionTabState extends State<_VersionTab> {
  UpdateInfo? _info;
  bool _checking = false;
  bool _installing = false;
  String? _installStatus;
  double? _installProgress;

  Future<void> _install(UpdateInfo info) async {
    setState(() => _installing = true);
    try {
      await downloadAndInstall(info, (status, progress) {
        if (mounted) {
          setState(() {
            _installStatus = status;
            _installProgress = progress;
          });
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _installing = false;
          _installStatus =
              e is StateError ? e.message : 'Falha na atualização: $e';
        });
      }
    }
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    final info = await checkForUpdates();
    if (mounted) {
      setState(() {
        _info = info;
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    const repo = 'https://github.com/$kRepoOwner/$kRepoName';
    final info = _info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Title('Versão',
            'Qual versão está instalada, se existe uma mais nova e o que mudou em cada uma.'),
        _Box(
          // Em janela estreita os botões descem para a linha de baixo.
          child: Wrap(
            spacing: 8,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Stephanie v$kAppVersion',
                      style: TextStyle(
                          color: p.text,
                          fontSize: 18,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text('Licença Apache 2.0 · Tech Lab Development',
                      style: TextStyle(color: p.mutedText, fontSize: 12)),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => openUrl(repo),
                    style: OutlinedButton.styleFrom(
                        side: BorderSide(color: p.border)),
                    child: Text('Abrir no GitHub',
                        style: TextStyle(color: p.text)),
                  ),
                  FilledButton(
                    style: _primary(p),
                    onPressed: _checking ? null : _check,
                    child: Text(
                        _checking ? 'Verificando…' : 'Verificar atualizações'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (info != null) ...[
          const SizedBox(height: 10),
          if (info.error != null)
            Text(info.error!,
                style: TextStyle(color: p.mutedText, fontSize: 12))
          else if (info.hasUpdate)
            Row(
              children: [
                Text('Nova versão disponível: v${info.latest}',
                    style: const TextStyle(
                        color: StephaniePalette.ok, fontSize: 13)),
                TextButton(
                  onPressed: info.url == null ? null : () => openUrl(info.url!),
                  child:
                      Text('O que mudou', style: TextStyle(color: p.mutedText)),
                ),
                if (info.canInstall)
                  FilledButton.icon(
                    style: _primary(p),
                    onPressed: _installing ? null : () => _install(info),
                    icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                    label:
                        Text(_installing ? 'Instalando…' : 'Baixar e instalar'),
                  ),
              ],
            ),
          if (_installStatus != null) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
                value: _installProgress,
                color: p.accent,
                backgroundColor: p.border),
            const SizedBox(height: 4),
            Text(_installStatus!,
                style: TextStyle(color: p.mutedText, fontSize: 12)),
          ] else if (info.error == null && !info.hasUpdate)
            Text('Você está na versão mais recente.',
                style:
                    const TextStyle(color: StephaniePalette.ok, fontSize: 12)),
        ],
        const _Section('Histórico de versões'),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (v, notes) in kChangelog)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 64,
                        child: StatusPill('v$v',
                            tone: v == kAppVersion
                                ? PillTone.accent
                                : PillTone.neutral,
                            palette: p),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(notes,
                              style: TextStyle(
                                  color: p.text, fontSize: 13, height: 1.4))),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const _Section('Onde ficam suas configurações'),
        SelectableText(AppController.settingsFile.path,
            style: TextStyle(
                color: p.mutedText, fontSize: 12, fontFamily: 'Consolas')),
      ],
    );
  }
}
