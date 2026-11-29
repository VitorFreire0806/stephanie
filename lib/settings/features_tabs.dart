part of 'settings_dialog.dart';

String _two(int v) => v.toString().padLeft(2, '0');
String _date(DateTime d) => '${_two(d.day)}/${_two(d.month)}/${d.year}';
String _dateTime(DateTime d) => '${_date(d)} ${_two(d.hour)}:${_two(d.minute)}';

Widget _note(StephaniePalette p, String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(text, style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4)),
    );

Widget _errorLine(String? e) => e == null
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(e, style: const TextStyle(color: StephaniePalette.bad, fontSize: 12)),
      );

Widget _progress(StephaniePalette p, double? value, String? status) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: LinearProgressIndicator(
              value: value, minHeight: 5, color: p.accent, backgroundColor: p.text.withValues(alpha: 0.07)),
        ),
        const SizedBox(height: 6),
        Text(status ?? '', style: TextStyle(color: p.mutedText, fontSize: 12)),
      ],
    );

// ---------------------------------------------------------------------------
// Geral: área de trabalho e resumo do dia

class _DesktopBox extends StatefulWidget {
  const _DesktopBox();

  @override
  State<_DesktopBox> createState() => _DesktopBoxState();
}

class _DesktopBoxState extends State<_DesktopBox> {
  bool? _autostart;
  String? _msg;

  @override
  void initState() {
    super.initState();
    if (!AppScope.read(context).live) return;
    Autostart.isEnabled().then((v) {
      if (mounted) setState(() => _autostart = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final f = app.features;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _switchRow(p, 'Ícone na bandeja', 'Fica perto do relógio do Windows. Clique para abrir; clique direito para o menu.',
              f.trayEnabled, (v) {
            f.update((x) => x.trayEnabled = v);
            applyDesktopSettings(app);
          }),
          _switchRow(p, 'Fechar para a bandeja', 'O X esconde a janela em vez de fechar; a assistente continua ouvindo e avisando.',
              f.closeToTray, (v) {
            f.update((x) => x.closeToTray = v);
            applyDesktopSettings(app);
          }),
          _switchRow(p, 'Iniciar com o Windows', 'Abre escondida na bandeja quando o computador liga.',
              _autostart ?? false, (v) async {
            final ok = await Autostart.set(v);
            final now = await Autostart.isEnabled();
            if (mounted) {
              setState(() {
                _autostart = now;
                _msg = ok ? null : 'O Windows não deixou mudar essa opção.';
              });
            }
          }),
          const SizedBox(height: 8),
          Text('Atalho para chamar de qualquer programa', style: TextStyle(color: p.text, fontSize: 14)),
          const SizedBox(height: 8),
          _providerChips<HotkeyChoice>(
            p: p,
            values: kHotkeys,
            selected: hotkeyById(f.hotkey),
            label: (h) => h.label,
            onSelected: (h) async {
              f.update((x) => x.hotkey = h.id);
              final ok = await applyDesktopSettings(app);
              if (mounted) {
                setState(() => _msg = h.key == 0 || ok
                    ? null
                    : '${h.label} já é usado por outro programa. Escolha outro atalho.');
              }
            },
          ),
          _switchRow(p, 'O atalho já começa a ouvir', 'Apertou, falou: o microfone liga junto.', f.hotkeyListens,
              (v) => f.update((x) => x.hotkeyListens = v)),
          _errorLine(_msg),
        ],
      ),
    );
  }
}

/// Aplica bandeja, fechar para a bandeja e atalho. Devolve false se o atalho
/// não pôde ser registrado (outro programa já usa).
Future<bool> applyDesktopSettings(AppController app) async {
  final f = app.features;
  if (!DesktopShell.supported || !app.live) return true;
  if (f.trayEnabled) {
    await DesktopShell.setupTray(app.assistantName);
  } else {
    await DesktopShell.removeTray();
  }
  await DesktopShell.setCloseToTray(f.trayEnabled && f.closeToTray);
  final h = hotkeyById(f.hotkey);
  if (h.key == 0) {
    await DesktopShell.registerHotkey(h);
    return true;
  }
  return DesktopShell.registerHotkey(h);
}

class _BriefingBox extends StatefulWidget {
  const _BriefingBox();

  @override
  State<_BriefingBox> createState() => _BriefingBoxState();
}

class _BriefingBoxState extends State<_BriefingBox> {
  late final _user = TextEditingController(text: AppScope.read(context).features.userName);
  late final _time = TextEditingController(
      text: '${_two(AppScope.read(context).features.briefingHour)}:${_two(AppScope.read(context).features.briefingMinute)}');
  String? _preview;
  bool _busy = false;

