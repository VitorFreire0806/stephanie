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
          _switchRow(p, tr('Ícone na bandeja'), tr('Fica perto do relógio do Windows. Clique para abrir; clique direito para o menu.'),
              f.trayEnabled, (v) {
            f.update((x) => x.trayEnabled = v);
            applyDesktopSettings(app);
          }),
          _switchRow(p, tr('Fechar para a bandeja'), tr('O X esconde a janela em vez de fechar; a assistente continua ouvindo e avisando.'),
              f.closeToTray, (v) {
            f.update((x) => x.closeToTray = v);
            applyDesktopSettings(app);
          }),
          _switchRow(p, tr('Iniciar com o Windows'), tr('Abre escondida na bandeja quando o computador liga.'),
              _autostart ?? false, (v) async {
            final ok = await Autostart.set(v);
            final now = await Autostart.isEnabled();
            if (mounted) {
              setState(() {
                _autostart = now;
                _msg = ok ? null : tr('O Windows não deixou mudar essa opção.');
              });
            }
          }),
          const SizedBox(height: 8),
          Text(tr('Atalho para chamar de qualquer programa'), style: TextStyle(color: p.text, fontSize: 14)),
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
                    : tr('{0} já é usado por outro programa. Escolha outro atalho.', [h.label]));
              }
            },
          ),
          _switchRow(p, tr('O atalho já começa a ouvir'), tr('Apertou, falou: o microfone liga junto.'), f.hotkeyListens,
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
    await DesktopShell.setupTray(app.assistantName,
        labels: [tr('Abrir'), tr('Ouvir agora'), tr('Resumo do dia'), tr('Sair')]);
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
          _switchRow(p, tr('Resumo do dia'), tr('De manhã, ao abrir o app ou no horário escolhido: agenda, tarefas, servidores, sites e e-mails.'),
              f.briefingEnabled, (v) => f.update((x) => x.briefingEnabled = v)),
          _switchRow(p, tr('Falar o resumo'), tr('Além de mostrar na conversa.'), f.briefingSpeak,
              (v) => f.update((x) => x.briefingSpeak = v)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _user,
                  style: TextStyle(color: p.text),
                  onChanged: (v) => f.update((x) => x.userName = v.trim()),
                  decoration: _input(p, tr('Como ela chama você'), hint: tr('ex.: Vitor')),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _time,
                  style: TextStyle(color: p.text),
                  onChanged: (_) => _saveTime(f),
                  decoration: _input(p, tr('Horário'), hint: '08:30'),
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
                label: Text(_busy ? tr('Montando…') : tr('Ver agora'), style: TextStyle(color: p.text)),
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
                tr('Vozes neurais que rodam neste computador, sem internet e sem custo. A Dora é feminina e fala português do Brasil; as do Piper são masculinas e bem rápidas.'),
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
                          child: Text(tr('Usar'), style: TextStyle(color: p.accent)))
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
                          child: Text(tr('Instalar')))),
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
                            ? tr('Usando a placa de vídeo NVIDIA: a transcrição fica várias vezes mais rápida.')
                            : tr('Este computador tem placa NVIDIA: dá para transcrever bem mais rápido com ela (download de ~700 MB).'),
                        style: TextStyle(color: p.text, fontSize: 12, height: 1.4)),
                  ),
                  if (gpu)
                    StatusPill(tr('placa de vídeo'), tone: PillTone.ok, palette: p)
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
                      child: Text(w.busy ? tr('Instalando…') : tr('Acelerar')),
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
        _Section(tr('Compromissos marcados pela assistente')),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (upcoming.isEmpty)
                Text(tr('Nenhum. Peça: "marca reunião com o cliente quinta às 15h".'),
                    style: TextStyle(color: p.mutedText, fontSize: 13)),
              for (final e in upcoming.take(20))
                _listRow(p,
                    leading: Icon(Icons.event_available_outlined, size: 18, color: p.accent),
                    title: e.title,
                    subtitle: '${e.allDay ? '${_date(e.start)} · dia todo' : _dateTime(e.start)}'
                        '${ag.caldav.configured ? (e.synced ? ' · na agenda online' : ' · ainda não enviado') : ''}',
                    trailing: IconButton(
                        tooltip: tr('Desmarcar'),
                        onPressed: () => ag.remove(e.id),
                        icon: Icon(Icons.close_rounded, size: 20, color: p.mutedText))),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                    flex: 3,
                    child: TextField(
                        controller: _title,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, tr('Compromisso'), hint: tr('Reunião com a Padaria Sol')))),
                const SizedBox(width: 8),
                Expanded(
                    flex: 2,
                    child: TextField(
                        controller: _when,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, tr('Quando'), hint: tr('amanhã 15h')))),
                const SizedBox(width: 8),
                FilledButton(
                  style: _primary(p),
                  onPressed: () async {
                    final w = parseWhen(_when.text);
                    if (_title.text.trim().isEmpty || w == null) {
                      setState(() => _msg = tr('Informe o compromisso e quando (ex.: 2026-12-03 15:00).'));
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
                  child: Text(tr('Marcar')),
                ),
              ]),
            ],
          ),
        ),
        _Section(tr('Agenda online que aceita gravação (CalDAV)')),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                  tr('Para os compromissos irem também para o iCloud, Nextcloud, Fastmail ou Zoho. Use uma senha de app. O Google Agenda não aceita esse tipo de gravação: lá, os compromissos ficam só na Stephanie.'),
                  style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4)),
              const SizedBox(height: 10),
              TextField(
                  controller: _url,
                  style: TextStyle(color: p.text),
                  decoration: _input(p, tr('Endereço da agenda (CalDAV)'),
                      hint: 'https://cloud.exemplo.com/remote.php/dav/calendars/usuario/pessoal/')),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(controller: _user, style: TextStyle(color: p.text), decoration: _input(p, tr('Usuário')))),
                const SizedBox(width: 8),
                Expanded(
                    child: TextField(
                        controller: _pass, obscureText: true, style: TextStyle(color: p.text), decoration: _input(p, tr('Senha de app')))),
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
                              _msg = ag.caldav.configured ? tr('Salvo. {0} compromisso(s) enviado(s).', [n]) : tr('Agenda online desligada.');
                            });
                          }
                        },
                  child: Text(_busy ? tr('Enviando…') : tr('Salvar')),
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
      setState(() => _msg = tr('Baixando o modelo {0} (≈620 MB) no Ollama…', [f.embedModel]));
      try {
        await app.ollama.pullOrThrow(f.embedModel);
      } catch (e) {
        if (mounted) setState(() => _msg = tr('Não consegui baixar: {0}', [e]));
        return;
      }
    }
    f.update((x) => x.semanticSearch = true);
    app.knowledge.embedder = OllamaEmbedder(model: f.embedModel);
    if (mounted) setState(() => _msg = tr('Ligada. Calculando os vetores dos documentos…'));
    await app.knowledge.embedAll();
    if (mounted) {
      setState(() => _msg = app.knowledge.embedError ?? tr('Pronto: {0} trechos com busca por significado.', [app.knowledge.embedded]));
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
              tr('Busca por significado'),
              tr('Entende "valor" quando o documento diz "preço". Usa o Ollama deste computador (modelo {0}); nada sai do PC.', [f.embedModel]),
              f.semanticSearch,
              (v) => _enable(app, v)),
          ListenableBuilder(
            listenable: app.knowledge,
            builder: (context, _) => f.semanticSearch
                ? _note(p, app.knowledge.embedError ?? tr('{0} de {1} trechos com vetor.', [app.knowledge.embedded, app.knowledge.chunkCount]))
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
          _Title(tr('Sites'),
              tr('Os sites que a Tech Lab mantém. A cada 5 minutos a assistente confere se estão no ar e o tempo de resposta; também avisa antes de vencer o certificado SSL (14 dias) e o domínio (30 dias).')),
          if (f.sites.isNotEmpty) ...[
            _Section(tr('Acompanhados')),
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
                              tooltip: tr('Remover'),
                              onPressed: () => f.removeSite(s.id),
                              icon: Icon(Icons.delete_outline_rounded, size: 20, color: p.mutedText)));
                    }),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: f.siteMonitor.checking ? null : f.siteMonitor.checkAll,
                      icon: Icon(Icons.refresh_rounded, size: 16, color: p.accent),
                      label: Text(f.siteMonitor.checking ? tr('Verificando…') : tr('Verificar agora'),
                          style: TextStyle(color: p.accent)),
                    ),
                  ),
                ],
              ),
            ),
          ],
          _Section(tr('Adicionar site')),
          _Box(
            child: Row(
              children: [
                Expanded(
                    child: TextField(
                        controller: _name, style: TextStyle(color: p.text), decoration: _input(p, tr('Nome'), hint: tr('Ciontek')))),
                const SizedBox(width: 8),
                Expanded(
                    flex: 2,
                    child: TextField(
                        controller: _url,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, tr('Endereço'), hint: 'https://www.exemplo.com'))),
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
                  child: Text(tr('Adicionar')),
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
      _msg = tr('Conectando a {0}…', [a.host]);
    });
    final features = AppScope.read(context).features;
    try {
      final n = await EmailService(a).test();
      if (save) {
        features.saveEmailAccount(a);
        _pass.clear();
      }
      if (mounted) setState(() => _msg = tr('Conectado: {0} e-mail(s) não lido(s) na caixa de entrada.{1}', [n, save ? ' Conta salva.' : '']));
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
        _Title(tr('E-mail'),
            tr('A {0} lê a caixa de entrada (sem marcar como lido) e grava rascunhos de resposta. Ela nunca envia: você revisa o rascunho e envia pelo seu programa de e-mail.', [app.assistantName])),
        if (f.emailAccounts.isNotEmpty) ...[
          _Section(tr('Contas')),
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
                            onPressed: _busy ? null : () => _test(a), child: Text(tr('Testar'), style: TextStyle(color: p.accent))),
                        IconButton(
                            tooltip: tr('Remover'),
                            onPressed: () => f.removeEmailAccount(a.id),
                            icon: Icon(Icons.delete_outline_rounded, size: 20, color: p.mutedText)),
                      ])),
              ],
            ),
          ),
        ],
        _Section(tr('Conectar conta (IMAP)')),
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
                    decoration: _input(p, tr('E-mail'), hint: 'voce@techlab.com'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                    child: TextField(
                        controller: _pass,
                        obscureText: true,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, tr('Senha de app')))),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    flex: 3,
                    child: TextField(
                        controller: _host, style: TextStyle(color: p.text), decoration: _input(p, tr('Servidor IMAP'), hint: 'imap.gmail.com'))),
                const SizedBox(width: 8),
                SizedBox(
                    width: 90,
                    child: TextField(controller: _port, style: TextStyle(color: p.text), decoration: _input(p, tr('Porta')))),
                const SizedBox(width: 8),
                FilledButton(
                  style: _primary(p),
                  onPressed: _busy
                      ? null
                      : () {
                          if (_user.text.trim().isEmpty || _pass.text.isEmpty || _host.text.trim().isEmpty) {
                            setState(() => _msg = tr('Preencha e-mail, senha e servidor.'));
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
                  child: Text(_busy ? tr('Testando…') : tr('Testar e salvar')),
                ),
              ]),
              _note(
                  p,
                  tr('Gmail e iCloud: crie uma "senha de app" (Conta Google > Segurança > Senhas de app) e use-a aqui. Outlook.com e Microsoft 365 aceitam só login pela Microsoft (OAuth), que esta versão ainda não tem. A senha fica guardada protegida pelo Windows.')),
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
        _Title(tr('Clientes'),
            tr('Cadastro de clientes e histórico de orçamentos e recibos. O orçamento puxa os dados do cliente salvo (contato, NIF, morada); quando o cliente paga, o recibo sai com um clique.')),
        if (book.clients.isNotEmpty) ...[
          _Section(tr('Clientes')),
          _Box(
            child: Column(
              children: [
                for (final c in book.clients)
                  _listRow(p,
                      leading: Icon(Icons.person_outline_rounded, size: 20, color: p.accent),
                      title: c.name,
                      subtitle: [c.contact, c.taxId, tr('{0} documento(s)', [book.docsOf(c.name).length])]
                          .where((s) => s.isNotEmpty)
                          .join(' · '),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                            tooltip: tr('Editar'),
                            onPressed: () => _edit(c),
                            icon: Icon(Icons.edit_outlined, size: 18, color: p.mutedText)),
                        IconButton(
                            tooltip: tr('Remover'),
                            onPressed: () => book.remove(c.id),
                            icon: Icon(Icons.delete_outline_rounded, size: 20, color: p.mutedText)),
                      ])),
              ],
            ),
          ),
        ],
        _Section(_editing == null ? tr('Novo cliente') : tr('Editar cliente')),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: TextField(controller: _name, style: TextStyle(color: p.text), decoration: _input(p, tr('Nome')))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: _email, style: TextStyle(color: p.text), decoration: _input(p, tr('E-mail')))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: _phone, style: TextStyle(color: p.text), decoration: _input(p, tr('Telefone')))),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(controller: _tax, style: TextStyle(color: p.text), decoration: _input(p, tr('NIF / CPF / CNPJ')))),
                const SizedBox(width: 8),
                Expanded(
                    flex: 2,
                    child: TextField(controller: _address, style: TextStyle(color: p.text), decoration: _input(p, tr('Morada / endereço')))),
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
                  child: Text(_editing == null ? tr('Salvar') : tr('Atualizar')),
                ),
              ]),
            ],
          ),
        ),
        if (book.docs.isNotEmpty) ...[
          _Section(tr('Orçamentos e recibos')),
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
                            tooltip: tr('Abrir o PDF'),
                            onPressed: () => openUrl(d.path),
                            icon: Icon(Icons.open_in_new_rounded, size: 18, color: p.mutedText)),
                        if (d.kind == DocKind.budget)
                          PopupMenuButton<String>(
                            tooltip: tr('Situação'),
                            icon: Icon(Icons.more_vert_rounded, size: 18, color: p.mutedText),
                            onSelected: (v) async {
                              if (v == 'recibo') {
                                try {
                                  final f = await receiptFromBudget(app, d.code);
                                  await openUrl(f.path);
                                  if (mounted) setState(() => _msg = tr('Recibo salvo em {0}', [f.path]));
                                } catch (e) {
                                  if (mounted) setState(() => _msg = '$e');
                                }
                              } else {
                                book.setStatus(d.code, DocStatus.values.byName(v));
                              }
                            },
                            itemBuilder: (_) => [
                              for (final s in DocStatus.values)
                                PopupMenuItem(value: s.name, child: Text(tr('Marcar: {0}', [s.label.toLowerCase()]))),
                              PopupMenuItem(value: 'recibo', child: Text(tr('Emitir recibo (pago)'))),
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
        _Title(tr('Memória'),
            tr('O que a {0} lembra entre conversas. Ela guarda sozinha quando você conta algo importante ("o Raspberry fica na loja"), ou você escreve aqui. Fica só neste computador.', [app.assistantName])),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _switchRow(p, tr('Memória ligada'), tr('Desligada, ela não lembra nem guarda nada novo (o que já está guardado fica).'),
                  mem.enabled, mem.setEnabled),
              const SizedBox(height: 8),
              if (mem.facts.isEmpty)
                Text(tr('Nada guardado ainda.'), style: TextStyle(color: p.mutedText, fontSize: 13)),
              for (final f in mem.facts.reversed)
                _listRow(p,
                    leading: Icon(Icons.bookmark_outline_rounded, size: 18, color: p.accent),
                    title: f.text,
                    subtitle: _date(f.created),
                    trailing: IconButton(
                        tooltip: tr('Esquecer'),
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
                        decoration: _input(p, tr('Algo para lembrar'), hint: tr('O cliente Padaria Sol prefere WhatsApp.')))),
                const SizedBox(width: 8),
                FilledButton(
                    style: _primary(p),
                    onPressed: () {
                      mem.remember(_fact.text);
                      _fact.clear();
                    },
                    child: Text(tr('Guardar'))),
              ]),
            ],
          ),
        ),
        const _MemorySettingsBox(),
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
    final dayNames = shortWeekdays();
    _serverId ??= app.servers.isEmpty ? null : app.servers.first.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(tr('Rotinas'),
            tr('Tarefas que rodam sozinhas no horário (com o app aberto ou na bandeja): backup toda noite, publicar o site, verificar os sites, o resumo do dia. Cada execução fica no Registro, e uma falha vira alerta.')),
        if (f.routines.isNotEmpty) ...[
          _Section(tr('Agendadas')),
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
                          child: Text(_running.contains(r.id) ? tr('Rodando…') : tr('Rodar agora'),
                              style: TextStyle(color: p.accent)),
                        ),
                        IconButton(
                            tooltip: tr('Remover'),
                            onPressed: () => f.removeRoutine(r.id),
                            icon: Icon(Icons.delete_outline_rounded, size: 20, color: p.mutedText)),
                      ])),
              ],
            ),
          ),
          if (_msg != null) _note(p, _msg!),
        ],
        _Section(tr('Nova rotina')),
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
                        decoration: _input(p, tr('Nome'), hint: tr('Backup da noite')))),
                const SizedBox(width: 8),
                SizedBox(
                    width: 100,
                    child: TextField(controller: _time, style: TextStyle(color: p.text), decoration: _input(p, tr('Horário')))),
                if (_action.needsServer) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: app.servers.isEmpty
                        ? Text(tr('Cadastre um servidor primeiro.'), style: TextStyle(color: p.mutedText, fontSize: 12))
                        : DropdownButtonFormField<String>(
                            initialValue: _serverId,
                            dropdownColor: p.surface,
                            style: TextStyle(color: p.text),
                            decoration: _input(p, tr('Servidor')),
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
                    decoration: _input(p, tr('Comando'), hint: tr('sudo apt update && sudo apt -y upgrade'))),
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
                      setState(() => _msg = tr('Horário (HH:MM) e pelo menos um dia.'));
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
                  child: Text(tr('Agendar')),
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
          _Title(tr('Registro de ações'),
              tr('Tudo o que a {0} executou nos servidores: quando, qual comando, quem pediu e o resultado. Clique numa linha para ver a saída.', [app.assistantName])),
          _Box(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (log.entries.isEmpty)
                  Text(tr('Nenhuma ação ainda.'), style: TextStyle(color: p.mutedText, fontSize: 13)),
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
                                  tr('Código de saída: {0}\n{1}', [log.entries[i].exitCode ?? '—', log.entries[i].output.trim().isEmpty ? '(sem saída)' : log.entries[i].output.trim()]),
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
                        onPressed: log.clear, child: Text(tr('Limpar o registro'), style: TextStyle(color: p.mutedText))),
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
// Papel da assistente e modelo de trabalho pesado

