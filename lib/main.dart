import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets/panels.dart';
import 'widgets/particle_network.dart';

void main() => runApp(const StephanieApp());

class StephanieApp extends StatefulWidget {
  const StephanieApp({super.key});

  @override
  State<StephanieApp> createState() => _StephanieAppState();
}

class _StephanieAppState extends State<StephanieApp> {
  StephanieTheme _theme = StephanieTheme.limao;

  @override
  Widget build(BuildContext context) {
    final palette = StephaniePalette.of(_theme);
    return MaterialApp(
      title: 'Stephanie',
      debugShowCheckedModeBanner: false,
      theme: palette.toThemeData(),
      home: HomeScreen(
        palette: palette,
        theme: _theme,
        onThemeChanged: (t) => setState(() => _theme = t),
      ),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.palette,
    required this.theme,
    required this.onThemeChanged,
  });

  final StephaniePalette palette;
  final StephanieTheme theme;
  final ValueChanged<StephanieTheme> onThemeChanged;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
          child: Column(
            children: [
              // Topo: nome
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
                        current: theme,
                        palette: palette,
                        onChanged: onThemeChanged,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Meio: cards | animação | cards
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    final side = (c.maxWidth * 0.18).clamp(170.0, 280.0);
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(width: side, child: CardColumn(palette: palette)),
                        const SizedBox(width: 20),
                        Expanded(child: ParticleNetwork(palette: palette)),
                        const SizedBox(width: 20),
                        SizedBox(width: side, child: CardColumn(palette: palette)),
                      ],
                    );
                  },
                ),
              ),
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