  @override
  void dispose() {
    _user.dispose();
    _time.dispose();
    super.dispose();
  }

  void _saveTime(Features f) {
    final m = RegExp(r'^(\d{1,2})[:h]?(\d{2})?$').firstMatch(_time.text.trim());
    if (m == null) return;
    f.update((x) {
      x.briefingHour = int.parse(m[1]!).clamp(0, 23);
      x.briefingMinute = int.tryParse(m[2] ?? '0')?.clamp(0, 59) ?? 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final f = app.features;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _switchRow(p, 'Resumo do dia', 'De manhã, ao abrir o app ou no horário escolhido: agenda, tarefas, servidores, sites e e-mails.',
              f.briefingEnabled, (v) => f.update((x) => x.briefingEnabled = v)),
          _switchRow(p, 'Falar o resumo', 'Além de mostrar na conversa.', f.briefingSpeak,
              (v) => f.update((x) => x.briefingSpeak = v)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _user,
                  style: TextStyle(color: p.text),
                  onChanged: (v) => f.update((x) => x.userName = v.trim()),
                  decoration: _input(p, 'Como ela chama você', hint: 'ex.: Vitor'),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _time,
                  style: TextStyle(color: p.text),
                  onChanged: (_) => _saveTime(f),
                  decoration: _input(p, 'Horário', hint: '08:30'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        final t = await f.briefingText();
                        if (mounted) {
                          setState(() {
                            _preview = t;
                            _busy = false;
                          });
                        }
                      },
                icon: Icon(Icons.wb_sunny_outlined, size: 18, color: p.accent),
                label: Text(_busy ? 'Montando…' : 'Ver agora', style: TextStyle(color: p.text)),
                style: OutlinedButton.styleFrom(side: BorderSide(color: p.border)),
              ),
            ],
          ),
          if (_preview != null) _note(p, _preview!),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Vozes neurais locais

class _NeuralVoicesBox extends StatelessWidget {
  const _NeuralVoicesBox();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final inst = app.features.neuralVoices;
    return ListenableBuilder(
      listenable: inst,
      builder: (context, _) => _Box(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
                'Vozes neurais que rodam neste computador, sem internet e sem custo. A Dora é feminina e '
                'fala português do Brasil; as do Piper são masculinas e bem rápidas.',
                style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4)),
            const SizedBox(height: 8),
            for (final v in kNeuralVoices)
              _listRow(p,
                  leading: Icon(v.engine == VoiceProvider.kokoro ? Icons.face_3_outlined : Icons.face_outlined,
                      size: 20, color: p.accent),
                  title: v.label,
                  subtitle: v.detail,
                  trailing: NeuralVoiceInstaller.isInstalled(v)
                      ? TextButton(
                          onPressed: () {
                            app.addVoice(NeuralVoiceInstaller.configFor(v));
                            final added = app.voices.lastWhere((x) =>
                                x.provider == v.engine && (v.engine != VoiceProvider.kokoro || x.voice == '${v.speaker}'));
                            app.setActiveVoice(added.id);
                          },
                          child: Text('Usar', style: TextStyle(color: p.accent)))
                      : FilledButton(
                          style: _primary(p),
                          onPressed: inst.busy || !Platform.isWindows
                              ? null
                              : () async {
                                  try {
                                    final cfg = await inst.install(v);
                                    app.addVoice(cfg);
                                    final added = app.voices.lastWhere((x) =>
                                        x.provider == v.engine &&
                                        (v.engine != VoiceProvider.kokoro || x.voice == '${v.speaker}'));
                                    app.setActiveVoice(added.id);
                                  } catch (_) {}
                                },
                          child: const Text('Instalar'))),
            if (inst.busy || inst.status != null) _progress(p, inst.progress, inst.status),
            _errorLine(inst.error),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Transcrição pela placa de vídeo

class _GpuWhisperRow extends StatelessWidget {
  const _GpuWhisperRow();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final w = app.whisper;
    return FutureBuilder<bool>(
      future: app.live ? WhisperInstaller.hasNvidia() : Future.value(false),
      builder: (context, snap) {
        if (snap.data != true) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: w,
          builder: (context, _) {
            final gpu = WhisperInstaller.findGpuExe() != null;
            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  Icon(Icons.speed_rounded, size: 18, color: p.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        gpu
                            ? 'Usando a placa de vídeo NVIDIA: a transcrição fica várias vezes mais rápida.'
                            : 'Este computador tem placa NVIDIA: dá para transcrever bem mais rápido com ela (download de ~700 MB).',
                        style: TextStyle(color: p.text, fontSize: 12, height: 1.4)),
                  ),
                  if (gpu)
                    StatusPill('placa de vídeo', tone: PillTone.ok, palette: p)
                  else
                    FilledButton(
                      style: _primary(p),
                      onPressed: w.busy
                          ? null
                          : () async {
                              try {
                                final exe = await w.installGpu();
                                app.setStt(app.stt.copyWith(provider: SttProvider.whisperLocal, whisperExe: exe));
                              } catch (_) {}
                            },
                      child: Text(w.busy ? 'Instalando…' : 'Acelerar'),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Agenda: compromissos da Stephanie e agenda online

class _LocalAgendaBox extends StatefulWidget {
  const _LocalAgendaBox();

  @override
  State<_LocalAgendaBox> createState() => _LocalAgendaBoxState();
}

class _LocalAgendaBoxState extends State<_LocalAgendaBox> {
  late final _cal = AppScope.read(context).features.agenda.caldav;
  late final _url = TextEditingController(text: _cal.url);
  late final _user = TextEditingController(text: _cal.user);
  late final _pass = TextEditingController(text: _cal.password);
  final _title = TextEditingController();
  final _when = TextEditingController();
  String? _msg;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_url, _user, _pass, _title, _when]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final ag = app.features.agenda;
    final upcoming = ag.events.where((e) => e.end.isAfter(DateTime.now())).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Section('Compromissos marcados pela assistente'),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (upcoming.isEmpty)
                Text('Nenhum. Peça: "marca reunião com o cliente quinta às 15h".',
                    style: TextStyle(color: p.mutedText, fontSize: 13)),
              for (final e in upcoming.take(20))
                _listRow(p,
                    leading: Icon(Icons.event_available_outlined, size: 18, color: p.accent),
                    title: e.title,
                    subtitle: '${e.allDay ? '${_date(e.start)} · dia todo' : _dateTime(e.start)}'
                        '${ag.caldav.configured ? (e.synced ? ' · na agenda online' : ' · ainda não enviado') : ''}',
                    trailing: IconButton(
                        tooltip: 'Desmarcar',
                        onPressed: () => ag.remove(e.id),
                        icon: Icon(Icons.close_rounded, size: 20, color: p.mutedText))),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                    flex: 3,
                    child: TextField(
                        controller: _title,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, 'Compromisso', hint: 'Reunião com a Padaria Sol'))),
                const SizedBox(width: 8),
                Expanded(
                    flex: 2,
                    child: TextField(
                        controller: _when,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, 'Quando', hint: 'amanhã 15h'))),
                const SizedBox(width: 8),
                FilledButton(
                  style: _primary(p),
                  onPressed: () async {
                    final w = parseWhen(_when.text);
                    if (_title.text.trim().isEmpty || w == null) {
                      setState(() => _msg = 'Informe o compromisso e quando (ex.: 2026-12-03 15:00).');
                      return;
                    }
                    final warn = await ag.add(LocalEvent(
                        id: newId(),
                        title: _title.text.trim(),
                        start: w,
                        allDay: w.hour == 0 && w.minute == 0 && !_when.text.contains(':') && !_when.text.contains('h')));
                    _title.clear();
                    _when.clear();
                    if (mounted) setState(() => _msg = warn);
                  },
                  child: const Text('Marcar'),
                ),
              ]),
            ],
          ),
        ),
        const _Section('Agenda online que aceita gravação (CalDAV)'),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                  'Para os compromissos irem também para o iCloud, Nextcloud, Fastmail ou Zoho. Use uma senha de app. '
                  'O Google Agenda não aceita esse tipo de gravação: lá, os compromissos ficam só na Stephanie.',
                  style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4)),
              const SizedBox(height: 10),
              TextField(
                  controller: _url,
                  style: TextStyle(color: p.text),
                  decoration: _input(p, 'Endereço da agenda (CalDAV)',
                      hint: 'https://cloud.exemplo.com/remote.php/dav/calendars/usuario/pessoal/')),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(controller: _user, style: TextStyle(color: p.text), decoration: _input(p, 'Usuário'))),
                const SizedBox(width: 8),
                Expanded(
                    child: TextField(
                        controller: _pass, obscureText: true, style: TextStyle(color: p.text), decoration: _input(p, 'Senha de app'))),
                const SizedBox(width: 8),
                FilledButton(
                  style: _primary(p),
                  onPressed: _busy
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          ag.setCalDav(CalDavTarget(url: _url.text.trim(), user: _user.text.trim(), password: _pass.text));
                          final n = ag.caldav.configured ? await ag.syncPending() : 0;
                          if (mounted) {
                            setState(() {
                              _busy = false;
                              _msg = ag.caldav.configured ? 'Salvo. $n compromisso(s) enviado(s).' : 'Agenda online desligada.';
                            });
                          }
                        },
                  child: Text(_busy ? 'Enviando…' : 'Salvar'),
                ),
              ]),
              if (_msg != null) _note(p, _msg!),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Conhecimento: busca por significado

