part of 'settings_dialog.dart';

// ---------------------------------------------------------------------------
// Geral: nome da assistente

class _GeneralTab extends StatefulWidget {
  const _GeneralTab();

  @override
  State<_GeneralTab> createState() => _GeneralTabState();
}

class _GeneralTabState extends State<_GeneralTab> {
  late final _name =
      TextEditingController(text: AppScope.read(context).assistantName);
  String? _message;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save(String value) {
    final app = AppScope.read(context);
    app.setAssistantName(value);
    _name.text = app.assistantName;
    setState(() => _message = tr('Nome salvo: {0}.', [app.assistantName]));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(tr('Geral'), tr('Identidade da assistente.')),
        _Section(tr('Nome da assistente')),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('Aparece no título, na caixa de texto e no card de status. O padrão é {0}.', [kDefaultAssistantName]),
                style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _name,
                maxLength: 24,
                style: TextStyle(color: p.text),
                onSubmitted: _save,
                decoration: _input(p, tr('Nome'), hint: kDefaultAssistantName),
              ),
              // Nomes prontos: um clique troca. A Stephanie é a principal e
              // aparece para voltar sempre que outro nome estiver em uso.
              _NamePresets(current: app.assistantName, onPick: _save),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(app.dottedName,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: p.text,
                            fontSize: 16,
                            letterSpacing: 4,
                            fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: _primary(p),
                    onPressed: () => _save(_name.text),
                    child: Text(tr('Salvar nome')),
                  ),
                ],
              ),
              if (_message != null) ...[
                const SizedBox(height: 8),
                Text(_message!,
                    style: const TextStyle(
                        color: StephaniePalette.ok, fontSize: 12)),
              ],
            ],
          ),
        ),
        _Section(tr('Idioma')),
        const _LanguageBox(),
        _Section(tr('Tema')),
        const _ThemeBox(),
        _Section(tr('Interface')),
        const _InterfaceBox(),
        _Section(tr('Avisos e conversas')),
        _Box(
          child: Column(
            children: [
              _switchRow(
                  p,
                  tr('Alertas'),
                  tr('Avisa quando um servidor cair ou voltar, o disco passar de 90%, a temperatura subir, a bateria ficar baixa ou um compromisso estiver a 10 minutos.'),
                  app.alertsEnabled,
                  app.setAlertsEnabled),
              _switchRow(
                  p,
                  tr('Falar os alertas'),
                  tr('Além do aviso na tela, a assistente lê o alerta.'),
                  app.speakAlerts,
                  app.setSpeakAlerts),
              _switchRow(
                  p,
                  tr('Salvar conversas'),
                  tr('Guarda as conversas neste computador para retomar depois. Desligar apaga as salvas.'),
                  app.saveConversations,
                  app.setSaveConversations),
            ],
          ),
        ),
        _Section(tr('Área de trabalho')),
        const _DesktopBox(),
        if (DesktopShell.supported) ...[
          _Section(tr('Widgets na área de trabalho')),
          const _WidgetsBox(),
        ],
        _Section(tr('Resumo do dia')),
        const _BriefingBox(),
        _Section(tr('Levar para outro computador')),
        const _MoveBox(),
      ],
    );
  }
}

/// Cartões com nomes prontos para a assistente.
class _NamePresets extends StatelessWidget {
  const _NamePresets({required this.current, required this.onPick});

  final String current;
  final ValueChanged<String> onPick;

  /// Sugestões (personagens de assistentes do cinema).
  static List<String> get suggestions => ['Jarvis', 'Ultron', tr('Sexta-feira')];

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    final isDefault = current == kDefaultAssistantName;
    final names = [if (!isDefault) kDefaultAssistantName, ...suggestions];
    Widget card(String name) {
      final selected = name.toLowerCase() == current.toLowerCase();
      final back = name == kDefaultAssistantName;
      return Expanded(
        child: Material(
          color: selected ? p.accent.withValues(alpha: 0.12) : p.text.withValues(alpha: 0.04),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: selected || back ? p.accent : p.border),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: selected ? null : () => onPick(name),
            child: SizedBox(
              height: 56,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (back) ...[
                          Icon(Icons.undo_rounded, size: 15, color: p.accent),
                          const SizedBox(width: 6),
                        ] else if (selected) ...[
                          Icon(Icons.check_rounded, size: 15, color: p.accent),
                          const SizedBox(width: 6),
                        ],
                        Text(name,
                            style: TextStyle(
                                color: back ? p.accent : p.text, fontSize: 14, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  if (back)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(tr('principal'), style: TextStyle(color: p.mutedText, fontSize: 11)),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Sugestões'), style: TextStyle(color: p.mutedText, fontSize: 12)),
        const SizedBox(height: 8),
        Row(
          children: [
            for (var i = 0; i < names.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              card(names[i]),
            ],
          ],
        ),
      ],
    );
  }
}

Widget _switchRow(StephaniePalette p, String title, String subtitle, bool value,
        ValueChanged<bool> onChanged) =>
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: p.text, fontSize: 14)),
                Text(subtitle,
                    style: TextStyle(
                        color: p.mutedText, fontSize: 12, height: 1.35)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch(
              value: value, onChanged: onChanged, activeThumbColor: p.accent),
        ],
      ),
    );

// ---------------------------------------------------------------------------
// Peças comuns das abas de IA e voz

Widget _keyNotice(StephaniePalette p) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Icon(
              SecretStore.isProtected
                  ? Icons.lock_outline_rounded
                  : Icons.warning_amber_rounded,
              size: 14,
              color: SecretStore.isProtected
                  ? p.mutedText
                  : StephaniePalette.warn),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              SecretStore.isProtected
                  ? tr('As chaves ficam salvas só neste computador, criptografadas pela proteção do Windows.')
                  : tr('As chaves ficam salvas só neste computador, mas sem criptografia neste sistema.'),
              style: TextStyle(color: p.mutedText, fontSize: 11),
            ),
          ),
        ],
      ),
    );

Widget _providerChips<T>({
  required StephaniePalette p,
  required List<T> values,
  required T selected,
  required String Function(T) label,
  required ValueChanged<T> onSelected,
}) {
  return Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final v in values)
        ChoiceChip(
          label: Text(label(v)),
          selected: v == selected,
          onSelected: (_) => onSelected(v),
          selectedColor: p.accent.withValues(alpha: 0.18),
          labelStyle: TextStyle(
              color: v == selected ? p.text : p.mutedText, fontSize: 12),
          side: BorderSide(color: v == selected ? p.accent : p.border),
          backgroundColor: Colors.transparent,
          showCheckmark: false,
        ),
    ],
  );
}