class _RoleBox extends StatelessWidget {
  const _RoleBox();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final f = app.features;
    final name = app.assistantName;
    const roles = ['auto', 'coordinator', 'full'];
    String label(String r) => switch (r) {
          'coordinator' => tr('Coordenadora'),
          'full' => tr('Faz tudo sozinha'),
          _ => tr('Automático'),
        };
    final heavy = f.heavyModel;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
              tr('Coordenadora: a {0} roda num modelo leve (local), conversa com você e manda o trabalho pesado para modelos fortes (normalmente na nuvem). Faz tudo: o próprio modelo dela faz todo o trabalho. No automático, ela coordena quando o modelo dela é local e existe um modelo mais forte para delegar.', [name]),
              style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4)),
          const SizedBox(height: 10),
          _providerChips<String>(
            p: p,
            values: roles,
            selected: f.assistantRole,
            label: label,
            onSelected: (r) => f.update((x) => x.assistantRole = r),
          ),
          const SizedBox(height: 6),
          Text(
              f.coordinatorMode
                  ? tr('Agora: coordenadora (conversa e delega).')
                  : tr('Agora: faz tudo com o próprio modelo.'),
              style: TextStyle(color: p.accent, fontSize: 12)),
          const SizedBox(height: 14),
          DropdownButtonFormField<String?>(
            initialValue: heavy?.id,
            isExpanded: true,
            dropdownColor: p.surface,
            style: TextStyle(color: p.text),
            decoration: _input(p, tr('Modelo para o trabalho pesado')),
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(tr('Nenhum (usa o modelo da assistente)'))),
              for (final m in app.models)
                DropdownMenuItem<String?>(value: m.id, child: Text(m.name, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => f.update((x) => x.heavyModelId = v),
          ),
          _note(
              p,
              tr('É o padrão dos projetos sem modelo próprio e do projeto embutido "Geral", para a {0} delegar mesmo sem você criar projetos. O ideal é um modelo forte na nuvem (Claude, GPT, Gemini).', [name])),
        ],
      ),
    );
  }
}

