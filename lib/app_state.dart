import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Versão mostrada em Configurações > Versão. Manter igual ao pubspec.yaml.
const kAppVersion = '0.2.0';
const kRepoOwner = 'VitorFreire0806';
const kRepoName = 'stephanie';

/// Os cards disponíveis na tela.
enum CardKind { status, pc, server, agenda, tasks, actions }

extension CardKindInfo on CardKind {
  String get title => switch (this) {
        CardKind.status => 'Status da Stephanie',
        CardKind.pc => 'Este computador',
        CardKind.server => 'Servidores',
        CardKind.agenda => 'Agenda de hoje',
        CardKind.tasks => 'Tarefas',
        CardKind.actions => 'Ações rápidas',
      };

  IconData get icon => switch (this) {
        CardKind.status => Icons.graphic_eq_rounded,
        CardKind.pc => Icons.memory_rounded,
        CardKind.server => Icons.dns_rounded,
        CardKind.agenda => Icons.event_rounded,
        CardKind.tasks => Icons.checklist_rounded,
        CardKind.actions => Icons.bolt_rounded,
      };
}

String newId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
    math.Random().nextInt(1 << 20).toRadixString(36);

/// Um servidor qualquer que o usuário quer acompanhar.
class ServerConfig {
  ServerConfig({
    required this.id,
    required this.name,
    required this.url,
    this.metricsUrl = '',
    this.token = '',
  });

  final String id;
  final String name;

  /// Endereço testado para saber se está no ar (qualquer URL HTTP/HTTPS).
  final String url;

  /// Opcional: endereço que devolve métricas em JSON (ver agent/ no repositório).
  final String metricsUrl;

  /// Opcional: enviado como "Authorization: Bearer" ao pedir as métricas.
  final String token;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'metricsUrl': metricsUrl,
        'token': token,
      };

  factory ServerConfig.fromJson(Map<String, dynamic> j) => ServerConfig(
        id: j['id'] as String? ?? newId(),
        name: j['name'] as String? ?? 'Servidor',
        url: j['url'] as String? ?? '',
        metricsUrl: j['metricsUrl'] as String? ?? '',
        token: j['token'] as String? ?? '',
      );
}

/// Provedores de agenda. Todos se conectam pelo link iCal (.ics) da agenda.
enum CalendarProvider { google, outlook, apple, ics }

extension CalendarProviderInfo on CalendarProvider {
  String get label => switch (this) {
        CalendarProvider.google => 'Google Agenda',
        CalendarProvider.outlook => 'Outlook / Microsoft 365',
        CalendarProvider.apple => 'Apple iCloud',
        CalendarProvider.ics => 'Outra agenda (link .ics)',
      };

  String get help => switch (this) {
        CalendarProvider.google =>
          'No Google Agenda (web): Configurações > clique na agenda > '
              '"Endereço secreto no formato iCal". Copie o link.',
        CalendarProvider.outlook =>
          'No Outlook (web): Configurações > Calendário > Calendários '
              'compartilhados > Publicar um calendário > copie o link ICS.',
        CalendarProvider.apple =>
          'No app Calendário do iPhone ou do Mac: toque no ⓘ da agenda > '
              'Agenda Pública > Compartilhar Link. O link webcal:// funciona.',
        CalendarProvider.ics =>
          'Qualquer agenda que ofereça um link de assinatura iCal (.ics), '
              'como Proton, Zoho, Nextcloud ou Fastmail.',
      };
}

class CalendarSource {
  CalendarSource({
    required this.id,
    required this.name,
    required this.provider,
    required this.url,
    required this.color,
  });

  final String id;
  final String name;
  final CalendarProvider provider;
  final String url;
  final int color;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'provider': provider.name,
        'url': url,
        'color': color,
      };

  factory CalendarSource.fromJson(Map<String, dynamic> j) => CalendarSource(
        id: j['id'] as String? ?? newId(),
        name: j['name'] as String? ?? 'Agenda',
        provider: CalendarProvider.values.firstWhere(
          (p) => p.name == j['provider'],
          orElse: () => CalendarProvider.ics,
        ),
        url: j['url'] as String? ?? '',
        color: j['color'] as int? ?? 0xFF2F6BFF,
      );
}

class TaskItem {
  TaskItem({required this.id, required this.text, this.done = false});

  final String id;
  final String text;
  bool done;

  Map<String, dynamic> toJson() => {'id': id, 'text': text, 'done': done};

  factory TaskItem.fromJson(Map<String, dynamic> j) => TaskItem(
        id: j['id'] as String? ?? newId(),
        text: j['text'] as String? ?? '',
        done: j['done'] as bool? ?? false,
      );
}

/// Tudo o que o usuário configura, salvo num JSON só deste computador.
class AppController extends ChangeNotifier {
  static const defaultLeft = [CardKind.status, CardKind.pc, CardKind.server];
  static const defaultRight = [
    CardKind.agenda,
    CardKind.tasks,
    CardKind.actions
  ];

  StephanieTheme theme = StephanieTheme.limao;
  List<CardKind> left = [...defaultLeft];
  List<CardKind> right = [...defaultRight];
  List<ServerConfig> servers = [];
  List<CalendarSource> calendars = [];
  List<TaskItem> tasks = [];

  final DateTime startedAt = DateTime.now();