Widget _helpBox(StephaniePalette p, String text) => Container(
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
              child: Text(text,
                  style: TextStyle(color: p.text, fontSize: 12, height: 1.4))),
        ],
      ),
    );

/// Lista de opções encontradas (modelos ou vozes) para escolher com um clique.
Widget _pickList(StephaniePalette p, List<String> items, String current,
    ValueChanged<String> onPick) {
  if (items.isEmpty) return const SizedBox.shrink();
  return Container(
    margin: const EdgeInsets.only(top: 8),
    constraints: const BoxConstraints(maxHeight: 150),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: p.border),
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final it in items)
            ActionChip(
              label: Text(it,
                  style: TextStyle(
                      fontSize: 11,
                      color: it == current ? p.text : p.mutedText)),
              onPressed: () => onPick(it),
              backgroundColor: it == current
                  ? p.accent.withValues(alpha: 0.18)
                  : Colors.transparent,
              side: BorderSide(color: it == current ? p.accent : p.border),
              visualDensity: VisualDensity.compact,
            ),
        ],
      ),
    ),
  );
}

Widget _resultText(String? message, bool error) => message == null
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(message,
            style: TextStyle(
                color: error ? StephaniePalette.bad : StephaniePalette.ok,
                fontSize: 12,
                height: 1.4)),
      );

Widget _activeMark(StephaniePalette p, bool active, VoidCallback onTap) =>
    IconButton(
      tooltip: active ? tr('Em uso') : tr('Usar este'),
      onPressed: onTap,
      icon: Icon(
          active
              ? Icons.radio_button_checked_rounded
              : Icons.radio_button_unchecked_rounded,
          color: active ? p.accent : p.mutedText,
          size: 20),
    );

String _errorText(Object e) => e is HttpFailure ? e.message : tr('Erro: {0}', [e]);

// ---------------------------------------------------------------------------
// Modelos de IA

class _ModelsTab extends StatefulWidget {
  const _ModelsTab();

  @override
  State<_ModelsTab> createState() => _ModelsTabState();
}

