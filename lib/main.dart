import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/chat_session.dart';
import 'ai/discovery.dart';
import 'app_state.dart';
import 'features/features.dart';
import 'system/desktop_shell.dart';
import 'widgets/subscription_rings.dart';
import 'widgets/memory_strip.dart';
import 'widgets/notch_view.dart';
import 'widgets/techlab_logo.dart';
import 'widgets/command_palette.dart';
import 'widgets/history_search.dart';
import 'widgets/onboarding.dart';
import 'widgets/chat_overlay.dart';
import 'widgets/particle_network.dart';
import 'system/migration.dart' show pickFiles;
import 'theme.dart';
import 'settings/settings_dialog.dart';
import 'services/alerts.dart';
import 'services/updates.dart';
import 'widgets/update_badge.dart';
import 'voice/dictation.dart';
import 'voice/voices.dart';
import 'voice/windows_dictation.dart';
import 'widgets/alert_bell.dart';
import 'widgets/desktop_widgets.dart';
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

/// A janela dos widgets da área de trabalho (windows/runner/widget_window.cpp).
@pragma('vm:entry-point')
void widgetsMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DesktopWidgetsApp());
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
          theme: controller.palette.toThemeData().copyWith(
              visualDensity: controller.compact ? VisualDensity.compact : null),
          // Tamanho da letra escolhido nas Configurações.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(controller.textScale * (controller.compact ? 0.94 : 1))),
            child: child!,
          ),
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

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  AppController? _app;

  @override
  void didChangePlatformBrightness() {
    _app?.setSystemBrightness(WidgetsBinding.instance.platformDispatcher.platformBrightness);
  }

  /// Aviso no canto da tela do Windows (se ligado nas Configurações).
  void _toast(String title, String body) {
    final app = _app;
    if (app == null || !app.desktopNotifications || !app.live) return;
    DesktopShell.toast(title, body);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoConnect();
      final app = AppScope.read(context);
      app.setSystemBrightness(WidgetsBinding.instance.platformDispatcher.platformBrightness);
      // Primeiros passos: na instalação nova e quando pedirem.
      app.onboardingRequest.addListener(() {
        if (mounted) showOnboarding(context);
      });
      if (!app.onboarded && app.live && app.persist) {
        showOnboarding(context);
      } else if (app.live && app.startInNotch && DesktopShell.supported) {
        // O modo padrão é o notch: a ilha no topo da tela.
        app.setNotch(true);
      }
      // Arquivos arrastados para a janela vão junto com a próxima pergunta.
      DesktopShell.onFilesDropped = (paths) async {
        final failed = await app.chat.attachFiles(paths);
        if (failed.isNotEmpty && mounted) {
          _notify(tr('Não consegui ler: {0}', [failed.join(', ')]));
        }
      };
      // Timer do card Tempo: som, aviso na tela e notificação do Windows.
      app.focusTimers.onTimerDone = () {
        SystemSound.play(SystemSoundType.alert);
        _notify(tr('O tempo do timer acabou.'));
        _toast(tr('Timer'), tr('O tempo do timer acabou.'));
        app.showNotchAlert(tr('Timer'), tr('O tempo do timer acabou.'), icon: Icons.timer_outlined, page: 1);
      };
      app.chat.onWorkerDone = (label, ok) {
        final title = ok ? tr('{0} terminou', [label]) : tr('{0} parou com erro', [label]);
        _toast(title, tr('Abra o painel Agentes para ver o resultado.'));
        app.showNotchAlert(title, tr('Abra o painel Agentes para ver o resultado.'),
            icon: ok ? Icons.smart_toy_outlined : Icons.error_outline_rounded, page: 1);
      };
      app.usage.onLimit = (spent, limit) {
        final msg = tr('O gasto com IA deste mês chegou a US\$ {0} (limite: US\$ {1}).',
            [spent.toStringAsFixed(2), limit.toStringAsFixed(2)]);
        _toast(tr('Limite de gasto'), msg);
        if (mounted) _notify(msg);
      };
      if (app.phoneAccess && app.live) app.phone.start();
      // Só para testes de tela: STEPHANIE_OPEN=settings:custo, palette,
      // onboarding, agents ou mini abre a tela sozinho (sem mexer no mouse).
      final open = Platform.environment['STEPHANIE_OPEN'];
      if (open != null) {
        Future<void>.delayed(const Duration(seconds: 2), () {
          if (!mounted) return;
          if (open.startsWith('settings:')) {
            final tab = SettingsTab.values.where((t) => t.name == open.substring(9)).firstOrNull;
            showSettings(context, tab: tab ?? SettingsTab.geral);
          } else if (open == 'palette') {
            showCommandPalette(context);
          } else if (open == 'onboarding') {
            showOnboarding(context);
          } else if (open == 'agents') {
            if (app.leftPanel != LeftPanel.agents) app.toggleLeftPanel(LeftPanel.agents);
          } else if (open == 'mini') {
            app.setMini(true);
          }
        });
      }
      if (app.live) {
        // Servidores e alertas seguem mesmo com o card escondido.
        app.serverMonitor.start();
        app.updates.start(); // procura versão nova no GitHub de tempos em tempos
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

  Timer? _minuteTimer, _usageFirst, _usageTimer;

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
    app.widgetsHost.sync();
    // Ditado: segurar a tecla em qualquer programa.
    app.dictation.onMessage = _dictationMessage;
    DesktopShell.onDictationDown = app.dictation.keyDown;
    DesktopShell.onDictationUp = app.dictation.keyUp;
    DesktopShell.onDictationCancel = app.dictation.cancel;
    // Uso das assinaturas: pouco depois de abrir e a cada 10 minutos.
    _usageFirst = Timer(const Duration(seconds: 3), app.refreshSubscriptionUsage);
    _usageTimer = Timer.periodic(const Duration(minutes: 10), (_) => app.refreshSubscriptionUsage());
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
    WidgetsBinding.instance.removeObserver(this);
    _minuteTimer?.cancel();
    _usageFirst?.cancel();
    _usageTimer?.cancel();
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
    _toast(alert.title, alert.detail);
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

  /// Recado do ditado: na ilha, ou na janela e no canto da tela.
  void _dictationMessage(String m) {
    if (!mounted) return;
    final app = AppScope.read(context);
    if (app.notch) {
      app.showNotchAlert(tr('Ditado'), m, icon: Icons.mic_none_rounded);
    } else {
      _notify(m, openVoices: m == tr(Dictation.needsWhisper));
      _toast(tr('Ditado'), m);
    }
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
        // Ctrl+K: paleta de comandos. Ctrl+M: modo mini. Ctrl+F: procurar.
        // Ctrl+N: conversa nova.
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => showCommandPalette(context),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () => app.chat.newConversation(),
        const SingleActivator(LogicalKeyboardKey.keyM, control: true): () => app.setMini(!app.mini),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => showHistorySearch(context),
      },
      child: Focus(
        autofocus: true,
        child: app.notch
            ? NotchView(promptBar: _promptBar(app, palette))
            : app.mini
                ? _miniScaffold(app, palette)
                : _scaffold(app, palette),
      ),
    );
  }

  /// Modo mini: só a rede, a conversa e a caixa de texto, numa janelinha.
  Widget _miniScaffold(AppController app, StephaniePalette palette) {
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(children: [
          Row(children: [
            const SizedBox(width: 6),
            Text(app.assistantName.toUpperCase(),
                style: TextStyle(color: palette.text, fontSize: 13, letterSpacing: 3, fontWeight: FontWeight.w600)),
            const Spacer(),
            IconButton(
              tooltip: tr('Paleta de comandos (Ctrl+K)'),
              onPressed: () => showCommandPalette(context),
              icon: Icon(Icons.keyboard_command_key_rounded, size: 18, color: palette.mutedText),
            ),
            IconButton(
              tooltip: tr('Voltar ao tamanho normal (Ctrl+M)'),
              onPressed: () => app.setMini(false),
              icon: Icon(Icons.open_in_full_rounded, size: 18, color: palette.accent),
            ),
          ]),
          const SizedBox(height: 6),
          Expanded(
            child: ParticleNetwork(
              palette: palette,
              excited: app.chat.thinking,
              pulse: app.voicePulse,
              overlay: const ChatOverlay(),
            ),
          ),
          const SizedBox(height: 10),
          _promptBar(app, palette),
        ]),
      ),
    );
  }

  Widget _promptBar(AppController app, StephaniePalette palette) => ListenableBuilder(
        listenable: Listenable.merge([app.voice, app.chat.attachments]),
        builder: (context, _) => PromptBar(
          palette: palette,
          assistantName: app.assistantName,
          hasModel: app.activeModel != null,
          thinking: app.chat.thinking,
          onSend: app.sendMessage,
          micOn: app.voice.listening,
          micLevel: app.voice.level,
          micStatus: app.voice.status,
          onMic: () => app.voice.toggle((msg) => _notify(msg, openVoices: true)),
          conversationOn: app.voiceConversation,
          onConversation: app.toggleConversation,
          attachments: [for (final a in app.chat.attachments.value) a.name],
          onRemoveAttachment: (i) => app.chat.removeAttachment(app.chat.attachments.value[i]),
          onAttach: () async {
            final files = await pickFiles(tr('Escolha os arquivos'));
            if (files.isEmpty) return;
            final failed = await app.chat.attachFiles(files);
            if (failed.isNotEmpty && mounted) _notify(tr('Não consegui ler: {0}', [failed.join(', ')]));
          },
        ),
      );

  Widget _scaffold(AppController app, StephaniePalette palette) {
    final gap = app.compact ? 10.0 : 20.0;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: app.compact
              ? const EdgeInsets.fromLTRB(12, 8, 12, 12)
              : const EdgeInsets.fromLTRB(24, 18, 24, 24),
          child: Column(
            children: [
              // Topo: nome, temas e configurações
              SizedBox(
                height: 56,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // O nome, e ao lado o selo "Atualização" quando há versão
                    // nova (uma cópia invisível do outro lado mantém o nome no centro).
                    ValueListenableBuilder<UpdateInfo?>(
                      valueListenable: app.updates.available,
                      builder: (context, update, _) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (update != null) ...[
                            UpdateBadge(info: update, palette: palette, ghost: true),
                            const SizedBox(width: 16),
                          ],
                          Text(
                            app.dottedName,
                            style: TextStyle(
                              color: palette.text,
                              fontSize: 26,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 6,
                            ),
                          ),
                          if (update != null) ...[
                            const SizedBox(width: 16),
                            UpdateBadge(info: update, palette: palette),
                          ],
                        ],
                      ),
                    ),
                    // Canto oposto aos temas: a logo da Tech Lab, depois a
                    // memória e os conectores.
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TechLabLogo(brightness: palette.brightness),
                          const SizedBox(width: 32),
                          MemoryStrip(
                              onOpen: () => showSettings(context,
                                  tab: SettingsTab.memoria)),
                        ],
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Uso das assinaturas ligadas (Claude, ChatGPT, Gemini, Copilot).
                          SubscriptionRings(
                              onOpen: () => showSettings(context, tab: SettingsTab.modelos)),
                          const AlertBell(),
                          // Modo notch (beta): só no Windows por enquanto.
                          if (DesktopShell.supported)
                            IconButton(
                              tooltip: tr('Modo notch (beta): a {0} vira uma pílula no topo da tela', [app.assistantName]),
                              onPressed: () => app.setNotch(true),
                              icon: NotchIcon(color: palette.mutedText),
                            ),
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
              SizedBox(height: app.compact ? 8 : 16),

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
              SizedBox(height: gap),

              // Base: caixa de texto
              _promptBar(app, palette),
            ],
          ),
        ),
      ),
    );
  }
}