class _HardwareBox extends StatefulWidget {
  const _HardwareBox();

  @override
  State<_HardwareBox> createState() => _HardwareBoxState();
}

class _HardwareBoxState extends State<_HardwareBox> {
  HardwareProfile? _hw;
  String? _msg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!AppScope.read(context).live) return;
    detectHardware().then((h) {
      if (mounted) setState(() => _hw = h);
    });
  }

  Future<void> _use(AppController app, String model) async {
    setState(() {
      _busy = true;
      _msg = tr('Baixando {0} no Ollama…', [model]);
    });
    try {
      if (!await app.ollama.isInstalled(model)) await app.ollama.pullOrThrow(model);
      app.useOllamaModel(model);
      if (mounted) setState(() => _msg = tr('Pronto: a {0} agora usa {1}.', [app.assistantName, model]));
    } catch (e) {
      if (mounted) {
        setState(() => _msg = app.ollama.state == OllamaState.running
            ? tr('Não consegui baixar: {0}', [e])
            : tr('O Ollama não está rodando. Instale ou abra em "Baixar modelos".'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final hw = _hw;
    if (hw == null) {
      return _Box(child: Text(tr('Analisando este computador…'), style: TextStyle(color: p.mutedText, fontSize: 13)));
    }
    final advice = adviseLocalModel(hw);
    final using = app.activeModel?.model == advice.model;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(hw.summary, style: TextStyle(color: p.text, fontSize: 14)),
          const SizedBox(height: 6),
          Text(
              advice.model == null
                  ? advice.reason
                  : tr('Recomendado para a {0} neste computador: {1} ({2}). {3}', [app.assistantName, advice.model, advice.sizeLabel, advice.reason]),
              style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4)),
          if (advice.model != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: using
                  ? StatusPill(tr('em uso'), tone: PillTone.ok, palette: p)
                  : FilledButton(
                      style: _primary(p),
                      onPressed: _busy ? null : () => _use(app, advice.model!),
                      child: Text(_busy ? tr('Baixando…') : tr('Baixar e usar {0}', [advice.model])),
                    ),
            ),
          ],
          if (_msg != null) _note(p, _msg!),
        ],
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// Levar para outro computador

class _MoveBox extends StatefulWidget {
  const _MoveBox();

  @override
  State<_MoveBox> createState() => _MoveBoxState();
}

class _MoveBoxState extends State<_MoveBox> {
  String? _msg;
  bool _busy = false;

  Future<void> _export(AppController app) async {
    setState(() => _busy = true);
    try {
      final f = await Migration.export(app);
      if (mounted) setState(() => _msg = tr('Arquivo salvo: {0}', [f.path]));
      await openUrl(f.parent.path);
    } catch (e) {
      if (mounted) setState(() => _msg = tr('Não consegui exportar: {0}', [e]));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(AppController app) async {
    final path = await pickJsonFile(tr('Arquivo da Stephanie vindo de outro computador'));
    if (path == null || !mounted) return;
    Map<String, dynamic> info;
    try {
      info = await Migration.inspect(File(path));
    } catch (e) {
      setState(() => _msg = e is FormatException ? e.message : tr('Arquivo inválido: {0}', [e]));
      return;
    }
    final p = app.palette;
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(tr('Importar e substituir?'), style: TextStyle(color: p.text)),
        content: Text(
            tr('Vem do computador "{0}" (versão {1}). As configurações, projetos, conversas, memória, clientes e rotinas deste computador serão trocados pelos do arquivo (fica uma cópia do que havia, com final .antes-da-importacao). Depois a {2} reabre. As chaves de API e senhas precisam ser digitadas de novo.', [info['computer'] ?? '?', info['version'] ?? '?', app.assistantName]),
            style: TextStyle(color: p.mutedText, height: 1.4)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'), style: TextStyle(color: p.mutedText))),
          FilledButton(style: _primary(p), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Importar'))),
        ],
      ),
    );
    if (ok != true) return;
    app.persist = false; // não deixa o app regravar por cima enquanto fecha
    await Migration.import(File(path));
    await Migration.restartApp();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
              tr('Para usar a {0} em outro computador (por exemplo, um só para ela): exporte aqui, copie o arquivo e importe lá. Vão junto os projetos, conversas, memória, clientes, rotinas, sites, agendas, servidores e as escolhas de modelo e voz. As chaves de API e senhas não vão (são protegidas por computador): digite de novo no outro. Modelos locais e vozes baixadas também se baixam de novo lá.', [app.assistantName]),
              style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              style: _primary(p),
              onPressed: _busy ? null : () => _export(app),
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: Text(tr('Exportar')),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(side: BorderSide(color: p.border)),
              onPressed: _busy ? null : () => _import(app),
              icon: Icon(Icons.download_rounded, size: 18, color: p.accent),
              label: Text(tr('Importar…'), style: TextStyle(color: p.text)),
            ),
          ]),
          if (_msg != null) _note(p, _msg!),
        ],
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// Idioma

class _LanguageBox extends StatelessWidget {
  const _LanguageBox();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('A interface, as respostas da {0}, a transcrição da fala e a voz passam para o idioma escolhido.', [app.assistantName]),
              style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4)),
          const SizedBox(height: 12),
          // Todos do mesmo tamanho (o do maior), em linhas equilibradas que
          // ocupam 100% da largura: 11 idiomas viram 4+4+3, 6+5…
          LayoutBuilder(builder: (context, box) {
            const gap = 8.0;
            const style = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
            var widest = 0.0;
            for (final l in AppLanguage.values) {
              final tp = TextPainter(text: TextSpan(text: l.nativeName, style: style), textDirection: TextDirection.ltr)
                ..layout();
              widest = widest < tp.width ? tp.width : widest;
            }
            // bandeira + espaço + texto + espaço + check + margens
            final cell = 24 + 10 + widest + 8 + 16 + 28;
            final n = AppLanguage.values.length;
            var cols = ((box.maxWidth + gap) / (cell + gap)).floor().clamp(1, n);
            final rows = (n / cols).ceil();
            cols = (n / rows).ceil(); // equilibra as linhas
            final w = (box.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final l in AppLanguage.values)
                  SizedBox(
                    width: w,
                    child: Material(
                      color: l == app.language ? p.accent.withValues(alpha: 0.14) : p.text.withValues(alpha: 0.03),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: l == app.language ? p.accent : p.border),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => app.setLanguage(l),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          child: Row(children: [
                            FlagIcon(l),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(l.nativeName,
                                  overflow: TextOverflow.ellipsis,
                                  style: style.copyWith(color: p.text)),
                            ),
                            SizedBox(
                              width: 16,
                              child: l == app.language ? Icon(Icons.check_rounded, size: 16, color: p.accent) : null,
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          }),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tema

class _ThemeBox extends StatelessWidget {
  const _ThemeBox();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    String name(StephanieTheme t) => switch (t) {
          StephanieTheme.claro => tr('Claro'),
          StephanieTheme.limao => tr('Limão'),
          StephanieTheme.vermelho => tr('Vermelho'),
          StephanieTheme.azul => tr('Azul royal'),
          StephanieTheme.personalizado => tr('Personalizável'),
        };
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _providerChips<StephanieTheme>(
            p: p,
            values: StephanieTheme.values,
            selected: app.theme,
            label: name,
            onSelected: app.setTheme,
          ),
          const SizedBox(height: 14),
          Text(tr('Cor do tema personalizável'), style: TextStyle(color: p.text, fontSize: 14)),
          const SizedBox(height: 4),
          Text(tr('Escolha um hexágono: a interface inteira e a rede passam a usar essa cor.'),
              style: TextStyle(color: p.mutedText, fontSize: 12)),
          const SizedBox(height: 12),
          Center(
            child: HexPalette(
              selected: app.customColor,
              onPick: (c) => app.setCustomColor(c),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () async {
                final c = await showHexColorPicker(context, app.customColor, surface: p.surface, text: p.text);
                if (c != null) app.setCustomColor(c);
              },
              child: Text(tr('Outra cor (#RRGGBB)…'), style: TextStyle(color: p.accent)),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Memória: parâmetros, instruções permanentes e conectores

class _MemorySettingsBox extends StatefulWidget {
  const _MemorySettingsBox();

  @override
  State<_MemorySettingsBox> createState() => _MemorySettingsBoxState();
}

class _MemorySettingsBoxState extends State<_MemorySettingsBox> {
  late final _instructions =
      TextEditingController(text: AppScope.read(context).features.memory.instructions);

  @override
  void dispose() {
    _instructions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final m = app.features.memory;
    Widget slider(String label, int value, int min, int max, int step, ValueChanged<int> onChanged) => Row(
          children: [
            SizedBox(width: 230, child: Text(label, style: TextStyle(color: p.text, fontSize: 13))),
            Expanded(
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min.toDouble(),
                max: max.toDouble(),
                divisions: (max - min) ~/ step,
                activeColor: p.accent,
                label: '$value',
                onChanged: (v) => onChanged(v.round()),
              ),
            ),
            SizedBox(width: 48, child: Text('$value', textAlign: TextAlign.right, style: TextStyle(color: p.mutedText))),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section(tr('Configurar a memória')),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _switchRow(p, tr('Guardar sozinha'), tr('A {0} guarda o que você contar de importante, sem precisar pedir.', [app.assistantName]),
                  m.autoSave, (v) => m.configure(autoSave: v)),
              slider(tr('Fatos guardados no máximo'), m.maxFacts, 50, 5000, 50, (v) => m.configure(maxFacts: v)),
              slider(tr('Fatos usados em cada conversa'), m.contextFacts, 0, 300, 10, (v) => m.configure(contextFacts: v)),
              _note(p, tr('Mais fatos por conversa = respostas mais pessoais, mas cada pergunta fica maior (e mais cara na nuvem).')),
            ],
          ),
        ),
        _Section(tr('Instruções permanentes')),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _instructions,
                minLines: 3,
                maxLines: 8,
                style: TextStyle(color: p.text),
                decoration: _input(p, tr('Valem em toda conversa'),
                    hint: tr('Ex.: responda curto; chame os clientes pelo nome; orçamentos sempre em euros.')),
                onChanged: (v) => m.configure(instructions: v),
              ),
            ],
          ),
        ),
        _Section(tr('Conectores de memória')),
        const _ConnectorsBox(),
      ],
    );
  }
}

