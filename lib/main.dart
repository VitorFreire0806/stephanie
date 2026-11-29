import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/chat_session.dart';
import 'ai/discovery.dart';
import 'app_state.dart';
import 'features/features.dart';
import 'system/desktop_shell.dart';
import 'widgets/memory_strip.dart';
import 'theme.dart';
import 'settings/settings_dialog.dart';
import 'services/alerts.dart';
import 'voice/voices.dart';
import 'voice/windows_dictation.dart';
import 'widgets/alert_bell.dart';
import 'widgets/card_board.dart';
import 'widgets/panels.dart';
import 'package:stephanie/i18n/i18n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController();
  await controller.load();
  await controller.setupConversations();
  controller.features.actionLog.file = actionLogFile();
  await controller.features.actionLog.load();
  controller.knowledge.vectorCache = File(
      '${AppController.settingsFile.parent.path}${Platform.pathSeparator}knowledge_vectors.json');
  DesktopShell.listen();
  runApp(StephanieApp(controller: controller));
}

class StephanieApp extends StatelessWidget {
  const StephanieApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => MaterialApp(
          // Trocar o idioma reconstrói a interface inteira.
          key: ValueKey(controller.language),
          title: controller.assistantName,
          debugShowCheckedModeBanner: false,
          theme: controller.palette.toThemeData(),
          home: const HomeScreen(),
        ),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  AppController? _app;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoConnect();
      final app = AppScope.read(context);
      if (app.live) {
        // Servidores e alertas seguem mesmo com o card escondido.
        app.serverMonitor.start();
        app.alertCenter
          ..onAlert = _onAlert
          ..start();
        app.wake.onWake = (how) => _notify(tr('Estou ouvindo ({0}).', [how]));
        app.wake.onError = _notify;
        app.wake.sync();
        if (app.knowledge.folders.isNotEmpty) app.knowledge.rebuild();
        _startFeatures(app);
      }
      // Erros do microfone e da voz viram aviso na tela.
      _app = AppScope.read(context)
        ..voice.error.addListener(_onVoiceError)
        ..chat.voiceError.addListener(_onSpeakError)
        ..chat.confirm = _confirmAction;
    });
  }

  Timer? _minuteTimer;

  /// Sites, rotinas, resumo do dia, bandeja e atalho (v1.1).
  void _startFeatures(AppController app) {
    final f = app.features;
    f.siteMonitor.start();
    f.scheduler.start();
    f.agenda.prune();
    f.onBriefing = (text, speak) => _presentBriefing(text, speak: speak);
    f.onRoutineDone = (r, ok, msg) {
      if (!ok) {
        app.alertCenter.fire('routine:${r.id}', tr('A rotina {0} falhou', [r.name]), msg,
            AlertLevel.critical,
            cooldown: const Duration(minutes: 5));
      }
    };
    app.voice
      ..bargeIn = f.bargeIn
      ..onBargeIn = app.chat.stopSpeaking;
    applyDesktopSettings(app);
    DesktopShell.onHotkey = () {
      if (f.hotkeyListens && !app.voice.listening) {
        final err = app.voice.listenOnce();
        if (err != null) _notify(err, openVoices: true);
      }
    };
    DesktopShell.onTrayItem = (item) {
      if (item == 'listen') {
        final err = app.voice.listenOnce();
        if (err != null) _notify(err, openVoices: true);
      } else if (item == 'briefing') {
        f.briefingText().then((t) => _presentBriefing(t, speak: f.briefingSpeak));
      }
    };
    DesktopShell.onHidden = () {
      if (!f.trayHintShown) {
        f.update((x) => x.trayHintShown = true);
      }
    };
    // Resumo do dia: ao abrir de manhã e no horário marcado.
    Future<void>.delayed(const Duration(seconds: 6), () async {
      if (!mounted || !f.briefingDue(DateTime.now(), atStartup: true)) return;
      final t = await f.briefingText();
      _presentBriefing(t, speak: f.briefingSpeak);
    });
    _minuteTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      if (!mounted || !f.briefingDue(DateTime.now())) return;
      f.markBriefingDone();
      final t = await f.briefingText();
      _presentBriefing(t, speak: f.briefingSpeak);
    });
  }

  Future<void> _presentBriefing(String text, {bool speak = true}) async {
    if (!mounted) return;
    final app = AppScope.read(context);
    app.features.markBriefingDone();
    app.chat.addAssistantNote(text);
    final voice = app.conversationVoice;
    if (speak && voice != null && !app.chat.speaking.value) {
      app.chat.speaking.value = true;
      try {
        await VoiceEngine(voice).speak(ChatSession.speakable(text));
      } catch (_) {
      } finally {
        app.chat.speaking.value = false;
      }
    }
  }

  @override
  void dispose() {
    _minuteTimer?.cancel();
    _app?.voice.error.removeListener(_onVoiceError);
    _app?.chat.voiceError.removeListener(_onSpeakError);
    super.dispose();
  }

  /// Pede aprovação para uma ação da assistente (ex.: comando no servidor).
  Future<bool> _confirmAction(String title, String detail) async {
    if (!mounted) return false;
    final p = AppScope.read(context).palette;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(title, style: TextStyle(color: p.text)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.brightness == Brightness.light
                  ? p.text.withValues(alpha: 0.05)
                  : Colors.black.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(detail,
                style: TextStyle(
                    color: p.text,
                    fontFamily: 'Consolas',
                    fontSize: 13,
                    height: 1.4)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Não permitir'), style: TextStyle(color: p.mutedText)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: p.accent, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Permitir')),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// Alerta novo: aviso na tela e, se ligado, falado.
  void _onAlert(AppAlert alert) {
    if (!mounted) return;
    final app = AppScope.read(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      width: 560,
      duration: const Duration(seconds: 8),
      content: Row(
        children: [
          Icon(Icons.circle,
              size: 10, color: AlertBell.colorOf(alert.level, app.palette)),
          const SizedBox(width: 10),
          Expanded(child: Text('${alert.title}. ${alert.detail}')),
        ],
      ),
    ));
    final voice = app.conversationVoice;
    final busy = app.chat.thinking.value || app.chat.speaking.value;
    if (app.speakAlerts && voice != null && !busy) {
      VoiceEngine(voice).speak(alert.title).catchError((_) {});
    }
  }

  void _onVoiceError() {
    final m = _app?.voice.error.value;
    if (m != null && mounted) _notify(m, openVoices: true);
  }

  void _onSpeakError() {
    final m = _app?.chat.voiceError.value;
    if (m != null && mounted) _notify(m, openVoices: true);
  }

  /// Procura IAs neste computador (chaves em variáveis de ambiente e
  /// servidores locais) e conecta as novas sozinho.
  Future<void> _autoConnect() async {
    final app = AppScope.read(context);
    if (!app.live || !app.autoConnectAi) return;
    final found = await discoverAi();
    if (!mounted) return;
    final added = app.applyDiscovery(found);
    if (added.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      width: 520,
      duration: const Duration(seconds: 6),
      content: Text(added.length == 1
          ? tr('Conectei automaticamente: {0}', [added.first])
          : tr('Conectei automaticamente {0} IAs encontradas neste computador.', [added.length])),
      action: SnackBarAction(
        label: tr('Ver'),
        onPressed: () => showSettings(context, tab: SettingsTab.modelos),
      ),
    ));
  }

  void _notify(String message, {bool openVoices = false}) {
    final privacy = message == WindowsDictation.privacyMessage;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        width: 600,
        duration: Duration(seconds: privacy ? 12 : 7),
        content: Text(message),
        action: privacy
            ? SnackBarAction(
                label: tr('Abrir no Windows'),
                onPressed: () => openUrl(WindowsDictation.privacySettingsUrl),
              )
            : openVoices
                ? SnackBarAction(
                    label: tr('Configurar'),
                    onPressed: () =>
                        showSettings(context, tab: SettingsTab.vozes),
                  )
                : null,
      ));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final palette = app.palette;
    return CallbackShortcuts(
      bindings: {
        // Esc: para a fala na hora.
        const SingleActivator(LogicalKeyboardKey.escape): app.chat.stopSpeaking,
      },
      child: Focus(
        autofocus: true,
        child: _scaffold(app, palette),
      ),
    );
  }

  Widget _scaffold(AppController app, StephaniePalette palette) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
          child: Column(
            children: [
              // Topo: nome, temas e configurações
              SizedBox(
                height: 56,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Text(
                      app.dottedName,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 26,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 6,
                      ),
                    ),
                    // Canto oposto aos temas: a memória e os conectores.
                    Align(
                      alignment: Alignment.centerLeft,
                      child: MemoryStrip(
                          onOpen: () =>
                              showSettings(context, tab: SettingsTab.memoria)),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const AlertBell(),
                          const SizedBox(width: 4),
                          ThemePicker(
                            current: app.theme,
                            palette: palette,
                            onChanged: app.setTheme,
                            customColor: app.customColor,
                            onCustomColor: app.setCustomColor,
                            onSettings: () => showSettings(context),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Meio: cards | rede | cards. Enquanto ela fala, o botão de
              // parar flutua sobre a rede (sem empurrar os cards).
              Expanded(
                child: Stack(
                  children: [
                    const Positioned.fill(child: CardBoard()),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: app.chat.speaking,
                        builder: (context, speaking, _) => AnimatedOpacity(
                          opacity: speaking ? 1 : 0,
                          duration: const Duration(milliseconds: 180),
                          child: IgnorePointer(
                            ignoring: !speaking,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: FilledButton.tonalIcon(
                                onPressed: app.chat.stopSpeaking,
                                style: FilledButton.styleFrom(
                                  backgroundColor: palette.surface,
                                  side: BorderSide(color: palette.border),
                                ),
                                icon: Icon(Icons.stop_circle_outlined,
                                    size: 18, color: palette.accent),
                                label: Text(tr('Parar de falar (Esc)'),
                                    style: TextStyle(color: palette.text)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Base: caixa de texto
              ListenableBuilder(
                listenable: app.voice,
                builder: (context, _) => PromptBar(
                  palette: palette,
                  assistantName: app.assistantName,
                  hasModel: app.activeModel != null,
                  thinking: app.chat.thinking,
                  onSend: app.sendMessage,
                  micOn: app.voice.listening,
                  micLevel: app.voice.level,
                  micStatus: app.voice.status,
                  onMic: () =>
                      app.voice.toggle((msg) => _notify(msg, openVoices: true)),
                  conversationOn: app.voiceConversation,
                  onConversation: app.toggleConversation,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
