import 'package:material_ui/material_ui.dart';

import '../ai/subscriptions.dart';
import '../app_state.dart';
import '../i18n/i18n.dart';

/// Escolher quais programas de assinatura instalar (nos primeiros passos).
/// Nada é instalado sem o clique em Instalar.
class SubscriptionChooser extends StatefulWidget {
  const SubscriptionChooser({super.key});

  @override
  State<SubscriptionChooser> createState() => _SubscriptionChooserState();
}

class _SubscriptionChooserState extends State<SubscriptionChooser> {
  /// O Gemini CLI vem desmarcado: o Google não o aceita mais em contas pessoais.
  final _picked = {SubTool.claude, SubTool.codex, SubTool.copilot};
  final _installed = <SubTool>{};
  Map<SubTool, String> _failed = const {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  void _scan() {
    final finder = ToolFinder();
    _installed
      ..clear()
      ..addAll(SubTool.values.where((t) => finder.find(t) != null));
  }

  Future<void> _install(AppController app) async {
    setState(() {
      _busy = true;
      _failed = const {};
    });
    final failed = await app.installSubscriptions([
      for (final t in SubTool.values)
        if (_picked.contains(t) && !_installed.contains(t)) t,
    ]);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = failed;
      _scan();
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final missing = SubTool.values.where((t) => _picked.contains(t) && !_installed.contains(t)).toList();
    return ValueListenableBuilder<Map<SubTool, String>>(
      valueListenable: app.subscriptionInstalling,
      builder: (context, installing, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            tr('Converse pela assinatura que você já paga, sem chave de API. Para isso, a {0} instala o programa oficial de cada empresa. Deixe marcados só os que você quer; se faltar o Node.js, ele é instalado junto.',
                [app.assistantName]),
            style: TextStyle(color: p.mutedText, fontSize: 13, height: 1.4)),
        const SizedBox(height: 12),
        for (final t in SubTool.values)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: p.accent,
            value: _installed.contains(t) || _picked.contains(t),
            onChanged: _busy || _installed.contains(t)
                ? null
                : (v) => setState(() => v == true ? _picked.add(t) : _picked.remove(t)),
            title: Text('${t.plan} · ${t.tool}', style: TextStyle(color: p.text, fontSize: 14)),
            subtitle: Text(
                installing.containsKey(t)
                    ? tr('Instalando o {0}…', [t.tool])
                    : _installed.contains(t)
                        ? tr('Instalado')
                        : _failed.containsKey(t)
                            ? tr('Não deu para instalar sozinho: {0}', [_failed[t]!])
                            : t == SubTool.gemini
                                ? tr('O Google não aceita mais contas pessoais gratuitas.')
                                : tr('Não instalado'),
                style: TextStyle(color: p.mutedText, fontSize: 12)),
            secondary: installing.containsKey(t)
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : _installed.contains(t)
                    ? TextButton(
                        onPressed: () {
                          app.enableSubscription(t);
                          app.signInSubscription(t);
                        },
                        child: Text(tr('Entrar com a conta'), style: TextStyle(color: p.accent, fontSize: 12)))
                    : null,
          ),
        const SizedBox(height: 12),
        if (_busy || missing.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: p.brightness == Brightness.light ? Colors.white : Colors.black),
              onPressed: _busy ? null : () => _install(app),
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text(tr('Instalar')),
            ),
          ),
        const SizedBox(height: 8),
        Text(tr('Pode continuar sem instalar. Depois é só ligar em Configurações > Modelos de IA.'),
            style: TextStyle(color: p.mutedText, fontSize: 12)),
      ]),
    );
  }
}
