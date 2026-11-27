import 'package:material_ui/material_ui.dart';

import 'ai/discovery.dart';
import 'app_state.dart';
import 'settings/settings_dialog.dart';
import 'widgets/card_board.dart';
import 'widgets/panels.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController();
  await controller.load();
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoConnect());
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
          ? 'Conectei automaticamente: ${added.first}'
          : 'Conectei automaticamente ${added.length} IAs encontradas neste computador.'),
      action: SnackBarAction(
        label: 'Ver',
        onPressed: () => showSettings(context, tab: SettingsTab.modelos),
      ),
    ));
  }

  void _notify(String message, {bool openVoices = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      width: 560,
      duration: const Duration(seconds: 7),
      content: Text(message),
      action: openVoices
          ? SnackBarAction(
              label: 'Configurar',
              onPressed: () => showSettings(context, tab: SettingsTab.vozes),
            )
          : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final palette = app.palette;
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
                    Align(
                      alignment: Alignment.centerRight,
                      child: ThemePicker(
                        current: app.theme,
                        palette: palette,
                        onChanged: app.setTheme,
                        onSettings: () => showSettings(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Meio: cards | rede | cards
              const Expanded(child: CardBoard()),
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
