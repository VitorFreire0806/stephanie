part of 'settings_dialog.dart';

// ---------------------------------------------------------------------------
// Interface: letra, compacto, tema do Windows, avisos, modo mini, primeiros passos

class _InterfaceBox extends StatelessWidget {
  const _InterfaceBox();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            SizedBox(width: 200, child: Text(tr('Tamanho da letra'), style: TextStyle(color: p.text, fontSize: 13))),
            Text('A', style: TextStyle(color: p.mutedText, fontSize: 12)),
            Expanded(
              child: Slider(
                value: app.textScale,
                min: 0.8,
                max: 1.5,
                divisions: 14,
                activeColor: p.accent,
                label: '${(app.textScale * 100).round()}%',
                onChanged: (v) => app.setUi(textScale: v),
              ),
            ),
            Text('A', style: TextStyle(color: p.mutedText, fontSize: 18)),
            SizedBox(
                width: 52,
                child: Text('${(app.textScale * 100).round()}%',
                    textAlign: TextAlign.right, style: TextStyle(color: p.mutedText))),
          ]),
          _switchRow(p, tr('Modo compacto'), tr('Menos espaço entre as coisas, para telas pequenas.'), app.compact,
              (v) => app.setUi(compact: v)),
          _switchRow(p, tr('Seguir o tema do Windows'),
              tr('Claro quando o Windows estiver no modo claro; o tema escuro escolhido quando estiver no escuro.'),
              app.followSystemTheme, (v) => app.setUi(followSystemTheme: v)),
          _switchRow(p, tr('Avisos do Windows'),
              tr('Notificação no canto da tela quando um agente terminar, um servidor cair ou passar do limite de gasto. Precisa do ícone na bandeja.'),
              app.desktopNotifications, (v) => app.setUi(desktopNotifications: v)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              style: _outlined(p),
              onPressed: () {
                Navigator.of(context).pop();
                app.setMini(true);
              },
              icon: Icon(Icons.picture_in_picture_alt_rounded, size: 18, color: p.accent),
              label: Text(tr('Modo mini (Ctrl+M)')),
            ),
            OutlinedButton.icon(
              style: _outlined(p),
              onPressed: () {
                Navigator.of(context).pop();
                app.requestOnboarding();
              },
              icon: Icon(Icons.rocket_launch_outlined, size: 18, color: p.accent),
              label: Text(tr('Abrir os primeiros passos')),
            ),
          ]),
          _note(p, tr('Dica: Ctrl+K abre a paleta de comandos, para fazer tudo pelo teclado.')),
        ],
      ),
    );
  }
}