class _SemanticBox extends StatefulWidget {
  const _SemanticBox();

  @override
  State<_SemanticBox> createState() => _SemanticBoxState();
}

class _SemanticBoxState extends State<_SemanticBox> {
  String? _msg;

  Future<void> _enable(AppController app, bool v) async {
    final f = app.features;
    if (!v) {
      f.update((x) => x.semanticSearch = false);
      app.knowledge.embedder = null;
      setState(() => _msg = null);
      return;
    }
    // Precisa do modelo de vetores no Ollama: baixa se faltar.
    final installed = await app.ollama.isInstalled(f.embedModel);
    if (!installed) {
      setState(() => _msg = 'Baixando o modelo ${f.embedModel} (≈620 MB) no Ollama…');
      try {
        await app.ollama.pullOrThrow(f.embedModel);
      } catch (e) {
        if (mounted) setState(() => _msg = 'Não consegui baixar: $e');
        return;
      }
    }
    f.update((x) => x.semanticSearch = true);
    app.knowledge.embedder = OllamaEmbedder(model: f.embedModel);
    if (mounted) setState(() => _msg = 'Ligada. Calculando os vetores dos documentos…');
    await app.knowledge.embedAll();
    if (mounted) {
      setState(() => _msg = app.knowledge.embedError ?? 'Pronto: ${app.knowledge.embedded} trechos com busca por significado.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final f = app.features;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _switchRow(
              p,
              'Busca por significado',
              'Entende "valor" quando o documento diz "preço". Usa o Ollama deste computador '
                  '(modelo ${f.embedModel}); nada sai do PC.',
              f.semanticSearch,
              (v) => _enable(app, v)),
          ListenableBuilder(
            listenable: app.knowledge,
            builder: (context, _) => f.semanticSearch
                ? _note(p, app.knowledge.embedError ?? '${app.knowledge.embedded} de ${app.knowledge.chunkCount} trechos com vetor.')
                : const SizedBox.shrink(),
          ),
          if (_msg != null) _note(p, _msg!),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sites

class _SitesTab extends StatefulWidget {
  const _SitesTab();

  @override
  State<_SitesTab> createState() => _SitesTabState();
}

class _SitesTabState extends State<_SitesTab> {
  final _name = TextEditingController();
  final _url = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final f = app.features;
    return ListenableBuilder(
      listenable: f.siteMonitor,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Title('Sites',
              'Os sites que a Tech Lab mantém. A cada 5 minutos a assistente confere se estão no ar e o tempo '
                  'de resposta; também avisa antes de vencer o certificado SSL (14 dias) e o domínio (30 dias).'),
          if (f.sites.isNotEmpty) ...[
            const _Section('Acompanhados'),
            _Box(
              child: Column(
                children: [
                  for (final s in f.sites)
                    Builder(builder: (context) {
                      final st = f.siteMonitor.statusOf(s.id);
                      return _listRow(p,
                          leading: Icon(Icons.circle,
                              size: 10,
                              color: st == null
                                  ? p.mutedText
                                  : st.online
                                      ? StephaniePalette.ok
                                      : StephaniePalette.bad),
                          title: s.name.isEmpty ? s.host : s.name,
                          subtitle: st == null ? s.url : st.describe(s),
                          trailing: IconButton(
                              tooltip: 'Remover',
                              onPressed: () => f.removeSite(s.id),
                              icon: Icon(Icons.delete_outline_rounded, size: 20, color: p.mutedText)));
                    }),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: f.siteMonitor.checking ? null : f.siteMonitor.checkAll,
                      icon: Icon(Icons.refresh_rounded, size: 16, color: p.accent),
                      label: Text(f.siteMonitor.checking ? 'Verificando…' : 'Verificar agora',
                          style: TextStyle(color: p.accent)),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const _Section('Adicionar site'),
          _Box(
            child: Row(
              children: [
                Expanded(
                    child: TextField(
                        controller: _name, style: TextStyle(color: p.text), decoration: _input(p, 'Nome', hint: 'Ciontek'))),
                const SizedBox(width: 8),
                Expanded(
                    flex: 2,
                    child: TextField(
                        controller: _url,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, 'Endereço', hint: 'https://www.exemplo.com'))),
                const SizedBox(width: 8),
                FilledButton(
                  style: _primary(p),
                  onPressed: () {
                    if (_url.text.trim().isEmpty) return;
                    final cfg = SiteConfig(id: newId(), name: _name.text.trim(), url: _url.text.trim());
                    f.addSite(cfg);
                    _name.clear();
                    _url.clear();
                  },
                  child: const Text('Adicionar'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// E-mail

class _EmailTab extends StatefulWidget {
  const _EmailTab();

  @override
  State<_EmailTab> createState() => _EmailTabState();
}

class _EmailTabState extends State<_EmailTab> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController(text: '993');
  String? _msg;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_user, _pass, _host, _port]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _test(EmailAccount a, {bool save = false}) async {
    setState(() {
      _busy = true;
      _msg = 'Conectando a ${a.host}…';
    });
    final features = AppScope.read(context).features;
    try {
      final n = await EmailService(a).test();
      if (save) {
        features.saveEmailAccount(a);
        _pass.clear();
      }
      if (mounted) setState(() => _msg = 'Conectado: $n e-mail(s) não lido(s) na caixa de entrada.${save ? ' Conta salva.' : ''}');
    } catch (e) {
      if (mounted) setState(() => _msg = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final f = app.features;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title('E-mail',
            'A ${app.assistantName} lê a caixa de entrada (sem marcar como lido) e grava rascunhos de resposta. '
                'Ela nunca envia: você revisa o rascunho e envia pelo seu programa de e-mail.'),
        if (f.emailAccounts.isNotEmpty) ...[
          const _Section('Contas'),
          _Box(
            child: Column(
              children: [
                for (final a in f.emailAccounts)
                  _listRow(p,
                      leading: Icon(Icons.mail_outline_rounded, size: 20, color: p.accent),
                      title: a.user,
                      subtitle: '${a.host}:${a.port}',
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        TextButton(
                            onPressed: _busy ? null : () => _test(a), child: Text('Testar', style: TextStyle(color: p.accent))),
                        IconButton(
                            tooltip: 'Remover',
                            onPressed: () => f.removeEmailAccount(a.id),
                            icon: Icon(Icons.delete_outline_rounded, size: 20, color: p.mutedText)),
                      ])),
              ],
            ),
          ),
        ],
        const _Section('Conectar conta (IMAP)'),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _user,
                    style: TextStyle(color: p.text),
                    onChanged: (v) {
                      if (_host.text.isEmpty || _host.text.startsWith('imap.')) {
                        _host.text = EmailAccount.suggestHost(v);
                      }
                    },
                    decoration: _input(p, 'E-mail', hint: 'voce@techlab.com'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                    child: TextField(
                        controller: _pass,
                        obscureText: true,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, 'Senha de app'))),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    flex: 3,
                    child: TextField(
                        controller: _host, style: TextStyle(color: p.text), decoration: _input(p, 'Servidor IMAP', hint: 'imap.gmail.com'))),
                const SizedBox(width: 8),
                SizedBox(
                    width: 90,
                    child: TextField(controller: _port, style: TextStyle(color: p.text), decoration: _input(p, 'Porta'))),
                const SizedBox(width: 8),
                FilledButton(
                  style: _primary(p),
                  onPressed: _busy
                      ? null
                      : () {
                          if (_user.text.trim().isEmpty || _pass.text.isEmpty || _host.text.trim().isEmpty) {
                            setState(() => _msg = 'Preencha e-mail, senha e servidor.');
                            return;
                          }
                          _test(
                              EmailAccount(
                                  id: newId(),
                                  name: _user.text.trim(),
                                  host: _host.text.trim(),
                                  port: int.tryParse(_port.text.trim()) ?? 993,
                                  user: _user.text.trim(),
                                  password: _pass.text),
                              save: true);
                        },
                  child: Text(_busy ? 'Testando…' : 'Testar e salvar'),
                ),
              ]),
              _note(
                  p,
                  'Gmail e iCloud: crie uma "senha de app" (Conta Google > Segurança > Senhas de app) e use-a aqui. '
                  'Outlook.com e Microsoft 365 aceitam só login pela Microsoft (OAuth), que esta versão ainda não tem. '
                  'A senha fica guardada protegida pelo Windows.'),
              if (_msg != null) _note(p, _msg!),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Clientes e documentos

class _ClientsTab extends StatefulWidget {
  const _ClientsTab();

  @override
  State<_ClientsTab> createState() => _ClientsTabState();
}

class _ClientsTabState extends State<_ClientsTab> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _tax = TextEditingController();
  final _address = TextEditingController();
  String? _editing;
  String? _msg;

  @override
  void dispose() {
    for (final c in [_name, _email, _phone, _tax, _address]) {
      c.dispose();
    }
    super.dispose();
  }

  void _edit(ClientInfo c) => setState(() {
        _editing = c.id;
        _name.text = c.name;
        _email.text = c.email;
        _phone.text = c.phone;
        _tax.text = c.taxId;
        _address.text = c.address;
      });

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final book = app.features.clients;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Title('Clientes',
            'Cadastro de clientes e histórico de orçamentos e recibos. O orçamento puxa os dados do cliente '
                'salvo (contato, NIF, morada); quando o cliente paga, o recibo sai com um clique.'),
        if (book.clients.isNotEmpty) ...[
          const _Section('Clientes'),
          _Box(
            child: Column(
              children: [
                for (final c in book.clients)
                  _listRow(p,
                      leading: Icon(Icons.person_outline_rounded, size: 20, color: p.accent),
                      title: c.name,
                      subtitle: [c.contact, c.taxId, '${book.docsOf(c.name).length} documento(s)']
                          .where((s) => s.isNotEmpty)
                          .join(' · '),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                            tooltip: 'Editar',
                            onPressed: () => _edit(c),
                            icon: Icon(Icons.edit_outlined, size: 18, color: p.mutedText)),
                        IconButton(
                            tooltip: 'Remover',
                            onPressed: () => book.remove(c.id),
                            icon: Icon(Icons.delete_outline_rounded, size: 20, color: p.mutedText)),
                      ])),
              ],
            ),
          ),
        ],
        _Section(_editing == null ? 'Novo cliente' : 'Editar cliente'),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: TextField(controller: _name, style: TextStyle(color: p.text), decoration: _input(p, 'Nome'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: _email, style: TextStyle(color: p.text), decoration: _input(p, 'E-mail'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: _phone, style: TextStyle(color: p.text), decoration: _input(p, 'Telefone'))),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(controller: _tax, style: TextStyle(color: p.text), decoration: _input(p, 'NIF / CPF / CNPJ'))),
                const SizedBox(width: 8),
                Expanded(
                    flex: 2,
                    child: TextField(controller: _address, style: TextStyle(color: p.text), decoration: _input(p, 'Morada / endereço'))),
                const SizedBox(width: 8),
                FilledButton(
                  style: _primary(p),
                  onPressed: () {
                    if (_name.text.trim().isEmpty) return;
                    if (_editing != null) book.remove(_editing!);
                    book.save(ClientInfo(
                        id: _editing ?? newId(),
                        name: _name.text.trim(),
                        email: _email.text.trim(),
                        phone: _phone.text.trim(),
                        taxId: _tax.text.trim(),
                        address: _address.text.trim()));
                    for (final c in [_name, _email, _phone, _tax, _address]) {
                      c.clear();
                    }
                    setState(() => _editing = null);
                  },
                  child: Text(_editing == null ? 'Salvar' : 'Atualizar'),
                ),
              ]),
            ],
          ),
        ),
        if (book.docs.isNotEmpty) ...[
          const _Section('Orçamentos e recibos'),
          _Box(
            child: Column(
              children: [
                for (final d in book.docs.take(40))
                  _listRow(p,
                      leading: Icon(d.kind == DocKind.budget ? Icons.request_quote_outlined : Icons.receipt_long_outlined,
                          size: 20, color: p.accent),
                      title: '${d.code} · ${d.client}',
                      subtitle: '${money(d.total, d.currency)} · ${_date(d.date)} · ${d.status.label}'
                          '${d.reference.isEmpty ? '' : ' · ref. ${d.reference}'}',
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                            tooltip: 'Abrir o PDF',
                            onPressed: () => openUrl(d.path),
                            icon: Icon(Icons.open_in_new_rounded, size: 18, color: p.mutedText)),
                        if (d.kind == DocKind.budget)
                          PopupMenuButton<String>(
                            tooltip: 'Situação',
                            icon: Icon(Icons.more_vert_rounded, size: 18, color: p.mutedText),
                            onSelected: (v) async {
                              if (v == 'recibo') {
                                try {
                                  final f = await receiptFromBudget(app, d.code);
                                  await openUrl(f.path);
                                  if (mounted) setState(() => _msg = 'Recibo salvo em ${f.path}');
                                } catch (e) {
                                  if (mounted) setState(() => _msg = '$e');
                                }
                              } else {
                                book.setStatus(d.code, DocStatus.values.byName(v));
                              }
                            },
                            itemBuilder: (_) => [
                              for (final s in DocStatus.values)
                                PopupMenuItem(value: s.name, child: Text('Marcar: ${s.label.toLowerCase()}')),
                              const PopupMenuItem(value: 'recibo', child: Text('Emitir recibo (pago)')),
                            ],
                          ),
                      ])),
              ],
            ),
          ),
          if (_msg != null) _note(p, _msg!),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Memória

