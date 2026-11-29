part of 'settings_dialog.dart';

// ---------------------------------------------------------------------------
// Baixar modelos: loja de modelos locais pelo Ollama

class _StoreTab extends StatefulWidget {
  const _StoreTab();

  @override
  State<_StoreTab> createState() => _StoreTabState();
}

class _StoreTabState extends State<_StoreTab> {
  final _custom = TextEditingController();
  double? _ramGb;
  String? _message;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final app = AppScope.read(context);
      if (!app.live) return;
      app.ollama.refresh();
      final snap = await SystemMonitor().sample();
      if (mounted && snap.memTotal != null) {
        setState(() => _ramGb = snap.memTotal! / (1024 * 1024 * 1024));
      }
    });
  }

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  void _show(String? m, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = m;
      _error = error;
    });
  }

  static String _gb(num bytes) =>
      '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';

  Future<void> _confirmDelete(AppController app, String model) async {
    final p = app.palette;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(tr('Apagar {0}?', [model]), style: TextStyle(color: p.text)),
        content: Text(
          tr('O modelo será removido do computador e liberará espaço. Não dá para desfazer: para usar de novo, será preciso baixar outra vez.'),
          style: TextStyle(color: p.mutedText, height: 1.4),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Cancelar'), style: TextStyle(color: p.mutedText))),
          FilledButton(
            style:
                FilledButton.styleFrom(backgroundColor: StephaniePalette.bad),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Apagar')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final err = await app.ollama.delete(model);
    if (err == null) app.forgetOllamaModel(model);
    _show(err ?? '$model apagado.', error: err != null);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final ollama = app.ollama;
    return ListenableBuilder(
      listenable: ollama,
      builder: (context, _) {
        final running = ollama.state == OllamaState.running;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Title(
                tr('Baixar modelos'),
                tr('Modelos de IA que rodam no próprio computador, sem internet e sem custo por uso. A {0} baixa pelo Ollama e já deixa o modelo conectado.', [app.assistantName])),
            _ollamaBox(app, p),
            if (ollama.pulls.isNotEmpty) ...[
              _Section(tr('Baixando')),
              _Box(
                child: Column(children: [
                  for (final pr in ollama.pulls.values) _pullRow(app, p, pr),
                ]),
              ),
            ],
            if (running && ollama.installed.isNotEmpty) ...[
              _Section(tr('Instalados neste computador')),
              _Box(
                child: Column(
                  children: [
                    for (final e in ollama.installed.entries)
                      _listRow(p,
                          leading: Icon(Icons.memory_rounded,
                              size: 18, color: p.accent),
                          title: e.key,
                          subtitle: _gb(e.value),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (app.activeModel?.provider ==
                                      AiProvider.ollama &&
                                  app.activeModel?.model == e.key)
                                StatusPill(tr('em uso'),
                                    tone: PillTone.ok, palette: p)
                              else
                                TextButton(
                                  onPressed: () {
                                    app.useOllamaModel(e.key);
                                    _show(
                                        tr('Agora a {0} usa o {1}.', [app.assistantName, e.key]));
                                  },
                                  child: Text(tr('Usar'),
                                      style: TextStyle(color: p.accent)),
                                ),
                              IconButton(
                                tooltip: tr('Apagar do computador'),
                                onPressed: () => _confirmDelete(app, e.key),
                                icon: Icon(Icons.delete_outline_rounded,
                                    color: p.mutedText, size: 20),
                              ),
                            ],
                          )),
                  ],
                ),
              ),
            ],
            _Section(tr('Catálogo')),
            LayoutBuilder(builder: (context, box) {
              final w = (box.maxWidth - 12) / 2;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final m in kModelCatalog)
                    SizedBox(width: w, child: _catalogCard(app, p, m, running)),
                ],
              );
            }),
            _Section(tr('Outro modelo')),
            _Box(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr('Qualquer modelo da biblioteca do Ollama funciona: veja os nomes em ollama.com/library (ex.: llama3.1:8b, gemma3:27b, qwen3:8b).'),
                    style: TextStyle(
                        color: p.mutedText, fontSize: 12, height: 1.4),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _custom,
                          style: TextStyle(color: p.text),
                          onSubmitted: (_) => _pullCustom(app),
                          decoration: _input(p, tr('Nome do modelo'),
                              hint: tr('ex.: llama3.1:8b')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => openUrl('https://ollama.com/library'),
                        style: OutlinedButton.styleFrom(
                            side: BorderSide(color: p.border)),
                        child: Text(tr('Ver biblioteca'),
                            style: TextStyle(color: p.text)),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: _primary(p),
                        onPressed: running ? () => _pullCustom(app) : null,
                        child: Text(tr('Baixar')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            _resultText(_message, _error),
          ],
        );
      },
    );
  }

  void _pullCustom(AppController app) {
    final name = _custom.text.trim();
    if (name.isEmpty) return;
    _custom.clear();
    app.ollama.pull(name);
  }

  Widget _ollamaBox(AppController app, StephaniePalette p) {
    final o = app.ollama;
    final (icon, color, text) = switch (o.state) {
      OllamaState.checking => (
          Icons.hourglass_top_rounded,
          p.mutedText,
          tr('Procurando o Ollama…')
        ),
      OllamaState.notInstalled => (
          Icons.download_rounded,
          StephaniePalette.warn,
          tr('O Ollama não está instalado. Ele é gratuito e é quem roda os modelos no computador.')
        ),
      OllamaState.stopped => (
          Icons.pause_circle_outline_rounded,
          StephaniePalette.warn,
          tr('O Ollama está instalado, mas fechado.')
        ),
      OllamaState.running => (
          Icons.check_circle_outline_rounded,
          StephaniePalette.ok,
          tr('Ollama {0} rodando · {1} modelo(s) instalado(s)', [o.version ?? '', o.installed.length])
        ),
    };
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(text,
                      style:
                          TextStyle(color: p.text, fontSize: 13, height: 1.4))),
              if (o.state == OllamaState.notInstalled)
                FilledButton.icon(
                  style: _primary(p),
                  onPressed: o.installing
                      ? null
                      : () async {
                          final err = await o.install();
                          _show(err ?? tr('Ollama instalado e aberto.'),
                              error: err != null);
                        },
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(o.installing ? tr('Instalando…') : tr('Instalar Ollama')),
                ),
              if (o.state == OllamaState.stopped)
                FilledButton(
                  style: _primary(p),
                  onPressed: () async {
                    await o.start();
                    if (o.state != OllamaState.running) {
                      _show(tr('O Ollama não abriu. Abra pelo menu Iniciar.'),
                          error: true);
                    }
                  },
                  child: Text(tr('Abrir Ollama')),
                ),
              if (o.state == OllamaState.running)
                IconButton(
                  tooltip: tr('Atualizar'),
                  onPressed: o.refresh,
                  icon:
                      Icon(Icons.refresh_rounded, color: p.mutedText, size: 20),
                ),
            ],
          ),
          if (o.installStatus != null) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(color: p.accent, backgroundColor: p.border),
            const SizedBox(height: 6),
            Text(o.installStatus!,
                style: TextStyle(color: p.mutedText, fontSize: 12)),
          ],
        ],
      ),
    );
  }

  Widget _pullRow(AppController app, StephaniePalette p, PullProgress pr) {
    final f = pr.fraction;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                  child: Text(pr.model,
                      style: TextStyle(color: p.text, fontSize: 14))),
              Text(
                pr.error ??
                    (pr.total > 0
                        ? '${pr.status} ${_gb(pr.completed)} de ${_gb(pr.total)} · ${((f ?? 0) * 100).round()}%'
                        : pr.status),
                style: TextStyle(
                    color:
                        pr.error != null ? StephaniePalette.bad : p.mutedText,
                    fontSize: 12),
              ),
              IconButton(
                tooltip: pr.error != null ? tr('Fechar') : tr('Cancelar'),
                onPressed: () => pr.error != null
                    ? app.ollama.dismiss(pr.model)
                    : app.ollama.cancel(pr.model),
                icon: Icon(Icons.close_rounded, color: p.mutedText, size: 18),
              ),
            ],
          ),
          if (pr.error == null)
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: LinearProgressIndicator(
                value: f,
                minHeight: 5,
                color: p.accent,
                backgroundColor: p.text.withValues(alpha: 0.07),
              ),
            ),
        ],
      ),
    );
  }

  Widget _catalogCard(
      AppController app, StephaniePalette p, CatalogModel m, bool running) {
    final installed = app.ollama.installed.keys
        .any((k) => k == m.name || k == '${m.name}:latest');
    final pulling = app.ollama.pulls[m.name];
    final ram = _ramGb;
    final (fitText, fitTone) = ram == null
        ? (tr('~{0} GB de RAM', [m.ramGb.round()]), PillTone.neutral)
        : m.ramGb <= ram * 0.8
            ? (tr('cabe neste PC'), PillTone.ok)
            : m.ramGb <= ram
                ? (tr('no limite deste PC'), PillTone.warn)
                : (tr('pesado para este PC'), PillTone.bad);
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(m.title,
                    style: TextStyle(
                        color: p.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
              ),
              StatusPill(fitText, tone: fitTone, palette: p),
            ],
          ),
          const SizedBox(height: 4),
          Text('${m.name} · ${m.sizeGb.toStringAsFixed(1)} GB',
              style: TextStyle(
                  color: p.mutedText, fontSize: 11, fontFamily: 'Consolas')),
          const SizedBox(height: 8),
          Text(m.description,
              style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4)),
          const SizedBox(height: 10),
          Row(
            children: [
              // As etiquetas quebram de linha quando o card fica estreito.
              Expanded(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final t in m.tags)
                      StatusPill(t, tone: PillTone.accent, palette: p),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (installed)
                StatusPill('instalado', tone: PillTone.ok, palette: p)
              else if (pulling != null && pulling.error == null)
                Text('${((pulling.fraction ?? 0) * 100).round()}%',
                    style: TextStyle(color: p.accent, fontSize: 12))
              else
                FilledButton(
                  style: _primary(p),
                  onPressed: running ? () => app.ollama.pull(m.name) : null,
                  child: Text(tr('Baixar')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