class _ModelsTabState extends State<_ModelsTab> {
  AiProvider _provider = AiProvider.anthropic;
  final _name = TextEditingController();
  final _key = TextEditingController();
  final _baseUrl =
      TextEditingController(text: AiProvider.anthropic.defaultBaseUrl);
  final _model =
      TextEditingController(text: AiProvider.anthropic.suggestedModel);
  List<String> _found = [];
  String? _message;
  bool _error = false;
  bool _busy = false;
  final _testing = <String>{};
  List<DiscoveredAi>? _discovered;
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && AppScope.read(context).live) _scan();
    });
  }

  Future<void> _scan() async {
    setState(() => _scanning = true);
    final found = await discoverAi();
    if (!mounted) return;
    final app = AppScope.read(context);
    if (app.autoConnectAi) app.applyDiscovery(found);
    setState(() {
      _discovered = found;
      _scanning = false;
    });
  }

  Widget _discoveredBox(AppController app, StephaniePalette p) {
    final found = _discovered;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Procura chaves de API já configuradas nas variáveis de ambiente (OPENAI_API_KEY, ANTHROPIC_API_KEY, GEMINI_API_KEY, XAI_API_KEY…) e IAs rodando no computador (Ollama, LM Studio, Jan, llama.cpp…).'),
                  style:
                      TextStyle(color: p.mutedText, fontSize: 12, height: 1.4),
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _scanning ? null : _scan,
                icon: _scanning
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: p.accent))
                    : Icon(Icons.radar_rounded, size: 18, color: p.accent),
                label: Text(_scanning ? tr('Procurando…') : tr('Procurar de novo'),
                    style: TextStyle(color: p.text)),
                style:
                    OutlinedButton.styleFrom(side: BorderSide(color: p.border)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (found != null && found.isEmpty)
            Text(
              tr('Nada encontrado. Para conectar sozinho, defina uma variável de ambiente com a chave (ex.: OPENAI_API_KEY) ou abra o Ollama ou o LM Studio.'),
              style: TextStyle(color: p.mutedText, fontSize: 12),
            ),
          for (final d in found ?? const <DiscoveredAi>[])
            _listRow(p,
                leading: Icon(
                  d.provider.isLocal
                      ? Icons.computer_rounded
                      : Icons.cloud_outlined,
                  size: 18,
                  color: d.ready ? p.accent : p.mutedText,
                ),
                title: d.ready
                    ? tr('{0} · {1} modelo(s)', [d.label, d.models.length])
                    : d.label,
                subtitle: d.problem ?? d.origin,
                trailing: !d.ready
                    ? StatusPill(tr('indisponível'),
                        tone: PillTone.warn, palette: p)
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (app.hasSource(d.sourceId))
                            StatusPill('conectado',
                                tone: PillTone.ok, palette: p)
                          else
                            TextButton(
                              onPressed: () => app.connectDiscovered(d),
                              child: Text(tr('Conectar'),
                                  style: TextStyle(color: p.accent)),
                            ),
                          PopupMenuButton<String>(
                            tooltip: tr('Conectar outro modelo'),
                            icon: Icon(Icons.add_rounded,
                                color: p.mutedText, size: 20),
                            onSelected: (m) =>
                                app.connectDiscovered(d, model: m),
                            itemBuilder: (_) => [
                              for (final m in d.models.take(60))
                                PopupMenuItem(
                                    value: m,
                                    child: Text(m,
                                        style: const TextStyle(fontSize: 13))),
                            ],
                          ),
                        ],
                      )),
          const SizedBox(height: 4),
          Row(
            children: [
              Switch(
                value: app.autoConnectAi,
                onChanged: app.setAutoConnectAi,
                activeThumbColor: p.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    tr('Conectar automaticamente o que for encontrado ao abrir o app'),
                    style: TextStyle(color: p.text, fontSize: 12)),
              ),
            ],
          ),
          Text(
            tr('Assinaturas de app (ChatGPT Plus, Claude Pro, Gemini Advanced, SuperGrok) não dão acesso por API: para esses serviços é preciso uma chave de API própria.'),
            style: TextStyle(color: p.mutedText, fontSize: 11, height: 1.4),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    for (final c in [_name, _key, _baseUrl, _model]) {
      c.dispose();
    }
    super.dispose();
  }

  void _setProvider(AiProvider p) => setState(() {
        _provider = p;
        _baseUrl.text = p.defaultBaseUrl;
        _model.text = p.suggestedModel;
        _found = [];
        _message = null;
      });

  AiModelConfig _draft() => AiModelConfig(
        id: newId(),
        name: _name.text.trim().isEmpty
            ? '${_provider.label.split(' (').first} · ${_model.text.trim()}'
            : _name.text.trim(),
        provider: _provider,
        baseUrl: _baseUrl.text.trim(),
        model: _model.text.trim(),
        apiKey: _key.text.trim(),
      );

  bool _validate({bool needModel = true}) {
    String? problem;
    if (_provider.needsKey && _key.text.trim().isEmpty) {
      problem = tr('Cole a chave da API.');
    }
    if (!RegExp(r'^https?://').hasMatch(_baseUrl.text.trim())) {
      problem = tr('Endereço inválido.');
    }
    if (needModel && _model.text.trim().isEmpty) {
      problem = tr('Escolha ou digite o modelo.');
    }
    if (problem != null) {
      setState(() {
        _message = problem;
        _error = true;
      });
    }
    return problem == null;
  }

  Future<void> _list() async {
    if (!_validate(needModel: false)) return;
    setState(() {
      _busy = true;
      _message = tr('Buscando modelos…');
      _error = false;
    });
    try {
      final list = await AiClient(_draft()).listModels();
      setState(() {
        _found = list;
        _message = list.isEmpty
            ? tr('Nenhum modelo encontrado.')
            : tr('{0} modelos encontrados. Clique em um.', [list.length]);
        _error = list.isEmpty;
      });
    } catch (e) {
      setState(() {
        _message = _errorText(e);
        _error = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    if (!_validate()) return;
    final app = AppScope.read(context);
    final cfg = _draft();
    setState(() {
      _busy = true;
      _message = tr('Conectando e testando…');
      _error = false;
    });
    try {
      final sw = Stopwatch()..start();
      final reply = await AiClient(cfg).test(app.assistantName);
      cfg.lastOk = true;
      app.addModel(cfg);
      for (final c in [_name, _key]) {
        c.clear();
      }
      setState(() {
        _found = [];
        _message =
            tr('Conectado em {0} s. Resposta: "{1}"', [(sw.elapsedMilliseconds / 1000).toStringAsFixed(1), reply.text.trim()]);
        _error = false;
      });
    } catch (e) {
      setState(() {
        _message = tr('Não conectou: {0}', [_errorText(e)]);
        _error = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retest(AiModelConfig m) async {
    final app = AppScope.read(context);
    setState(() => _testing.add(m.id));
    try {
      await AiClient(m).test(app.assistantName);
      app.setModelStatus(m.id, true);
    } catch (e) {
      app.setModelStatus(m.id, false);
      if (mounted) {
        setState(() {
          _message = '${m.name}: ${_errorText(e)}';
          _error = true;
        });
      }
    } finally {
      if (mounted) setState(() => _testing.remove(m.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
            tr('Modelos de IA'),
            tr('O cérebro da {0}. Conecte modelos na nuvem (Claude, GPT, Gemini, Grok) ou que rodam no próprio computador (Ollama, LM Studio). O marcado é o que está em uso.', [app.assistantName])),
        _Section(tr('Papel da assistente')),
        const _RoleBox(),
        _Section(tr('Este computador')),
        const _HardwareBox(),
        _Section(tr('Encontrados neste computador')),
        _discoveredBox(app, p),
        _Section(tr('Suas assinaturas')),
        const _SubscriptionsBox(),
        if (app.models.isNotEmpty) ...[
          _Section(tr('Conectados')),
          _Box(
            child: Column(
              children: [
                for (final m in app.models)
                  _listRow(p,
                      leading: _activeMark(p, m.id == app.activeModelId,
                          () => app.setActiveModel(m.id)),
                      title: m.name,
                      subtitle: '${m.provider.label} · ${m.model}',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_testing.contains(m.id))
                            StatusPill(tr('testando…'),
                                tone: PillTone.neutral, palette: p)
                          else
                            StatusPill(
                              switch (m.lastOk) {
                                true => 'ok',
                                false => 'erro',
                                null => tr('não testado')
                              },
                              tone: switch (m.lastOk) {
                                true => PillTone.ok,
                                false => PillTone.bad,
                                null => PillTone.neutral,
                              },
                              palette: p,
                            ),
                          IconButton(
                            tooltip: tr('Testar de novo'),
                            onPressed: _testing.contains(m.id)
                                ? null
                                : () => _retest(m),
                            icon: Icon(Icons.refresh_rounded,
                                color: p.mutedText, size: 20),
                          ),
                          IconButton(
                            tooltip: tr('Remover'),
                            onPressed: () => app.removeModel(m.id),
                            icon: Icon(Icons.delete_outline_rounded,
                                color: p.mutedText, size: 20),
                          ),
                        ],
                      )),
              ],
            ),
          ),
        ],
        _Section(tr('Adicionar modelo')),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _providerChips<AiProvider>(
                p: p,
                values: [for (final v in AiProvider.values) if (v != AiProvider.subscription) v],
                selected: _provider,
                label: (v) => v.label,
                onSelected: _setProvider,
              ),
              const SizedBox(height: 12),
              _helpBox(p, _provider.help),
              const SizedBox(height: 14),
              TextField(
                controller: _name,
                style: TextStyle(color: p.text),
                decoration: _input(p, tr('Nome (opcional)'),
                    hint: tr('Ex.: Claude principal, Llama local')),
              ),
              const SizedBox(height: 10),
              if (_provider.needsKey ||
                  _provider == AiProvider.openaiCompatible) ...[
                TextField(
                  controller: _key,
                  obscureText: true,
                  style: TextStyle(color: p.text),
                  decoration: _input(
                      p,
                      _provider.needsKey
                          ? tr('Chave da API')
                          : tr('Chave da API (só se o serviço pedir)')),
                ),
                const SizedBox(height: 10),
              ],
              if (_provider.isLocal) ...[
                TextField(
                  controller: _baseUrl,
                  style: TextStyle(color: p.text),
                  decoration: _input(p, tr('Endereço do servidor')),
                ),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _model,
                      style: TextStyle(color: p.text),
                      decoration: _input(p, tr('Modelo'),
                          hint: tr('Escolha em "Buscar modelos"')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _busy ? null : _list,
                    style: OutlinedButton.styleFrom(
                        side: BorderSide(color: p.border)),
                    child:
                        Text(tr('Buscar modelos'), style: TextStyle(color: p.text)),
                  ),
                ],
              ),
              _pickList(p, _found, _model.text,
                  (v) => setState(() => _model.text = v)),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  style: _primary(p),
                  onPressed: _busy ? null : _add,
                  child: Text(tr('Testar e conectar')),
                ),
              ),
              _resultText(_message, _error),
              _keyNotice(p),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Vozes

class _VoicesTab extends StatefulWidget {
  const _VoicesTab();

  @override
  State<_VoicesTab> createState() => _VoicesTabState();
}

class _VoicesTabState extends State<_VoicesTab> {
  VoiceProvider _provider = VoiceProvider.system;
  final _name = TextEditingController();
  final _key = TextEditingController();
  final _region = TextEditingController(text: 'brazilsouth');
  final _voice = TextEditingController();
  final _model = TextEditingController(text: 'gpt-4o-mini-tts');
  final _piperExe = TextEditingController();
  final _piperModel = TextEditingController();
  List<String> _found = [];
  String? _message;
  bool _error = false;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [
      _name,
      _key,
      _region,
      _voice,
      _model,
      _piperExe,
      _piperModel
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _setProvider(VoiceProvider v) => setState(() {
        _provider = v;
        _voice.text = v.suggestedVoice;
        _found = [];
        _message = null;
      });

  VoiceConfig _draft() => VoiceConfig(
        id: newId(),
        name: _name.text.trim().isEmpty
            ? '${_provider.label.split(' (').first} · ${_provider == VoiceProvider.piper ? _piperModel.text.split(RegExp(r'[\\/]')).last : _voice.text.trim()}'
            : _name.text.trim(),
        provider: _provider,
        voice: _voice.text.trim(),
        apiKey: _key.text.trim(),
        region: _region.text.trim(),
        model: _model.text.trim(),
        piperExe: _piperExe.text.trim().replaceAll('"', ''),
        piperModel: _piperModel.text.trim().replaceAll('"', ''),
      );

  bool _validate() {
    String? problem;
    if (_provider.needsKey && _key.text.trim().isEmpty) {
      problem = tr('Cole a chave da API.');
    }
    if (_provider == VoiceProvider.azure && _region.text.trim().isEmpty) {
      problem = tr('Informe a região do Azure.');
    }
    if (_provider == VoiceProvider.piper &&
        (_piperExe.text.trim().isEmpty || _piperModel.text.trim().isEmpty)) {
      problem = tr('Informe o caminho do piper e da voz .onnx.');
    }
    if (_provider == VoiceProvider.elevenlabs && _voice.text.trim().isEmpty) {
      problem = tr('Escolha uma voz em "Buscar vozes".');
    }
    if (problem != null) {
      setState(() {
        _message = problem;
        _error = true;
      });
    }
    return problem == null;
  }

  Future<void> _list() async {
    if (_provider.needsKey && _key.text.trim().isEmpty) {
      setState(() {
        _message = tr('Cole a chave da API.');
        _error = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = tr('Buscando vozes…');
      _error = false;
    });
    try {
      final list = await VoiceEngine(_draft()).listVoices();
      setState(() {
        _found = list;
        _message = list.isEmpty
            ? tr('Nenhuma voz encontrada.')
            : tr('{0} vozes. Clique em uma.', [list.length]);
        _error = list.isEmpty;
      });
    } catch (e) {
      setState(() {
        _message = _errorText(e);
        _error = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _sample() =>
      tr('Olá, eu sou a {0}.', [AppScope.read(context).assistantName]);

  Future<void> _listen(VoiceConfig cfg) async {
    setState(() {
      _busy = true;
      _message = tr('Falando…');
      _error = false;
    });
    try {
      await VoiceEngine(cfg).speak(_sample());
      setState(() {
        _message = tr('Voz funcionando.');
        _error = false;
      });
    } catch (e) {
      setState(() {
        _message = _errorText(e);
        _error = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    if (!_validate()) return;
    final cfg = _draft();
    AppScope.read(context).addVoice(cfg);
    for (final c in [_name, _key]) {
      c.clear();
    }
    setState(() {
      _found = [];
      _message = tr('Voz adicionada.');
      _error = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
            tr('Vozes'),
            tr('Como a {0} fala. Use vozes locais (do Windows ou baixadas com o Piper), que funcionam sem internet, ou vozes da nuvem. A marcada é a que está em uso.', [app.assistantName])),
        _Section(tr('Vozes neurais locais')),
        const _NeuralVoicesBox(),
        if (app.voices.isNotEmpty) ...[
          _Section(tr('Instaladas')),
          _Box(
            child: Column(
              children: [
                for (final v in app.voices)
                  _listRow(p,
                      leading: _activeMark(p, v.id == app.activeVoiceId,
                          () => app.setActiveVoice(v.id)),
                      title: v.name,
                      subtitle:
                          '${v.provider.label}${v.summary.isEmpty ? '' : ' · ${v.summary}'}',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: tr('Ouvir'),
                            onPressed: _busy ? null : () => _listen(v),
                            icon: Icon(Icons.play_circle_outline_rounded,
                                color: p.accent, size: 20),
                          ),
                          IconButton(
                            tooltip: tr('Remover'),
                            onPressed: () => app.removeVoice(v.id),
                            icon: Icon(Icons.delete_outline_rounded,
                                color: p.mutedText, size: 20),
                          ),
                        ],
                      )),
              ],
            ),
          ),
        ],
        _Section(tr('Adicionar voz')),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _providerChips<VoiceProvider>(
                p: p,
                values: VoiceProvider.values,
                selected: _provider,
                label: (v) => v.label,
                onSelected: _setProvider,
              ),
              const SizedBox(height: 12),
              _helpBox(p, _provider.help),
              const SizedBox(height: 14),
              TextField(
                controller: _name,
                style: TextStyle(color: p.text),
                decoration: _input(p, tr('Nome (opcional)'),
                    hint: tr('Ex.: Francisca, Voz local')),
              ),
              const SizedBox(height: 10),
              if (_provider.needsKey) ...[
                TextField(
                  controller: _key,
                  obscureText: true,
                  style: TextStyle(color: p.text),
                  decoration: _input(p, tr('Chave da API')),
                ),
                const SizedBox(height: 10),
              ],
              if (_provider == VoiceProvider.azure) ...[
                TextField(
                  controller: _region,
                  style: TextStyle(color: p.text),
                  decoration:
                      _input(p, tr('Região'), hint: tr('brazilsouth, westeurope…')),
                ),
                const SizedBox(height: 10),
              ],
              if (_provider == VoiceProvider.openai) ...[
                TextField(
                  controller: _model,
                  style: TextStyle(color: p.text),
                  decoration: _input(p, tr('Modelo de voz')),
                ),
                const SizedBox(height: 10),
              ],
              if (_provider == VoiceProvider.piper) ...[
                TextField(
                  controller: _piperExe,
                  style: TextStyle(color: p.text),
                  decoration: _input(p, tr('Caminho do piper.exe'),
                      hint: r'C:\piper\piper.exe'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _piperModel,
                  style: TextStyle(color: p.text),
                  decoration: _input(p, tr('Caminho da voz .onnx'),
                      hint: r'C:\piper\pt_BR-faber-medium.onnx'),
                ),
                const SizedBox(height: 10),
              ] else
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _voice,
                        style: TextStyle(color: p.text),
                        decoration: _input(p, tr('Voz'),
                            hint: _provider == VoiceProvider.system
                                ? tr('Vazio = voz padrão do Windows')
                                : null),
                      ),
                    ),
                    if (_provider.canList) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _busy ? null : _list,
                        style: OutlinedButton.styleFrom(
                            side: BorderSide(color: p.border)),
                        child: Text(tr('Buscar vozes'),
                            style: TextStyle(color: p.text)),
                      ),
                    ],
                  ],
                ),
              _pickList(p, _found, _voice.text,
                  (v) => setState(() => _voice.text = v)),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _validate() ? _listen(_draft()) : null,
                    icon: Icon(Icons.volume_up_rounded,
                        size: 18, color: p.accent),
                    label: Text(tr('Ouvir teste'), style: TextStyle(color: p.text)),
                    style: OutlinedButton.styleFrom(
                        side: BorderSide(color: p.border)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: _primary(p),
                    onPressed: _busy ? null : _add,
                    child: Text(tr('Adicionar voz')),
                  ),
                ],
              ),
              _resultText(_message, _error),
              if (_provider.needsKey) _keyNotice(p),
            ],
          ),
        ),
        _Section(tr('Reconhecimento de fala (microfone)')),
        const _SttBox(),
        _Section(tr('Acordar a assistente')),
        const _WakeBox(),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Reconhecimento de fala

class _SttBox extends StatefulWidget {
  const _SttBox();

  @override
  State<_SttBox> createState() => _SttBoxState();
}

class _SttBoxState extends State<_SttBox> {
  late SttConfig _c = AppScope.read(context).stt;
  late final _key = TextEditingController(text: _c.apiKey);
  late final _baseUrl = TextEditingController(text: _c.baseUrl);
  late final _model = TextEditingController(text: _c.model);
  late final _exe = TextEditingController(text: _c.whisperExe);
  late final _bin = TextEditingController(text: _c.whisperModel);
  late final _lang = TextEditingController(text: _c.language);
  String? _message;
  bool _error = false;
  bool _testing = false;
  WhisperModelSize _size = WhisperModelSize.base;

  @override
  void dispose() {
    for (final c in [_key, _baseUrl, _model, _exe, _bin, _lang]) {
      c.dispose();
    }
    super.dispose();
  }

  void _show(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _error = error;
    });
  }

  SttConfig _read() => _c.copyWith(
        apiKey: _key.text.trim(),
        baseUrl: _baseUrl.text.trim(),
        model: _model.text.trim(),
        whisperExe: _exe.text.trim().replaceAll('"', ''),
        whisperModel: _bin.text.trim().replaceAll('"', ''),
        language: _lang.text.trim().isEmpty ? 'pt' : _lang.text.trim(),
      );

  void _save() {
    final app = AppScope.read(context);
    _c = _read();
    app.setStt(_c);
    final engine = SttEngine.resolve(_c, app.models);
    _show(
      engine == null
          ? tr('Salvo, mas ainda não há como transcrever: falta chave ou caminho.')
          : tr('Salvo. Em uso: {0}.', [engine.description]),
      error: engine == null,
    );
  }

  /// Ouve uma fala (até 10 s) e mostra o que foi entendido.
  Future<void> _test() async {
    final app = AppScope.read(context);
    final engine = SttEngine.resolve(_read(), app.models);
    if (engine == null) {
      _show(tr('Escolha e configure um motor primeiro.'), error: true);
      return;
    }
    if (app.voice.listening) app.voice.stop();
    if (engine.listensDirectly) {
      setState(() => _testing = true);
      _show(tr('Fale uma frase agora…'));
      try {
        final text =
            await WindowsDictation.listenOnce(language: engine.language);
        _show(
            text.isEmpty
                ? tr('Não ouvi nada. Confira o microfone.')
                : tr('Entendi: "{0}"', [text]),
            error: text.isEmpty);
      } catch (e) {
        _show(e is StateError ? e.message : '$e', error: true);
      } finally {
        if (mounted) setState(() => _testing = false);
      }
      return;
    }
    final done = Completer<Uint8List?>();
    final rec = MicRecorder(
      onUtterance: (wav) {
        if (!done.isCompleted) done.complete(wav);
      },
      onError: (m) {
        if (!done.isCompleted) done.completeError(m);
      },
    );
    try {
      rec.start();
    } catch (e) {
      rec.dispose();
      _show(
          tr('Não consegui abrir o microfone: {0}', [e is StateError ? e.message : e]),
          error: true);
      return;
    }
    setState(() => _testing = true);
    _show(tr('Fale uma frase agora…'));
    try {
      final wav = await done.future
          .timeout(const Duration(seconds: 10), onTimeout: () => null);
      rec.dispose();
      if (wav == null) {
        _show(tr('Não ouvi nada. Confira o microfone e o volume.'), error: true);
        return;
      }
      _show(tr('Transcrevendo…'));
      final text = VoiceLoop.cleanTranscript(await engine.transcribe(wav));
      _show(
          text.isEmpty
              ? tr('Ouvi um som, mas não entendi palavras.')
              : tr('Entendi: "{0}"', [text]),
          error: text.isEmpty);
    } catch (e) {
      _show(e is HttpFailure ? e.message : '$e', error: true);
    } finally {
      rec.dispose();
      if (mounted) setState(() => _testing = false);
    }
  }

  /// Instala o whisper.cpp pelo próprio app e passa a usá-lo.
  Future<void> _installLocal(AppController app) async {
    try {
      final (exe, model) = await app.whisper.install(_size);
      _c = _read().copyWith(
          provider: SttProvider.auto, whisperExe: exe, whisperModel: model);
      _exe.text = exe;
      _bin.text = model;
      app.setStt(_c);
      _show(tr('Transcrição local instalada. O microfone já pode ser usado.'));
    } catch (_) {
      _show(app.whisper.error ?? tr('Falha na instalação.'), error: true);
    }
  }

  Widget _localInstallCard(
      AppController app, StephaniePalette p, SttEngine? engine) {
    final w = app.whisper;
    // Instalada = programa e modelo existem; em uso = é o motor escolhido agora.
    final installed = WhisperInstaller.findExe() != null &&
        (WhisperInstaller.findModel(WhisperModelSize.small) ??
                WhisperInstaller.findModel(WhisperModelSize.base)) !=
            null;
    final inUse = engine?.provider == SttProvider.whisperLocal;
    return ListenableBuilder(
      listenable: w,
      builder: (context, _) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.accent.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.accent.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.offline_bolt_outlined, size: 18, color: p.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    inUse
                        ? tr('Transcrição local em uso: funciona sem internet e sua voz não sai do computador.')
                        : installed
                            ? tr('A transcrição local está instalada, mas não está em uso. Ela é a mais confiável neste computador.')
                            : tr('Recomendado: transcrição local (whisper.cpp). Funciona sem internet, sem chave, e sua voz não sai do computador.'),
                    style: TextStyle(color: p.text, fontSize: 12, height: 1.4),
                  ),
                ),
                if (inUse)
                  StatusPill(tr('em uso'), tone: PillTone.ok, palette: p)
                else if (installed)
                  FilledButton(
                    style: _primary(p),
                    onPressed: () {
                      _c = _read().copyWith(provider: SttProvider.whisperLocal);
                      app.setStt(_c);
                      _show(tr('Agora o microfone usa a transcrição local.'));
                    },
                    child: Text(tr('Usar a transcrição local')),
                  ),
              ],
            ),
            if (installed) const _GpuWhisperRow(),
            if (!installed) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _providerChips<WhisperModelSize>(
                      p: p,
                      values: WhisperModelSize.values,
                      selected: _size,
                      label: (v) => v.label,
                      onSelected:
                          w.busy ? (_) {} : (v) => setState(() => _size = v),
                    ),
                  ),
                  FilledButton.icon(
                    style: _primary(p),
                    onPressed: w.busy ? null : () => _installLocal(app),
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(w.busy ? tr('Instalando…') : tr('Instalar')),
                  ),
                ],
              ),
            ],
            if (w.busy || (w.status != null && !installed)) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: LinearProgressIndicator(
                  value: w.progress,
                  minHeight: 5,
                  color: p.accent,
                  backgroundColor: p.text.withValues(alpha: 0.07),
                ),
              ),
              const SizedBox(height: 6),
              Text(w.status ?? '',
                  style: TextStyle(color: p.mutedText, fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final engine = SttEngine.resolve(_c, app.models);
    final needsKey = _c.provider == SttProvider.openai ||
        _c.provider == SttProvider.groq ||
        _c.provider == SttProvider.openaiCompatible;
    final local = _c.provider == SttProvider.whisperLocal ||
        _c.provider == SttProvider.auto;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(engine == null ? Icons.mic_off_rounded : Icons.mic_rounded,
                  size: 18,
                  color: engine == null ? StephaniePalette.warn : p.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  engine == null
                      ? tr('Nenhum motor disponível ainda. Configure um abaixo para usar o microfone.')
                      : tr('Em uso: {0}', [engine.description]),
                  style: TextStyle(color: p.text, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _localInstallCard(app, p, engine),
          // A fala do Windows só ouve com o reconhecimento online ligado.
          if (engine?.provider == SttProvider.windows &&
              !WindowsDictation.onlineSpeechAccepted()) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: StephaniePalette.warn.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 18, color: StephaniePalette.warn),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(WindowsDictation.privacyMessage,
                        style: TextStyle(
                            color: p.text, fontSize: 12, height: 1.4)),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () =>
                        openUrl(WindowsDictation.privacySettingsUrl),
                    style: OutlinedButton.styleFrom(
                        side: BorderSide(color: p.border)),
                    child: Text(tr('Abrir no Windows'),
                        style: TextStyle(color: p.text)),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          _providerChips<SttProvider>(
            p: p,
            // "Fala do Windows" só aparece no Windows.
            values: [
              for (final v in SttProvider.values)
                if (v != SttProvider.windows || Platform.isWindows) v,
            ],
            selected: _c.provider,
            label: (v) => v.label,
            onSelected: (v) =>
                setState(() => _c = _read().copyWith(provider: v)),
          ),
          const SizedBox(height: 12),
          _helpBox(p, _c.provider.help),
          const SizedBox(height: 12),
          if (needsKey) ...[
            TextField(
              controller: _key,
              obscureText: true,
              style: TextStyle(color: p.text),
              decoration: _input(
                  p,
                  _c.provider == SttProvider.openaiCompatible
                      ? tr('Chave (só se o servidor pedir)')
                      : tr('Chave da API (vazio = a do modelo conectado ou da variável)')),
            ),
            const SizedBox(height: 10),
          ],
          if (_c.provider == SttProvider.openaiCompatible) ...[
            TextField(
              controller: _baseUrl,
              style: TextStyle(color: p.text),
              decoration:
                  _input(p, tr('Endereço'), hint: 'http://localhost:8000/v1'),
            ),
            const SizedBox(height: 10),
          ],
          if (needsKey) ...[
            TextField(
              controller: _model,
              style: TextStyle(color: p.text),
              decoration: _input(p, tr('Modelo (opcional)'),
                  hint: _c.provider == SttProvider.groq
                      ? 'whisper-large-v3-turbo'
                      : 'whisper-1'),
            ),
            const SizedBox(height: 10),
          ],
          if (local) ...[
            TextField(
              controller: _exe,
              style: TextStyle(color: p.text),
              decoration: _input(p, tr('whisper.cpp: caminho do whisper-cli.exe'),
                  hint: 'C:\\whisper\\whisper-cli.exe'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _bin,
              style: TextStyle(color: p.text),
              decoration: _input(p, tr('whisper.cpp: caminho do modelo .bin'),
                  hint: 'C:\\whisper\\ggml-small.bin'),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              SizedBox(
                width: 120,
                child: TextField(
                  controller: _lang,
                  style: TextStyle(color: p.text),
                  decoration: _input(p, tr('Idioma'), hint: 'pt'),
                ),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _testing ? null : _test,
                icon: Icon(Icons.mic_none_rounded, size: 18, color: p.accent),
                label: Text(_testing ? tr('Ouvindo…') : tr('Testar microfone'),
                    style: TextStyle(color: p.text)),
                style:
                    OutlinedButton.styleFrom(side: BorderSide(color: p.border)),
              ),
              const SizedBox(width: 8),
              FilledButton(
                  style: _primary(p),
                  onPressed: _save,
                  child: Text(tr('Salvar'))),
            ],
          ),
          _resultText(_message, _error),
          if (needsKey) _keyNotice(p),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Acordar: "Ei, Stephanie", palmas e estalos

class _WakeBox extends StatelessWidget {
  const _WakeBox();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final hasLocal = app.wake.localEngine != null;
    return ListenableBuilder(
      listenable: app.wake,
      builder: (context, _) => _Box(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Com uma destas opções ligada, o microfone fica em espera. Ao acordar, toca um sinal e a {0} ouve o seu pedido. Palmas e estalos são reconhecidos no próprio computador; nada é gravado nem enviado.', [app.assistantName]),
              style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 8),
            _switchRow(
              p,
              '"Ei, ${app.assistantName}"',
              hasLocal
                  ? tr('Diga o nome dela para acordar, ou já faça o pedido: "Ei, {0}, como está o servidor?".', [app.assistantName])
                  : tr('Precisa da transcrição local (whisper.cpp) instalada acima.'),
              app.wakeWord && hasLocal,
              hasLocal ? (v) => app.setWake(word: v) : (_) {},
            ),
            _switchRow(
                p,
                tr('Duas palmas'),
                tr('Bata palmas duas vezes, com um intervalo curto.'),
                app.wakeClaps,
                (v) => app.setWake(claps: v)),
            _switchRow(
                p,
                tr('Dois estalos de dedo'),
                tr('Estale os dedos duas vezes seguidas.'),
                app.wakeSnaps,
                (v) => app.setWake(snaps: v)),
            if (app.wakeClaps || app.wakeSnaps) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(tr('Sensibilidade'),
                      style: TextStyle(color: p.text, fontSize: 13)),
                  Expanded(
                    child: Slider(
                      value: app.wakeSensitivity,
                      onChanged: (v) => app.setWake(sensitivity: v),
                      activeColor: p.accent,
                    ),
                  ),
                  Text(
                      app.wakeSensitivity < 0.34
                          ? 'baixa'
                          : app.wakeSensitivity < 0.67
                              ? tr('média')
                              : 'alta',
                      style: TextStyle(color: p.mutedText, fontSize: 12)),
                ],
              ),
              _CalibrationLine(app: app),
            ],
            if (app.wake.wanted && !app.wake.running && app.live)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                    tr('O modo de espera não está rodando (o microfone pode estar ocupado).'),
                    style: const TextStyle(
                        color: StephaniePalette.warn, fontSize: 12)),
              ),
          ],
        ),
      ),
    );
  }
}