ButtonStyle _outlined(StephaniePalette p) => OutlinedButton.styleFrom(
      foregroundColor: p.text,
      side: BorderSide(color: p.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    );

// ---------------------------------------------------------------------------
// Custo: tokens e gasto por modelo, preços e limite do mês

class _CostTab extends StatefulWidget {
  const _CostTab();

  @override
  State<_CostTab> createState() => _CostTabState();
}

class _CostTabState extends State<_CostTab> {
  bool _month = true;
  late final _limit = TextEditingController(
      text: AppScope.read(context).usage.monthlyLimit == 0
          ? ''
          : AppScope.read(context).usage.monthlyLimit.toStringAsFixed(2));

  @override
  void dispose() {
    _limit.dispose();
    super.dispose();
  }

  String _money(double v) => v == 0 ? 'US\$ 0' : v < 0.01 ? '< US\$ 0,01' : 'US\$ ${v.toStringAsFixed(2)}';
  String _tok(int v) => v >= 1e6 ? '${(v / 1e6).toStringAsFixed(1)} M' : v >= 1e3 ? '${(v / 1e3).toStringAsFixed(1)} mil' : '$v';

  Future<void> _editPrice(AppController app, String model) async {
    final p = app.palette;
    final cur = app.usage.priceOf(model);
    final inC = TextEditingController(text: cur == null ? '' : '${cur.input}');
    final outC = TextEditingController(text: cur == null ? '' : '${cur.output}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(tr('Preço de {0}', [model]), style: TextStyle(color: p.text, fontSize: 16)),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(tr('Em dólares por milhão de tokens, como aparece na página de preços do provedor.'),
                style: TextStyle(color: p.mutedText, fontSize: 12)),
            const SizedBox(height: 12),
            TextField(controller: inC, style: TextStyle(color: p.text), decoration: _input(p, tr('Entrada (US\$ / 1M)'))),
            const SizedBox(height: 10),
            TextField(controller: outC, style: TextStyle(color: p.text), decoration: _input(p, tr('Saída (US\$ / 1M)'))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'), style: TextStyle(color: p.mutedText))),
          FilledButton(style: _primary(p), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Salvar'))),
        ],
      ),
    );
    if (ok == true) {
      double n(String s) => double.tryParse(s.replaceAll(',', '.').trim()) ?? 0;
      app.usage.setPrice(model, ModelPrice(n(inC.text), n(outC.text)));
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final u = app.usage;
    final now = DateTime.now();
    final month = UsageTracker.dayKey(now).substring(0, 7);
    final today = UsageTracker.dayKey(now);
    final rows = u.byModel(_month ? month : today);
    final total = rows.fold(0.0, (s, r) => s + r.cost);
    final monthCost = u.costOfMonth(month);
    // Últimos 14 dias, para o gráfico.
    final last14 = [
      for (var i = 13; i >= 0; i--) UsageTracker.dayKey(now.subtract(Duration(days: i))),
    ];
    final perDay = [
      for (final d in last14) u.days.where((x) => x.day == d).map(u.costOfDay).firstOrNull ?? 0.0,
    ];
    final maxDay = perDay.fold(0.0, (a, b) => a > b ? a : b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(tr('Custo'),
            tr('Quanto cada modelo de IA gastou. Modelos locais (Ollama, LM Studio) são de graça; os da nuvem são estimados pelos tokens que o provedor informa.')),
        Row(children: [
          Expanded(child: _Stat(p, tr('Este mês'), _money(monthCost))),
          const SizedBox(width: 10),
          Expanded(child: _Stat(p, tr('Hoje'), _money(u.byModel(today).fold(0.0, (s, r) => s + r.cost)))),
          const SizedBox(width: 10),
          Expanded(
              child: _Stat(p, tr('Limite do mês'),
                  u.monthlyLimit == 0 ? tr('sem limite') : '${(monthCost / u.monthlyLimit * 100).clamp(0, 999).round()}%')),
        ]),
        const SizedBox(height: 12),
        _Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('Últimos 14 dias'), style: TextStyle(color: p.mutedText, fontSize: 12)),
            const SizedBox(height: 10),
            SizedBox(
              height: 90,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (var i = 0; i < perDay.length; i++)
                  Expanded(
                    child: Tooltip(
                      message: '${last14[i].substring(8)}/${last14[i].substring(5, 7)} · ${_money(perDay[i])}',
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        height: maxDay == 0 ? 2 : (2 + 86 * perDay[i] / maxDay),
                        decoration: BoxDecoration(
                          color: i == perDay.length - 1 ? p.accent : p.accent.withValues(alpha: 0.45),
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
          ]),
        ),
        _Section(tr('Por modelo')),
        Row(children: [
          ChoiceChip(
            label: Text(tr('Este mês')),
            selected: _month,
            onSelected: (_) => setState(() => _month = true),
            selectedColor: p.accent.withValues(alpha: 0.2),
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: Text(tr('Hoje')),
            selected: !_month,
            onSelected: (_) => setState(() => _month = false),
            selectedColor: p.accent.withValues(alpha: 0.2),
          ),
          const Spacer(),
          Text(tr('Total: {0}', [_money(total)]), style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 8),
        _Box(
          child: rows.isEmpty
              ? Text(tr('Nenhum uso registrado ainda.'), style: TextStyle(color: p.mutedText, fontSize: 13))
              : Column(children: [
                  for (final r in rows)
                    _listRow(p,
                        leading: Icon(u.localModels.contains(r.model) ? Icons.computer_rounded : Icons.cloud_outlined,
                            size: 18, color: p.accent),
                        title: r.model,
                        subtitle: tr('{0} chamadas · {1} de entrada · {2} de saída',
                            [r.calls, _tok(r.input), _tok(r.output)]),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(r.priced ? _money(r.cost) : tr('sem preço'),
                              style: TextStyle(
                                  color: r.priced ? p.text : StephaniePalette.warn, fontWeight: FontWeight.w600)),
                          if (!u.localModels.contains(r.model))
                            IconButton(
                              tooltip: tr('Definir o preço'),
                              onPressed: () => _editPrice(app, r.model),
                              icon: Icon(Icons.edit_outlined, size: 18, color: p.mutedText),
                            ),
                        ])),
                ]),
        ),
        _note(p,
            tr('Os preços do Claude já vêm da tabela oficial da Anthropic. Para GPT, Gemini e outros, clique no lápis e informe o preço da página do provedor.')),
        _Section(tr('Limite de gasto')),
        _Box(
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _limit,
                style: TextStyle(color: p.text),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _input(p, tr('Limite por mês (US\$)'), hint: tr('vazio = sem limite')),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              style: _primary(p),
              onPressed: () {
                u.setLimit(double.tryParse(_limit.text.replaceAll(',', '.').trim()) ?? 0);
                setState(() {});
              },
              child: Text(tr('Salvar')),
            ),
          ]),
        ),
        _note(p, tr('Ao passar do limite, a {0} avisa (na tela e no Windows). Ela não bloqueia nada sozinha.', [app.assistantName])),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.p, this.label, this.value);
  final StephaniePalette p;
  final String label, value;

  @override
  Widget build(BuildContext context) => _Box(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(color: p.mutedText, fontSize: 12)),
          const SizedBox(height: 6),
          Text(value, style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w600)),
        ]),
      );
}