  /// Em testes não lemos nem gravamos nada em disco.
  bool persist = true;

  /// Em testes os cards não leem sensores nem acessam a rede.
  bool live = true;

  StephaniePalette get palette => StephaniePalette.of(theme);

  List<CardKind> get hidden => CardKind.values
      .where((k) => !left.contains(k) && !right.contains(k))
      .toList();

  static File get settingsFile {
    final env = Platform.environment;
    final String base;
    if (Platform.isWindows) {
      base = '${env['APPDATA'] ?? '.'}\\TechLab\\Stephanie';
    } else if (Platform.isMacOS) {
      base = '${env['HOME']}/Library/Application Support/Stephanie';
    } else {
      base = '${env['XDG_CONFIG_HOME'] ?? '${env['HOME']}/.config'}/stephanie';
    }
    return File('$base${Platform.pathSeparator}settings.json');
  }

  Future<void> load() async {
    if (!persist) return;
    try {
      final f = settingsFile;
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      theme = StephanieTheme.values.firstWhere(
        (t) => t.name == j['theme'],
        orElse: () => StephanieTheme.limao,
      );
      List<CardKind> cards(Object? v) => [
            for (final n in (v as List? ?? const []))
              ...CardKind.values.where((k) => k.name == n),
          ];
      if (j.containsKey('left')) left = cards(j['left']);
      if (j.containsKey('right')) right = cards(j['right']);
      right.removeWhere(left.contains);
      servers = [
        for (final s in (j['servers'] as List? ?? const []))
          ServerConfig.fromJson(s as Map<String, dynamic>),
      ];
      calendars = [
        for (final c in (j['calendars'] as List? ?? const []))
          CalendarSource.fromJson(c as Map<String, dynamic>),
      ];
      tasks = [
        for (final t in (j['tasks'] as List? ?? const []))
          TaskItem.fromJson(t as Map<String, dynamic>),
      ];
      notifyListeners();
    } catch (e) {
      debugPrint('Stephanie: não foi possível ler as configurações: $e');
    }
  }

  Map<String, dynamic> toJson() => {
        'version': kAppVersion,
        'theme': theme.name,
        'left': [for (final k in left) k.name],
        'right': [for (final k in right) k.name],
        'servers': [for (final s in servers) s.toJson()],
        'calendars': [for (final c in calendars) c.toJson()],
        'tasks': [for (final t in tasks) t.toJson()],
      };

  Timer? _saveTimer;

  void _changed() {
    notifyListeners();
    if (!persist) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final f = settingsFile;
        await f.parent.create(recursive: true);
        await f.writeAsString(
            const JsonEncoder.withIndent('  ').convert(toJson()));
      } catch (e) {
        debugPrint('Stephanie: não foi possível salvar: $e');
      }
    });
  }

  // ---- Tema
  void setTheme(StephanieTheme t) {
    theme = t;
    _changed();
  }

  // ---- Disposição dos cards
  /// Move [card] para a coluna indicada, na posição de [onto] (ou no fim).
  void moveCard(CardKind card, {required bool toLeft, CardKind? onto}) {
    if (card == onto) return;
    final from =
        left.contains(card) ? left : (right.contains(card) ? right : null);
    final target = toLeft ? left : right;
    final fromIndex = from?.indexOf(card) ?? -1;
    final ontoIndex = onto == null ? -1 : target.indexOf(onto);
    from?.remove(card);
    if (onto == null || ontoIndex < 0) {
      target.add(card);
    } else {
      var i = target.indexOf(onto);
      if (identical(from, target) && fromIndex < ontoIndex) i += 1;
      target.insert(i, card);
    }
    _changed();
  }

  void hideCard(CardKind card) {
    left.remove(card);
    right.remove(card);
    _changed();
  }

  void showCard(CardKind card) {
    if (!hidden.contains(card)) return;
    (left.length <= right.length ? left : right).add(card);
    _changed();
  }

  void resetLayout() {
    left = [...defaultLeft];
    right = [...defaultRight];
    _changed();
  }

  // ---- Servidores
  void addServer(ServerConfig s) {
    servers.add(s);
    _changed();
  }

  void removeServer(String id) {
    servers.removeWhere((s) => s.id == id);
    _changed();
  }

  // ---- Agendas
  void addCalendar(CalendarSource c) {
    calendars.add(c);
    _changed();
  }

  void removeCalendar(String id) {
    calendars.removeWhere((c) => c.id == id);
    _changed();
  }

  // ---- Tarefas
  void addTask(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    tasks.add(TaskItem(id: newId(), text: t));
    _changed();
  }

  void toggleTask(String id) {
    for (final t in tasks) {
      if (t.id == id) t.done = !t.done;
    }
    _changed();
  }

  void removeTask(String id) {
    tasks.removeWhere((t) => t.id == id);
    _changed();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}

/// Dá acesso ao [AppController] em qualquer ponto da árvore.
class AppScope extends InheritedNotifier<AppController> {
  const AppScope({
    super.key,
    required AppController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  static AppController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

/// Abre um link no navegador padrão, sem depender de plugins.
Future<void> openUrl(String url) async {
  try {
    if (Platform.isWindows) {
      await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
    } else if (Platform.isMacOS) {
      await Process.start('open', [url]);
    } else {
      await Process.start('xdg-open', [url]);
    }
  } catch (_) {}
}