class _MemoryTab extends StatefulWidget {
  const _MemoryTab();

  @override
  State<_MemoryTab> createState() => _MemoryTabState();
}

class _MemoryTabState extends State<_MemoryTab> {
  final _fact = TextEditingController();

  @override
  void dispose() {
    _fact.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final mem = app.features.memory;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title('Memória',
            'O que a ${app.assistantName} lembra entre conversas. Ela guarda sozinha quando você conta algo '
                'importante ("o Raspberry fica na loja"), ou você escreve aqui. Fica só neste computador.'),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _switchRow(p, 'Memória ligada', 'Desligada, ela não lembra nem guarda nada novo (o que já está guardado fica).',
                  mem.enabled, mem.setEnabled),
              const SizedBox(height: 8),
              if (mem.facts.isEmpty)
                Text('Nada guardado ainda.', style: TextStyle(color: p.mutedText, fontSize: 13)),
              for (final f in mem.facts.reversed)
                _listRow(p,
                    leading: Icon(Icons.bookmark_outline_rounded, size: 18, color: p.accent),
                    title: f.text,
                    subtitle: _date(f.created),
                    trailing: IconButton(
                        tooltip: 'Esquecer',
                        onPressed: () => mem.remove(f.id),
                        icon: Icon(Icons.close_rounded, size: 20, color: p.mutedText))),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: _fact,
                        style: TextStyle(color: p.text),
                        onSubmitted: (v) {
                          mem.remember(v);
                          _fact.clear();
                        },
                        decoration: _input(p, 'Algo para lembrar', hint: 'O cliente Padaria Sol prefere WhatsApp.'))),
                const SizedBox(width: 8),
                FilledButton(
                    style: _primary(p),
                    onPressed: () {
                      mem.remember(_fact.text);
                      _fact.clear();
                    },
                    child: const Text('Guardar')),
              ]),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Rotinas

