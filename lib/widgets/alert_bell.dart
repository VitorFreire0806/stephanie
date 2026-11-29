import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../services/alerts.dart';
import '../theme.dart';
import 'package:stephanie/i18n/i18n.dart';

/// Sino no topo: mostra quantos alertas novos há e a lista dos recentes.
class AlertBell extends StatelessWidget {
  const AlertBell({super.key});

  static Color colorOf(AlertLevel l, StephaniePalette p) => switch (l) {
        AlertLevel.critical => StephaniePalette.bad,
        AlertLevel.warning => StephaniePalette.warn,
        AlertLevel.info => p.accent,
      };

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final center = app.alertCenter;
    return ListenableBuilder(
      listenable: center,
      builder: (context, _) => PopupMenuButton<int>(
        tooltip: tr('Alertas'),
        position: PopupMenuPosition.under,
        onOpened: center.markRead,
        constraints: const BoxConstraints(minWidth: 340, maxWidth: 380),
        itemBuilder: (_) => [
          if (center.alerts.isEmpty)
            PopupMenuItem<int>(
              enabled: false,
              child: Text(
                app.alertsEnabled
                    ? tr('Nenhum alerta. A {0} avisa aqui quando um servidor cair, o disco encher ou um compromisso estiver chegando.', [app.assistantName])
                    : tr('Os alertas estão desligados (Configurações > Geral).'),
                style: const TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
          for (final a in center.alerts.take(20))
            PopupMenuItem<int>(
              enabled: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child:
                        Icon(Icons.circle, size: 9, color: colorOf(a.level, p)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a.title,
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600)),
                        Text(a.detail,
                            style: const TextStyle(fontSize: 12, height: 1.35)),
                        Text(
                          '${a.time.hour.toString().padLeft(2, '0')}:${a.time.minute.toString().padLeft(2, '0')}',
                          style: const TextStyle(fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (center.alerts.isNotEmpty) const PopupMenuDivider(),
          if (center.alerts.isNotEmpty)
            PopupMenuItem<int>(
              onTap: center.clearAll,
              child:
                  Text(tr('Limpar alertas'), style: TextStyle(fontSize: 12)),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Badge(
            isLabelVisible: center.unread > 0,
            label: Text('${center.unread}'),
            backgroundColor: StephaniePalette.bad,
            child: Icon(
              app.alertsEnabled
                  ? Icons.notifications_none_rounded
                  : Icons.notifications_off_outlined,
              color: p.mutedText,
              size: 20,
            ),
          ),
        ),
      ),
    );
  }
}
