import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../i18n/flags.dart';
import '../i18n/i18n.dart';
import '../settings/settings_dialog.dart';
import '../system/desktop_shell.dart';
import '../system/migration.dart';
import '../theme.dart';
import 'history_search.dart';
import 'notch_view.dart';

/// Um comando da paleta.
class PaletteCommand {
  const PaletteCommand(this.label, this.icon, this.run, {this.hint = '', this.leading});
  final String label;
  final IconData icon;
  final String hint;
  final Widget? leading;
  final void Function(BuildContext context) run;
}

/// Ctrl+K: procura e roda qualquer comando (tema, idioma, painéis, ajustes…).
/// O que não for comando vira pergunta para a assistente.
Future<void> showCommandPalette(BuildContext context) => showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (_) => const _Palette(),
    );

List<PaletteCommand> paletteCommands(AppController app) {
  String themeName(StephanieTheme t) => switch (t) {
        StephanieTheme.claro => tr('Claro'),
        StephanieTheme.limao => tr('Limão'),
        StephanieTheme.vermelho => tr('Vermelho'),
        StephanieTheme.azul => tr('Azul royal'),
        StephanieTheme.personalizado => tr('Personalizável'),
      };
  return [
    PaletteCommand(tr('Nova conversa'), Icons.add_comment_outlined, (_) => app.chat.newConversation(), hint: 'Ctrl+N'),
    if (DesktopShell.supported)
      PaletteCommand(tr('Modo notch (beta)'), Icons.vertical_align_top_rounded, (_) => app.setNotch(true),
          leading: NotchIcon(color: app.palette.mutedText, size: 18)),
    if (DesktopShell.supported)
      PaletteCommand(tr('Widgets na área de trabalho'), Icons.widgets_outlined, (_) => app.setDesktopWidgetsOn(!app.desktopWidgetsOn)),
    PaletteCommand(tr('Procurar nas conversas'), Icons.search_rounded, showHistorySearch, hint: 'Ctrl+F'),
    PaletteCommand(tr('Anexar arquivos'), Icons.attach_file_rounded, (_) async {
      final files = await pickFiles(tr('Escolha os arquivos'));
      if (files.isNotEmpty) await app.chat.attachFiles(files);
    }),
    PaletteCommand(tr('Modo mini'), Icons.picture_in_picture_alt_rounded, (_) => app.setMini(!app.mini), hint: 'Ctrl+M'),
    PaletteCommand(tr('Bastidores'), Icons.insights_rounded, (_) => app.toggleLeftPanel(LeftPanel.activity)),
    PaletteCommand(tr('Projetos e chats'), Icons.folder_copy_outlined, (_) => app.toggleLeftPanel(LeftPanel.projects)),
    PaletteCommand(tr('Agentes trabalhando'), Icons.smart_toy_outlined, (_) => app.toggleLeftPanel(LeftPanel.agents)),
    PaletteCommand(tr('Mostrar histórico'), Icons.history_rounded, (_) => app.toggleHistory()),
    PaletteCommand(tr('Ligar ou desligar o microfone'), Icons.mic_none_rounded, (_) => app.voice.toggle((_) {})),
    PaletteCommand(tr('Conversa por voz'), Icons.record_voice_over_rounded, (_) => app.toggleConversation()),
    PaletteCommand(tr('Primeiros passos'), Icons.rocket_launch_outlined, (_) => app.requestOnboarding()),
    PaletteCommand(tr('Seguir o tema do Windows'), Icons.brightness_auto_rounded,
        (_) => app.setUi(followSystemTheme: !app.followSystemTheme)),
    PaletteCommand(tr('Aumentar a letra'), Icons.text_increase_rounded, (_) => app.setUi(textScale: app.textScale + 0.1)),
    PaletteCommand(tr('Diminuir a letra'), Icons.text_decrease_rounded, (_) => app.setUi(textScale: app.textScale - 0.1)),
    PaletteCommand(tr('Modo compacto'), Icons.density_small_rounded, (_) => app.setUi(compact: !app.compact)),
    for (final t in StephanieTheme.values)
      PaletteCommand(tr('Tema: {0}', [themeName(t)]), Icons.palette_outlined, (_) => app.setTheme(t)),
    for (final l in AppLanguage.values)
      PaletteCommand(tr('Idioma: {0}', [l.nativeName]), Icons.translate_rounded, (_) => app.setLanguage(l),
          leading: FlagIcon(l, width: 20)),
    for (final tab in SettingsTab.values)
      PaletteCommand(tr('Configurações: {0}', [tab.label]), tab.icon, (c) => showSettings(c, tab: tab)),
  ];
}

class _Palette extends StatefulWidget {
  const _Palette();

  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  final _text = TextEditingController();
  int _sel = 0;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  List<PaletteCommand> _matches(AppController app) {
    final q = foldText(_text.text.trim());
    final all = paletteCommands(app);
    if (q.isEmpty) return all.take(12).toList();
    final words = q.split(RegExp(r'\s+'));
    final hits = all.where((c) {
      final l = foldText(c.label);
      return words.every(l.contains);
    }).toList()
      ..sort((a, b) => foldText(a.label).indexOf(words.first).compareTo(foldText(b.label).indexOf(words.first)));
    return [
      ...hits.take(12),
      // O que não for comando vira pergunta.
      PaletteCommand(tr('Perguntar à {0}: "{1}"', [app.assistantName, _text.text.trim()]), Icons.auto_awesome_rounded,
          (_) => app.sendMessage(_text.text.trim())),
    ];
  }

  void _run(PaletteCommand c) {
    final nav = Navigator.of(context);
    final root = nav.context;
    nav.pop();
    c.run(root);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final items = _matches(app);
    _sel = _sel.clamp(0, items.isEmpty ? 0 : items.length - 1);
    return Align(
      alignment: const Alignment(0, -0.55),
      child: Material(
        color: p.surface,
        elevation: 12,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: p.border)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 520),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Focus(
              onKeyEvent: (_, e) {
                if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
                if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
                  setState(() => _sel = (_sel + 1) % items.length);
                  return KeyEventResult.handled;
                }
                if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
                  setState(() => _sel = (_sel - 1 + items.length) % items.length);
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  style: TextStyle(color: p.text, fontSize: 16),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    icon: Icon(Icons.keyboard_command_key_rounded, color: p.accent),
                    hintText: tr('Digite um comando ou uma pergunta…'),
                    hintStyle: TextStyle(color: p.mutedText),
                  ),
                  onChanged: (_) => setState(() => _sel = 0),
                  onSubmitted: (_) {
                    if (items.isNotEmpty) _run(items[_sel]);
                  },
                ),
              ),
            ),
            Divider(height: 1, color: p.border),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final c = items[i];
                  final sel = i == _sel;
                  return Material(
                    color: sel ? p.accent.withValues(alpha: 0.12) : Colors.transparent,
                    child: InkWell(
                      onTap: () => _run(c),
                      onHover: (h) {
                        if (h) setState(() => _sel = i);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        child: Row(children: [
                          SizedBox(
                              width: 24,
                              child: c.leading ?? Icon(c.icon, size: 18, color: sel ? p.accent : p.mutedText)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(c.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: p.text, fontSize: 14)),
                          ),
                          if (c.hint.isNotEmpty)
                            Text(c.hint, style: TextStyle(color: p.mutedText, fontSize: 12)),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
              child: Row(children: [
                Text(tr('↑↓ escolher · Enter rodar · Esc fechar'),
                    style: TextStyle(color: p.mutedText, fontSize: 11)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