class _CalibrationLine extends StatelessWidget {
  const _CalibrationLine({required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) {
    final p = app.palette;
    return ValueListenableBuilder<TransientEvent?>(
      valueListenable: app.wake.lastEvent,
      builder: (context, e, _) => Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: p.accent.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(Icons.graphic_eq_rounded, size: 18, color: p.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                e == null
                    ? tr('Calibrar: bata uma palma ou estale os dedos perto do microfone e veja aqui o que foi detectado.')
                    : tr('Último som: {0} · volume {1}% · agudos {2}{3}', [e.kind == TransientKind.clap ? 'PALMA' : 'ESTALO', (e.level / 327.67).round(), e.brightness.toStringAsFixed(2), e.kind == TransientKind.clap && !app.wakeClaps || e.kind == TransientKind.snap && !app.wakeSnaps ? ' (tipo desligado)' : '']),
                style: TextStyle(color: p.text, fontSize: 12, height: 1.4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Suas assinaturas: conversar pelo Claude Code, Codex, Gemini CLI ou Copilot CLI

class _SubscriptionsBox extends StatefulWidget {
  const _SubscriptionsBox();

  @override
  State<_SubscriptionsBox> createState() => _SubscriptionsBoxState();
}

class _SubscriptionsBoxState extends State<_SubscriptionsBox> {
  final _found = <SubTool, FoundTool?>{};
  SubTool? _help;
  final _busy = <SubTool>{};
  final _status = <SubTool, String>{};
  bool _readingCodex = false;
  String? _codexMessage;

  @override
  void initState() {
    super.initState();
    _scan();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && AppScope.read(context).live) AppScope.read(context).refreshSubscriptionUsage();
    });
  }

  void _scan() {
    final finder = ToolFinder();
    for (final t in SubTool.values) {
      _found[t] = finder.find(t);
    }
  }

  /// Ligar: se o programa não estiver instalado, instala sozinho e abre o login.
  Future<void> _toggle(AppController app, SubTool t, bool on) async {
    if (!on) {
      app.disableSubscription(t);
      setState(() => _status.remove(t));
      return;
    }
    setState(_scan);
    if (_found[t] == null) {
      setState(() {
        _busy.add(t);
        _help = null;
        _status[t] = tr('Instalando o {0}…', [t.tool]);
      });
      final why = await installSubscriptionTool(t, (m) {
        if (mounted) setState(() => _status[t] = tr(m));
      });
      if (!mounted) return;
      setState(() {
        _busy.remove(t);
        _scan();
      });
      if (why != null || _found[t] == null) {
        setState(() {
          _status[t] = tr('Não deu para instalar sozinho: {0}', [why ?? '']);
          _help = t;
        });
        return;
      }
      app.enableSubscription(t);
      await _signIn(t);
      return;
    }
    app.enableSubscription(t);
    setState(() => _status.remove(t));
  }

  Future<void> _signIn(SubTool t) async {
    final ok = await AppScope.read(context).signInSubscription(t);
    if (!mounted) return;
    setState(() => _status[t] = ok
        ? tr('Entre com a sua conta na janela que abriu. Depois é só conversar.')
        : tr('Abra um terminal e digite: {0}', [t.signIn]));
  }

  Future<void> _readCodex(AppController app) async {
    setState(() {
      _readingCodex = true;
      _codexMessage = null;
    });
    final ok = await app.refreshSubscriptionUsage();
    if (!mounted) return;
    setState(() {
      _readingCodex = false;
      _codexMessage = ok ? null : tr('O Codex não respondeu. Confira se você entrou com "codex login".');
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.subscriptionInstalling, app.subscriptionLogin]),
      builder: (context, _) {
        final installing = app.subscriptionInstalling.value;
        if (installing.isEmpty && _wasInstalling) {
          // Terminou a instalação automática: procura de novo.
          _wasInstalling = false;
          _scan();
        }
        if (installing.isNotEmpty) _wasInstalling = true;
        return _content(app, installing);
      },
    );
  }

  bool _wasInstalling = false;

  String _installText(SubTool t, String m) =>
      m.startsWith('Instalando o ') ? tr('Instalando o {0}…', [t.tool]) : tr(m);

  Widget _content(AppController app, Map<SubTool, String> installing) {
    final p = app.palette;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _helpBox(
              p,
              tr('Converse pela assinatura que você já paga, sem chave de API. Quem responde é o programa oficial de cada empresa, com o login que você fez nele. A {0} não lê senha nem chave e só pede respostas, sem deixar o programa rodar comandos ou mexer em arquivos.',
                  [app.assistantName])),
          const SizedBox(height: 8),
          for (final t in SubTool.values) ...[
            _listRow(p,
                leading: Icon(
                    _found[t] != null ? Icons.verified_outlined : Icons.download_outlined,
                    color: _found[t] != null ? p.accent : p.mutedText,
                    size: 20),
                title: '${t.plan} · ${t.tool}',
                subtitle: _found[t] == null
                    ? tr('Não instalado')
                    : app.subscriptionLogin.value[t] == false
                        ? tr('Instalado · falta entrar com a conta')
                        : tr('Instalado'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_found[t] != null && app.subscriptionTools.contains(t))
                      TextButton(
                        onPressed: () => _signIn(t),
                        child: Text(tr('Entrar com a conta'), style: TextStyle(color: p.accent, fontSize: 12)),
                      ),
                    if (_busy.contains(t) || installing.containsKey(t))
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    else
                      Switch(
                        value: app.subscriptionTools.contains(t),
                        activeThumbColor: p.accent,
                        onChanged: (v) => _toggle(app, t, v),
                      ),
                  ],
                )),
            if ((installing[t] ?? _status[t]) != null)
              Padding(
                padding: const EdgeInsets.only(left: 32, bottom: 6),
                child: Text(installing[t] != null ? _installText(t, installing[t]!) : _status[t]!, style: TextStyle(color: p.mutedText, fontSize: 11.5, height: 1.4)),
              ),
            if (_help == t) _installHelp(p, t),
            if (t == SubTool.codex && app.subscriptionTools.contains(t)) _codexUsage(app, p),
          ],
          const SizedBox(height: 6),
          Text(
              tr('Pela assinatura a {0} só conversa: as ferramentas dela (arquivos, agenda, agentes) ficam com os modelos por chave ou locais.',
                  [app.assistantName]),
              style: TextStyle(color: p.mutedText, fontSize: 11.5, height: 1.4)),
        ],
      ),
    );
  }

  Widget _installHelp(StephaniePalette p, SubTool t) => Container(
        margin: const EdgeInsets.only(left: 32, bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.text.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Instale o {0} num terminal e entre com a sua conta uma vez:', [t.tool]),
                style: TextStyle(color: p.text, fontSize: 12.5)),
            const SizedBox(height: 8),
            for (final cmd in [t.install, t.signIn])
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(cmd,
                          style: TextStyle(color: p.accent, fontSize: 12, fontFamily: 'Consolas')),
                    ),
                    IconButton(
                      tooltip: tr('Copiar'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Clipboard.setData(ClipboardData(text: cmd)),
                      icon: Icon(Icons.copy_rounded, size: 16, color: p.mutedText),
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                TextButton(
                  onPressed: () => openUrl(t.installUrl),
                  child: Text(tr('Como instalar'), style: TextStyle(color: p.accent)),
                ),
                TextButton(
                  onPressed: () => _toggle(AppScope.read(context), t, true),
                  child: Text(tr('Tentar de novo'), style: TextStyle(color: p.text)),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _codexUsage(AppController app, StephaniePalette p) {
    final codex = app.subscriptionUsage.value[SubTool.codex];
    String reset(DateTime d) {
      final now = DateTime.now();
      final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
      if (d.year == now.year && d.month == now.month && d.day == now.day) return tr('zera às {0}', [hm]);
      return tr('zera em {0}/{1} às {2}', [d.day.toString().padLeft(2, '0'), d.month.toString().padLeft(2, '0'), hm]);
    }

    Widget bar(String label, PlanWindow w) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(label, style: TextStyle(color: p.text, fontSize: 12)),
                  const Spacer(),
                  Text('${w.usedPct.round()}% · ${reset(w.resetsAt)}',
                      style: TextStyle(color: p.mutedText, fontSize: 11.5)),
                ],
              ),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: w.usedPct / 100,
                  minHeight: 6,
                  backgroundColor: p.text.withValues(alpha: 0.08),
                  color: w.usedPct >= 90 ? StephaniePalette.bad : p.accent,
                ),
              ),
            ],
          ),
        );

    return Container(
      margin: const EdgeInsets.only(left: 32, bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.text.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(tr('Uso do plano'), style: TextStyle(color: p.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
              if (codex?.planType != null) ...[
                const SizedBox(width: 6),
                StatusPill(codex!.planType!, tone: PillTone.neutral, palette: p),
              ],
              const Spacer(),
              TextButton.icon(
                onPressed: _readingCodex ? null : () => _readCodex(app),
                icon: Icon(Icons.refresh_rounded, size: 16, color: p.accent),
                label: Text(_readingCodex ? tr('Perguntando ao Codex…') : tr('Ver uso'),
                    style: TextStyle(color: p.accent, fontSize: 12)),
              ),
            ],
          ),
          if (codex?.fiveHour != null) bar(tr('5 horas'), codex!.fiveHour!),
          if (codex?.week != null) bar(tr('Semana'), codex!.week!),
          if (_codexMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_codexMessage!, style: TextStyle(color: p.mutedText, fontSize: 11.5)),
            ),
        ],
      ),
    );
  }
}
