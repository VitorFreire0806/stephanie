import 'package:material_ui/material_ui.dart';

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
          title: 'Stephanie',
          debugShowCheckedModeBanner: false,
          theme: controller.palette.toThemeData(),
          home: const HomeScreen(),
        ),
      ),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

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
                      'S.T.E.P.H.A.N.I.E',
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
              PromptBar(palette: palette),
            ],
          ),
        ),
      ),
    );
  }
}