// ---------------------------------------------------------------------------
// Celular: falar com a Stephanie pelo celular, na rede de casa

class _PhoneTab extends StatefulWidget {
  const _PhoneTab();

  @override
  State<_PhoneTab> createState() => _PhoneTabState();
}

class _PhoneTabState extends State<_PhoneTab> {
  List<String> _ips = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    PhoneServer.localAddresses().then((v) {
      if (mounted) setState(() => _ips = v.where((a) => a != '127.0.0.1').toList());
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final on = app.phoneAccess && app.phone.running;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(tr('Celular'),
            tr('Fale com a {0} pelo celular, no navegador, sem instalar nada. Funciona na mesma rede Wi-Fi deste computador (ideal para o PC dedicado).', [app.assistantName])),
        _Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _switchRow(p, tr('Acesso pelo celular'), tr('Só aceita aparelhos da rede de casa e pede o código de acesso.'), app.phoneAccess,
                (v) async {
              app.setUi(phoneAccess: v);
              final err = v ? await app.phone.start() : null;
              if (!v) await app.phone.stop();
              if (mounted) setState(() => _error = err);
            }),
            if (_error != null) _errorLine(_error),
            if (on) ...[
              const SizedBox(height: 10),
              Text(tr('No celular, abra:'), style: TextStyle(color: p.mutedText, fontSize: 12)),
              const SizedBox(height: 6),
              for (final ip in _ips.isEmpty ? ['<IP deste PC>'] : _ips)
                SelectableText('http://$ip:${app.phonePort}/?t=${app.phoneToken}',
                    style: TextStyle(color: p.accent, fontSize: 16, fontFamily: 'Consolas')),
              const SizedBox(height: 10),
              Row(children: [
                Text(tr('Código de acesso: '), style: TextStyle(color: p.mutedText)),
                SelectableText(app.phoneToken,
                    style: TextStyle(color: p.text, fontFamily: 'Consolas', fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    app.phoneToken = PhoneServer.newToken();
                    app.changed();
                    setState(() {});
                  },
                  child: Text(tr('Trocar o código'), style: TextStyle(color: p.accent)),
                ),
              ]),
            ],
          ]),
        ),
        _note(p,
            tr('Na primeira vez, o Windows pergunta se o app pode receber conexões da rede: escolha "Redes privadas". Trocar o código desconecta os celulares que já entraram.')),
      ],
    );
  }
}