class _ConnectorsBox extends StatefulWidget {
  const _ConnectorsBox();

  @override
  State<_ConnectorsBox> createState() => _ConnectorsBoxState();
}

class _ConnectorsBoxState extends State<_ConnectorsBox> {
  late final _c = AppScope.read(context).features.connectors;
  late final _url = TextEditingController(text: _c.graphiti.url);
  late final _group = TextEditingController(text: _c.graphiti.group);
  late final _mem0Key = TextEditingController(text: _c.mem0.apiKey);
  late final _mem0User = TextEditingController(text: _c.mem0.userId);
  late final _notion = TextEditingController(text: _c.notion.token);
  String? _graphMsg, _codeMsg, _mem0Msg, _notionMsg;
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    _group.dispose();
    _mem0Key.dispose();
    _mem0User.dispose();
    _notion.dispose();
    super.dispose();
  }

  Widget _header(StephaniePalette p, Widget icon, String title, bool on) => Row(children: [
        SizedBox(width: 22, child: icon),
        const SizedBox(width: 10),
        Expanded(child: Text(title, style: TextStyle(color: p.text, fontSize: 14, fontWeight: FontWeight.w600))),
        StatusPill(on ? tr('conectado') : tr('desligado'), tone: on ? PillTone.ok : PillTone.neutral, palette: p),
      ]);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final c = _c;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Obsidian
        _Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(p, const Icon(Icons.diamond_outlined, size: 18, color: Color(0xFF8B6CEF)), 'Obsidian', c.obsidian.configured),
            _note(p, tr('Aponte o cofre (a pasta das suas notas). A {0} busca nas notas, cria notas na pasta Stephanie (com sua aprovação) e mantém a memória numa nota Memória.md.', [app.assistantName])),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: Text(c.obsidian.vault.isEmpty ? tr('Nenhum cofre escolhido.') : c.obsidian.vault,
                      style: TextStyle(color: p.mutedText, fontSize: 12))),
              if (c.obsidian.vault.isNotEmpty)
                TextButton(
                    onPressed: () => setState(() {
                          c.obsidian.vault = '';
                          c.changed();
                        }),
                    child: Text(tr('Desconectar'), style: TextStyle(color: p.mutedText))),
              FilledButton(
                style: _primary(p),
                onPressed: () async {
                  final f = await pickFolder(tr('Escolha o cofre do Obsidian'));
                  if (f == null) return;
                  setState(() => c.obsidian.vault = f);
                  c.changed();
                  final m = app.features.memory;
                  await c.obsidian.mirrorMemory([for (final x in m.facts) x.text], m.instructions);
                },
                child: Text(tr('Escolher cofre…')),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 10),
        // Graphiti
        _Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(p, const Icon(Icons.hub_rounded, size: 18, color: Color(0xFFE85D75)), 'Graphiti (Zep)', c.graphiti.configured),
            _note(p, tr('Grafo de conhecimento que guarda fatos com data e relações (quem, o quê, quando). Rode o servidor do Graphiti (Docker) e informe o endereço.')),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  flex: 3,
                  child: TextField(
                      controller: _url,
                      style: TextStyle(color: p.text),
                      decoration: _input(p, tr('Endereço do servidor'), hint: 'http://localhost:8000'))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: _group, style: TextStyle(color: p.text), decoration: _input(p, tr('Grupo'), hint: 'stephanie'))),
              const SizedBox(width: 8),
              FilledButton(
                style: _primary(p),
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        c.graphiti
                          ..url = _url.text.trim()
                          ..group = _group.text.trim();
                        c.changed();
                        final err = c.graphiti.configured ? await c.graphiti.test() : null;
                        if (mounted) {
                          setState(() {
                            _busy = false;
                            _graphMsg = !c.graphiti.configured
                                ? tr('Graphiti desligado.')
                                : (err ?? tr('Conectado ao Graphiti.'));
                          });
                        }
                      },
                child: Text(tr('Salvar e testar')),
              ),
            ]),
            if (_graphMsg != null) _note(p, _graphMsg!),
          ]),
        ),
        const SizedBox(height: 10),
        // Code Graph
        _Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(p, const Icon(Icons.account_tree_rounded, size: 18, color: Color(0xFF36C5A0)), 'Code Graph', c.codeGraph.configured),
            _note(p, tr('Mapa do código dos seus projetos: a {0} sabe onde cada função e classe está e em quais arquivos aparece. Tudo fica neste computador.', [app.assistantName])),
            for (final f in c.codeGraph.folders)
              _listRow(p,
                  leading: Icon(Icons.folder_outlined, size: 18, color: p.accent),
                  title: f.split(RegExp(r'[\\/]')).last,
                  subtitle: f,
                  trailing: IconButton(
                      onPressed: () => setState(() {
                            c.codeGraph.folders = c.codeGraph.folders.where((x) => x != f).toList();
                            c.changed();
                          }),
                      icon: Icon(Icons.close_rounded, size: 18, color: p.mutedText))),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: Text(_codeMsg ?? '', style: TextStyle(color: p.mutedText, fontSize: 12))),
              if (c.codeGraph.folders.isNotEmpty)
                TextButton(
                  onPressed: () async {
                    setState(() => _codeMsg = tr('Indexando…'));
                    await c.codeGraph.rebuild();
                    if (mounted) {
                      setState(() => _codeMsg = tr('{0} arquivos · {1} símbolos', [c.codeGraph.files, c.codeGraph.symbols.length]));
                    }
                  },
                  child: Text(tr('Indexar agora'), style: TextStyle(color: p.accent)),
                ),
              FilledButton(
                style: _primary(p),
                onPressed: () async {
                  final f = await pickFolder(tr('Escolha uma pasta de código'));
                  if (f == null) return;
                  setState(() => c.codeGraph.folders = [...c.codeGraph.folders, f]);
                  c.changed();
                },
                child: Text(tr('Adicionar pasta…')),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 10),
        // Logseq
        _Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(p, const Icon(Icons.account_tree_outlined, size: 18, color: Color(0xFF4F9DDE)), 'Logseq', c.logseq.configured),
            _note(p, tr('Aponte a pasta do grafo do Logseq. A {0} busca nas páginas e mantém a memória numa página "Stephanie Memória".', [app.assistantName])),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: Text(c.logseq.vault.isEmpty ? tr('Nenhuma pasta escolhida.') : c.logseq.vault,
                      style: TextStyle(color: p.mutedText, fontSize: 12))),
              if (c.logseq.vault.isNotEmpty)
                TextButton(
                    onPressed: () => setState(() {
                          c.logseq.vault = '';
                          c.changed();
                        }),
                    child: Text(tr('Desconectar'), style: TextStyle(color: p.mutedText))),
              FilledButton(
                style: _primary(p),
                onPressed: () async {
                  final f = await pickFolder(tr('Escolha a pasta do grafo do Logseq'));
                  if (f == null) return;
                  setState(() => c.logseq.vault = f);
                  c.changed();
                  final m = app.features.memory;
                  await c.logseq.mirrorMemory([for (final x in m.facts) x.text], m.instructions);
                },
                child: Text(tr('Escolher pasta…')),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 10),
        // Mem0
        _Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(p, const Icon(Icons.memory_rounded, size: 18, color: Color(0xFF9B87F5)), 'Mem0', c.mem0.configured),
            _note(p, tr('Memória de longo prazo num servidor: cada fato novo vai também para o Mem0, e a {0} consulta quando precisar. Crie a chave em app.mem0.ai.', [app.assistantName])),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  flex: 3,
                  child: TextField(
                      controller: _mem0Key,
                      obscureText: true,
                      style: TextStyle(color: p.text),
                      decoration: _input(p, tr('Chave da API do Mem0')))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: _mem0User, style: TextStyle(color: p.text), decoration: _input(p, tr('Usuário'), hint: 'stephanie'))),
              const SizedBox(width: 8),
              FilledButton(
                style: _primary(p),
                onPressed: () async {
                  c.mem0
                    ..apiKey = _mem0Key.text.trim()
                    ..userId = _mem0User.text.trim();
                  c.changed();
                  final err = c.mem0.configured ? await c.mem0.test() : null;
                  if (mounted) {
                    setState(() => _mem0Msg = !c.mem0.configured ? tr('Mem0 desligado.') : (err ?? tr('Conectado ao Mem0.')));
                  }
                },
                child: Text(tr('Salvar e testar')),
              ),
            ]),
            if (_mem0Msg != null) _note(p, _mem0Msg!),
          ]),
        ),
        const SizedBox(height: 10),
        // Notion
        _Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(p, Icon(Icons.article_outlined, size: 18, color: p.text), 'Notion', c.notion.configured),
            _note(p, tr('Crie uma integração interna em notion.so/my-integrations, cole o token aqui e compartilhe com ela as páginas que a {0} pode ler.', [app.assistantName])),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: _notion,
                      obscureText: true,
                      style: TextStyle(color: p.text),
                      decoration: _input(p, tr('Token da integração do Notion')))),
              const SizedBox(width: 8),
              FilledButton(
                style: _primary(p),
                onPressed: () async {
                  c.notion.token = _notion.text.trim();
                  c.changed();
                  final err = c.notion.configured ? await c.notion.test() : null;
                  if (mounted) {
                    setState(() =>
                        _notionMsg = !c.notion.configured ? tr('Notion desligado.') : (err ?? tr('Conectado ao Notion.')));
                  }
                },
                child: Text(tr('Salvar e testar')),
              ),
            ]),
            if (_notionMsg != null) _note(p, _notionMsg!),
          ]),
        ),
      ],
    );
  }
}