class _RoutinesTab extends StatefulWidget {
  const _RoutinesTab();

  @override
  State<_RoutinesTab> createState() => _RoutinesTabState();
}

class _RoutinesTabState extends State<_RoutinesTab> {
  final _name = TextEditingController();
  final _time = TextEditingController(text: '03:00');
  final _command = TextEditingController();
  RoutineAction _action = RoutineAction.backup;
  String? _serverId;
  final Set<int> _days = {1, 2, 3, 4, 5, 6, 7};
  String? _msg;
  final _running = <String>{};

  @override
  void dispose() {
    for (final c in [_name, _time, _command]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final f = app.features;
    const dayNames = ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'];
    _serverId ??= app.servers.isEmpty ? null : app.servers.first.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Title('Rotinas',
            'Tarefas que rodam sozinhas no horário (com o app aberto ou na bandeja): backup toda noite, publicar o '
                'site, verificar os sites, o resumo do dia. Cada execução fica no Registro, e uma falha vira alerta.'),
        if (f.routines.isNotEmpty) ...[
          const _Section('Agendadas'),
          _Box(
            child: Column(
              children: [
                for (final r in f.routines)
                  _listRow(p,
                      leading: Switch(
                        value: r.enabled,
                        activeThumbColor: p.accent,
                        onChanged: (v) {
                          r.enabled = v;
                          f.saveRoutine(r);
                        },
                      ),
                      title: '${r.name} · ${r.time}, ${r.daysLabel}',
                      subtitle: '${r.action.label}'
                          '${r.action.needsServer ? ' · ${app.servers.where((s) => s.id == r.serverId).firstOrNull?.name ?? 'servidor removido'}' : ''}'
                          '${r.lastRun == null ? ' · ainda não rodou' : ' · última: ${_dateTime(r.lastRun!)} ${r.lastOk == true ? 'OK' : 'FALHOU'}'}'
                          '${r.lastMessage.isEmpty ? '' : ' · ${r.lastMessage}'}',
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        TextButton(
                          onPressed: _running.contains(r.id)
                              ? null
                              : () async {
                                  setState(() => _running.add(r.id));
                                  final (ok, m) = await f.runRoutine(r);
                                  if (mounted) {
                                    setState(() {
                                      _running.remove(r.id);
                                      _msg = '${r.name}: ${ok ? 'OK' : 'falhou'}. $m';
                                    });
                                  }
                                },
                          child: Text(_running.contains(r.id) ? 'Rodando…' : 'Rodar agora',
                              style: TextStyle(color: p.accent)),
                        ),
                        IconButton(
                            tooltip: 'Remover',
                            onPressed: () => f.removeRoutine(r.id),
                            icon: Icon(Icons.delete_outline_rounded, size: 20, color: p.mutedText)),
                      ])),
              ],
            ),
          ),
          if (_msg != null) _note(p, _msg!),
        ],
        const _Section('Nova rotina'),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _providerChips<RoutineAction>(
                  p: p,
                  values: RoutineAction.values,
                  selected: _action,
                  label: (a) => a.label,
                  onSelected: (a) => setState(() => _action = a)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                    flex: 2,
                    child: TextField(
                        controller: _name,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, 'Nome', hint: 'Backup da noite'))),
                const SizedBox(width: 8),
                SizedBox(
                    width: 100,
                    child: TextField(controller: _time, style: TextStyle(color: p.text), decoration: _input(p, 'Horário'))),
                if (_action.needsServer) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: app.servers.isEmpty
                        ? Text('Cadastre um servidor primeiro.', style: TextStyle(color: p.mutedText, fontSize: 12))
                        : DropdownButtonFormField<String>(
                            initialValue: _serverId,
                            dropdownColor: p.surface,
                            style: TextStyle(color: p.text),
                            decoration: _input(p, 'Servidor'),
                            items: [
                              for (final s in app.servers) DropdownMenuItem(value: s.id, child: Text(s.name)),
                            ],
                            onChanged: (v) => setState(() => _serverId = v),
                          ),
                  ),
                ],
              ]),
              if (_action == RoutineAction.command) ...[
                const SizedBox(height: 8),
                TextField(
                    controller: _command,
                    style: TextStyle(color: p.text, fontFamily: 'Consolas'),
                    decoration: _input(p, 'Comando', hint: 'sudo apt update && sudo apt -y upgrade')),
              ],
              const SizedBox(height: 10),
              Wrap(spacing: 6, children: [
                for (var d = 1; d <= 7; d++)
                  FilterChip(
                    label: Text(dayNames[d - 1]),
                    selected: _days.contains(d),
                    onSelected: (v) => setState(() => v ? _days.add(d) : _days.remove(d)),
                  ),
              ]),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  style: _primary(p),
                  onPressed: () {
                    final m = RegExp(r'^(\d{1,2})[:h]?(\d{2})?$').firstMatch(_time.text.trim());
                    if (m == null || _days.isEmpty) {
                      setState(() => _msg = 'Horário (HH:MM) e pelo menos um dia.');
                      return;
                    }
                    if (_action.needsServer && _serverId == null) return;
                    if (_action == RoutineAction.command && _command.text.trim().isEmpty) return;
                    f.saveRoutine(Routine(
                      id: newId(),
                      name: _name.text.trim().isEmpty ? _action.label : _name.text.trim(),
                      action: _action,
                      hour: int.parse(m[1]!).clamp(0, 23),
                      minute: int.tryParse(m[2] ?? '0')?.clamp(0, 59) ?? 0,
                      days: _days.toList()..sort(),
                      serverId: _action.needsServer ? _serverId! : '',
                      command: _command.text.trim(),
                    ));
                    _name.clear();
                    _command.clear();
                    setState(() => _msg = null);
                  },
                  child: const Text('Agendar'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Registro de ações

class _LogTab extends StatefulWidget {
  const _LogTab();

  @override
  State<_LogTab> createState() => _LogTabState();
}

class _LogTabState extends State<_LogTab> {
  int? _open;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final log = app.features.actionLog;
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Title('Registro de ações',
              'Tudo o que a ${app.assistantName} executou nos servidores: quando, qual comando, quem pediu e o resultado. '
                  'Clique numa linha para ver a saída.'),
          _Box(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (log.entries.isEmpty)
                  Text('Nenhuma ação ainda.', style: TextStyle(color: p.mutedText, fontSize: 13)),
                for (var i = 0; i < log.entries.length && i < 100; i++)
                  InkWell(
                    onTap: () => setState(() => _open = _open == i ? null : i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            Icon(log.entries[i].ok ? Icons.check_circle_outline : Icons.error_outline,
                                size: 16, color: log.entries[i].ok ? StephaniePalette.ok : StephaniePalette.bad),
                            const SizedBox(width: 8),
                            Text(_dateTime(log.entries[i].time), style: TextStyle(color: p.mutedText, fontSize: 12)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                  '${log.entries[i].target} · ${log.entries[i].command}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: p.text, fontSize: 13, fontFamily: 'Consolas')),
                            ),
                            Text(log.entries[i].origin, style: TextStyle(color: p.mutedText, fontSize: 11)),
                          ]),
                          if (_open == i)
                            Container(
                              margin: const EdgeInsets.only(top: 6),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(8)),
                              child: SelectableText(
                                  'Código de saída: ${log.entries[i].exitCode ?? '—'}\n${log.entries[i].output.trim().isEmpty ? '(sem saída)' : log.entries[i].output.trim()}',
                                  style: TextStyle(color: p.text, fontSize: 12, fontFamily: 'Consolas')),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (log.entries.isNotEmpty)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                        onPressed: log.clear, child: Text('Limpar o registro', style: TextStyle(color: p.mutedText))),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
