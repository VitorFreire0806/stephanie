import 'package:material_ui/material_ui.dart';

import '../ai/discovery.dart';
import '../app_state.dart';
import '../i18n/flags.dart';
import '../i18n/i18n.dart';
import '../settings/settings_dialog.dart';
import '../system/desktop_shell.dart';
import '../system/hardware.dart';
import '../theme.dart';
import '../voice/dictation.dart';
import 'hex_color_picker.dart';
import 'subscription_chooser.dart';

/// Primeiros passos: idioma, aparência, modelo de IA, assinaturas e microfone. Aparece
/// sozinho na primeira vez e pode ser aberto de novo nas Configurações.
Future<void> showOnboarding(BuildContext context) => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _Onboarding(),
    );

class _Onboarding extends StatefulWidget {
  const _Onboarding();

  @override
  State<_Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends State<_Onboarding> {
  int _step = 0;
  static const _steps = 5;

  // Passo 3: IA
  bool _searching = false;
  List<String>? _connected;
  LocalModelAdvice? _advice;
  String? _hardware;

  // Passo 2: nomes
  late final _name = TextEditingController(text: AppScope.read(context).assistantName);
  late final _user = TextEditingController(text: AppScope.read(context).features.userName);

  @override
  void dispose() {
    _name.dispose();
    _user.dispose();
    super.dispose();
  }

  Future<void> _searchAi(AppController app) async {
    setState(() => _searching = true);
    final found = await discoverAi();
    final added = app.applyDiscovery(found);
    final hw = await detectHardware();
    if (!mounted) return;
    setState(() {
      _searching = false;
      _connected = added;
      _advice = adviseLocalModel(hw);
      _hardware = hw.summary;
    });
  }

  void _finish(AppController app) {
    app.setAssistantName(_name.text);
    app.features.update((f) => f.userName = _user.text.trim());
    if (app.voice.listening) app.voice.toggle((_) {});
    app.setUi(onboarded: true);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final titles = [
      tr('Escolha o idioma'),
      tr('Do seu jeito'),
      tr('O cérebro da {0}', [app.assistantName]),
      tr('Suas assinaturas'),
      tr('Teste o microfone'),
    ];
    return Dialog(
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: BorderSide(color: p.border)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 26, 32, 22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              for (var i = 0; i < _steps; i++)
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    height: 4,
                    margin: EdgeInsets.only(right: i == _steps - 1 ? 0 : 6),
                    decoration: BoxDecoration(
                      color: i <= _step ? p.accent : p.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 18),
            Text(tr('Passo {0} de {1}', [_step + 1, _steps]), style: TextStyle(color: p.mutedText, fontSize: 12)),
            const SizedBox(height: 4),
            Text(titles[_step], style: TextStyle(color: p.text, fontSize: 24, fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: switch (_step) {
                  0 => _language(app, p),
                  1 => _looks(app, p),
                  2 => _ai(app, p),
                  3 => const SubscriptionChooser(),
                  _ => _mic(app, p),
                },
              ),
            ),
            const SizedBox(height: 18),
            Row(children: [
              TextButton(
                onPressed: () => _finish(app),
                child: Text(tr('Pular'), style: TextStyle(color: p.mutedText)),
              ),
              const Spacer(),
              if (_step > 0)
                TextButton(
                  onPressed: () => setState(() => _step--),
                  child: Text(tr('Voltar'), style: TextStyle(color: p.text)),
                ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: p.brightness == Brightness.light ? Colors.white : Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                ),
                onPressed: () {
                  if (_step == _steps - 1) {
                    _finish(app);
                  } else {
                    setState(() => _step++);
                    if (_step == 2 && _connected == null && !_searching) _searchAi(app);
                  }
                },
                child: Text(_step == _steps - 1 ? tr('Começar') : tr('Continuar')),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _language(AppController app, StephaniePalette p) => LayoutBuilder(builder: (context, box) {
        const cols = 3;
        final w = (box.maxWidth - 8 * (cols - 1)) / cols;
        return Wrap(spacing: 8, runSpacing: 8, children: [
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
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    child: Row(children: [
                      FlagIcon(l),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text(l.nativeName,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.text, fontWeight: FontWeight.w600, fontSize: 14))),
                      if (l == app.language) Icon(Icons.check_rounded, size: 16, color: p.accent),
                    ]),
                  ),
                ),
              ),
            ),
        ]);
      });

  Widget _looks(AppController app, StephaniePalette p) {
    InputDecoration deco(String label) => InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: p.mutedText),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: p.border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: p.accent)),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Tema'), style: TextStyle(color: p.mutedText, fontSize: 12)),
      const SizedBox(height: 8),
      Row(children: [
        for (final t in StephanieTheme.values)
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => t == StephanieTheme.personalizado
                  ? showHexColorPicker(context, app.customColor, surface: p.surface, text: p.text).then((c) {
                      if (c != null) app.setCustomColor(c);
                    })
                  : app.setTheme(t),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: app.theme == t ? p.accent : p.border, width: app.theme == t ? 3 : 1),
                ),
                padding: const EdgeInsets.all(5),
                child: t == StephanieTheme.personalizado
                    ? RainbowDot(center: app.customColor, size: 28)
                    : DecoratedBox(
                        decoration: BoxDecoration(shape: BoxShape.circle, color: StephaniePalette.of(t).accent)),
              ),
            ),
          ),
      ]),
      const SizedBox(height: 20),
      TextField(controller: _name, style: TextStyle(color: p.text), decoration: deco(tr('Nome da assistente'))),
      const SizedBox(height: 12),
      TextField(controller: _user, style: TextStyle(color: p.text), decoration: deco(tr('Como ela chama você'))),
    ]);
  }

  Widget _ai(AppController app, StephaniePalette p) {
    final models = app.models;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          tr('A {0} precisa de um modelo de IA para pensar. Procuro no computador modelos locais (Ollama, LM Studio) e chaves de API já configuradas.', [app.assistantName]),
          style: TextStyle(color: p.mutedText, fontSize: 13, height: 1.4)),
      const SizedBox(height: 14),
      if (_searching)
        Row(children: [
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: p.accent)),
          const SizedBox(width: 10),
          Text(tr('Procurando…'), style: TextStyle(color: p.text)),
        ])
      else ...[
        if (models.isEmpty)
          Text(tr('Nenhum modelo encontrado ainda.'), style: TextStyle(color: p.text))
        else
          for (final m in models)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Icon(Icons.check_circle_rounded, size: 18, color: StephaniePalette.ok),
                const SizedBox(width: 8),
                Expanded(child: Text('${m.name} · ${m.model}', style: TextStyle(color: p.text))),
              ]),
            ),
        if (_hardware != null) ...[
          const SizedBox(height: 12),
          Text(tr('Este computador: {0}', [_hardware!]), style: TextStyle(color: p.mutedText, fontSize: 12)),
          if (_advice != null)
            Text(
                _advice!.model == null
                    ? _advice!.reason
                    : tr('Recomendado aqui: {0} ({1}). {2}', [_advice!.model!, _advice!.sizeLabel, _advice!.reason]),
                style: TextStyle(color: p.text, fontSize: 13, height: 1.4)),
        ],
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            onPressed: () => showSettings(context, tab: SettingsTab.loja),
            icon: Icon(Icons.download_rounded, size: 18, color: p.accent),
            label: Text(tr('Baixar um modelo local'), style: TextStyle(color: p.text)),
          ),
          OutlinedButton.icon(
            onPressed: () => showSettings(context, tab: SettingsTab.modelos),
            icon: Icon(Icons.cloud_outlined, size: 18, color: p.accent),
            label: Text(tr('Conectar Claude, GPT ou Gemini'), style: TextStyle(color: p.text)),
          ),
          TextButton(
            onPressed: _searching ? null : () => _searchAi(app),
            child: Text(tr('Procurar de novo'), style: TextStyle(color: p.accent)),
          ),
        ]),
      ],
    ]);
  }

  Widget _mic(AppController app, StephaniePalette p) => ListenableBuilder(
        listenable: app.voice,
        builder: (context, _) {
          final on = app.voice.listening;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
                tr('Ligue o microfone e fale alguma coisa: a barra tem que se mexer. Se não mexer, confira o microfone padrão do Windows.'),
                style: TextStyle(color: p.mutedText, fontSize: 13, height: 1.4)),
            const SizedBox(height: 16),
            Row(children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                    backgroundColor: on ? StephaniePalette.bad : p.accent,
                    foregroundColor: p.brightness == Brightness.light ? Colors.white : Colors.black),
                onPressed: () => app.voice.toggle((m) => ScaffoldMessenger.maybeOf(context)
                    ?.showSnackBar(SnackBar(content: Text(m)))),
                icon: Icon(on ? Icons.stop_rounded : Icons.mic_rounded),
                label: Text(on ? tr('Parar') : tr('Testar microfone')),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: ValueListenableBuilder<double>(
                  valueListenable: app.voice.level,
                  builder: (context, level, _) => ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: on ? (level * 3.5).clamp(0.0, 1.0) : 0,
                      minHeight: 12,
                      color: p.accent,
                      backgroundColor: p.border,
                    ),
                  ),
                ),
              ),
            ]),
            const SizedBox(height: 16),
            Text(tr('O que você disser vai para a conversa. Depois é só falar ou escrever na caixa de baixo.'),
                style: TextStyle(color: p.mutedText, fontSize: 12)),
            if (DesktopShell.supported) ...[
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: p.accent,
                value: app.features.dictation,
                onChanged: (v) {
                  app.features.update((f) => f.dictation = v);
                  applyDictationKey(app);
                },
                title: Text('${tr('Ditado em qualquer programa')} · ${tr(dictationKeyById(app.features.dictationKey).label)}',
                    style: TextStyle(color: p.text, fontSize: 14)),
                subtitle: Text(
                    tr('Segure a tecla, fale e solte: o texto aparece onde está o cursor. A {0} só ouve enquanto a tecla está segurada.',
                        [app.assistantName]),
                    style: TextStyle(color: p.mutedText, fontSize: 12)),
              ),
            ],
          ]);
        },
      );
}
