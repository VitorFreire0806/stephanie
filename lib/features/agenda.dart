import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../app_state.dart';
import '../services/calendar_ics.dart';

/// Compromisso criado pela Stephanie (ou pela pessoa, no app).
class LocalEvent {
  LocalEvent({
    required this.id,
    required this.title,
    required this.start,
    this.minutes = 60,
    this.allDay = false,
    this.notes = '',
    this.synced = false,
  });

  final String id;
  final String title;
  final DateTime start;
  final int minutes;
  final bool allDay;
  final String notes;

  /// Já foi enviado para a agenda online (CalDAV).
  bool synced;

  DateTime get end => start.add(Duration(minutes: minutes));

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'start': start.toIso8601String(),
        'minutes': minutes,
        'allDay': allDay,
        'notes': notes,
        'synced': synced,
      };

  factory LocalEvent.fromJson(Map<String, dynamic> j) => LocalEvent(
        id: j['id'] as String? ?? newId(),
        title: j['title'] as String? ?? '',
        start: DateTime.tryParse(j['start'] as String? ?? '') ?? DateTime.now(),
        minutes: j['minutes'] as int? ?? 60,
        allDay: j['allDay'] as bool? ?? false,
        notes: j['notes'] as String? ?? '',
        synced: j['synced'] as bool? ?? false,
      );

  /// O compromisso como iCalendar (para a agenda online).
  String toIcs() {
    String utc(DateTime d) {
      final u = d.toUtc();
      String two(int v) => v.toString().padLeft(2, '0');
      return '${u.year}${two(u.month)}${two(u.day)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
    }

    String date(DateTime d) =>
        '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    String esc(String s) => s
        .replaceAll(r'\', r'\\')
        .replaceAll(';', r'\;')
        .replaceAll(',', r'\,')
        .replaceAll('\n', r'\n');
    return [
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//Tech Lab//Stephanie//PT',
      'BEGIN:VEVENT',
      'UID:$id@stephanie.techlab',
      'DTSTAMP:${utc(DateTime.now())}',
      if (allDay) ...[
        'DTSTART;VALUE=DATE:${date(start)}',
        'DTEND;VALUE=DATE:${date(start.add(const Duration(days: 1)))}',
      ] else ...[
        'DTSTART:${utc(start)}',
        'DTEND:${utc(end)}',
      ],
      'SUMMARY:${esc(title)}',
      if (notes.isNotEmpty) 'DESCRIPTION:${esc(notes)}',
      'END:VEVENT',
      'END:VCALENDAR',
      '',
    ].join('\r\n');
  }
}

/// Agenda online que aceita gravação (CalDAV: iCloud, Nextcloud, Fastmail,
/// Zoho, Proton Bridge…). O Google não aceita senha simples.
class CalDavTarget {
  const CalDavTarget({this.url = '', this.user = '', this.password = ''});

  /// Endereço da agenda (coleção), terminando em "/".
  final String url;
  final String user;
  final String password;

  bool get configured => url.trim().isNotEmpty;

  Map<String, dynamic> toJson(String Function(String) protect) =>
      {'url': url, 'user': user, 'password': protect(password)};

  factory CalDavTarget.fromJson(
          Map<String, dynamic>? j, String Function(String) reveal) =>
      j == null
          ? const CalDavTarget()
          : CalDavTarget(
              url: j['url'] as String? ?? '',
              user: j['user'] as String? ?? '',
              password: reveal(j['password'] as String? ?? ''),
            );

  Uri _eventUri(LocalEvent e) {
    final base = url.trim().endsWith('/') ? url.trim() : '${url.trim()}/';
    return Uri.parse('$base${e.id}.ics');
  }

  Future<HttpClientResponse> _send(String method, Uri uri, [String? body]) async {
    final client = HttpClient()..userAgent = 'Stephanie/$kAppVersion';
    try {
      final req = await client.openUrl(method, uri);
      if (user.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader,
            'Basic ${base64.encode(utf8.encode('$user:$password'))}');
      }
      if (body != null) {
        req.headers.contentType = ContentType('text', 'calendar', charset: 'utf-8');
        req.add(utf8.encode(body));
      }
      final r = await req.close().timeout(const Duration(seconds: 20));
      await r.drain<void>();
      return r;
    } finally {
      client.close();
    }
  }

  /// Grava (ou atualiza) o compromisso na agenda online.
  Future<void> put(LocalEvent e) async {
    final r = await _send('PUT', _eventUri(e), e.toIcs());
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw StateError('A agenda online recusou o usuário ou a senha (${r.statusCode}).');
    }
    if (r.statusCode >= 300) {
      throw StateError('A agenda online respondeu ${r.statusCode}.');
    }
  }

  Future<void> delete(LocalEvent e) async {
    final r = await _send('DELETE', _eventUri(e));
    if (r.statusCode >= 300 && r.statusCode != 404) {
      throw StateError('A agenda online respondeu ${r.statusCode}.');
    }
  }
}

/// Os compromissos da própria Stephanie, mais o envio para a agenda online.
class LocalAgenda {
  LocalAgenda(this._changed);

  final void Function() _changed;
  final events = <LocalEvent>[];
  CalDavTarget caldav = const CalDavTarget();

  static final source = CalendarSource(
      id: 'stephanie',
      name: 'Stephanie',
      provider: CalendarProvider.ics,
      url: '',
      color: 0xFF7C5CFF);

  void load(Map<String, dynamic>? j, String Function(String) reveal) {
    if (j == null) return;
    events
      ..clear()
      ..addAll([
        for (final e in (j['events'] as List? ?? const []))
          LocalEvent.fromJson(e as Map<String, dynamic>)
      ]);
    caldav = CalDavTarget.fromJson(j['caldav'] as Map<String, dynamic>?, reveal);
  }

  Map<String, dynamic> toJson(String Function(String) protect) => {
        'events': [for (final e in events) e.toJson()],
        'caldav': caldav.toJson(protect),
      };

  /// Cria o compromisso e, se houver agenda online, envia. Devolve um aviso
  /// se o envio falhar (o compromisso fica salvo aqui mesmo assim).
  Future<String?> add(LocalEvent e) async {
    events
      ..add(e)
      ..sort((a, b) => a.start.compareTo(b.start));
    _changed();
    return _sync(e);
  }

  Future<String?> _sync(LocalEvent e) async {
    if (!caldav.configured) return null;
    try {
      await caldav.put(e);
      e.synced = true;
      _changed();
      return null;
    } catch (err) {
      return err is StateError ? err.message : 'Não consegui enviar: $err';
    }
  }

  Future<String?> remove(String id) async {
    final e = events.where((x) => x.id == id).firstOrNull;
    if (e == null) return null;
    events.remove(e);
    _changed();
    if (!caldav.configured || !e.synced) return null;
    try {
      await caldav.delete(e);
      return null;
    } catch (err) {
      return err is StateError ? err.message : '$err';
    }
  }

  void setCalDav(CalDavTarget t) {
    caldav = t;
    _changed();
  }

  /// Envia o que ainda não foi para a agenda online.
  Future<int> syncPending() async {
    var n = 0;
    for (final e in [...events.where((e) => !e.synced)]) {
      if (await _sync(e) == null) n++;
    }
    return n;
  }

  /// Apaga compromissos que já passaram há mais de 30 dias.
  void prune() {
    final limit = DateTime.now().subtract(const Duration(days: 30));
    final before = events.length;
    events.removeWhere((e) => e.end.isBefore(limit));
    if (events.length != before) _changed();
  }

  List<AgendaEvent> forDay(DateTime day) {
    final d0 = DateTime(day.year, day.month, day.day);
    final d1 = d0.add(const Duration(days: 1));
    return [
      for (final e in events)
        if (!e.start.isBefore(d0) && e.start.isBefore(d1))
          AgendaEvent(
              title: e.title, start: e.start, allDay: e.allDay, calendar: source),
    ];
  }
}

/// Compromissos do dia em todas as agendas (as conectadas e as da Stephanie).
/// [failed] recebe o nome das agendas que não abriram.
Future<List<AgendaEvent>> agendaForDay(AppController app, DateTime day,
    {List<String>? failed}) async {
  final all = <AgendaEvent>[...app.features.agenda.forDay(day)];
  await Future.wait(app.calendars.map((c) async {
    try {
      all.addAll(await fetchEventsForDay(c, day));
    } catch (_) {
      failed?.add(c.name);
    }
  }));
  all.sort((a, b) {
    if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
    return a.start.compareTo(b.start);
  });
  return all;
}

/// "amanhã 15h", "2026-12-03 09:30", "quinta 14:00"… → data e hora.
DateTime? parseWhen(String text, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final t = text.toLowerCase().trim();
  var day = DateTime(n.year, n.month, n.day);
  final iso = RegExp(r'(\d{4})-(\d{2})-(\d{2})').firstMatch(t);
  final br = RegExp(r'\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?').firstMatch(t);
  if (iso != null) {
    day = DateTime(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
  } else if (br != null) {
    var y = int.tryParse(br[3] ?? '') ?? n.year;
    if (y < 100) y += 2000;
    day = DateTime(y, int.parse(br[2]!), int.parse(br[1]!));
  } else if (t.contains('depois de amanh')) {
    day = day.add(const Duration(days: 2));
  } else if (t.contains('amanh')) {
    day = day.add(const Duration(days: 1));
  } else {
    const names = ['segunda', 'terça', 'quarta', 'quinta', 'sexta', 'sábado', 'domingo'];
    const plain = ['segunda', 'terca', 'quarta', 'quinta', 'sexta', 'sabado', 'domingo'];
    for (var i = 0; i < 7; i++) {
      if (t.contains(names[i]) || t.contains(plain[i])) {
        var diff = (i + 1) - n.weekday;
        if (diff <= 0) diff += 7;
        day = day.add(Duration(days: diff));
        break;
      }
    }
  }
  // Hora: "15h", "15h30", "15:30", "às 9".
  final hm = RegExp(r'\b(\d{1,2})(?:[:h](\d{2})|h)\b').firstMatch(t) ??
      RegExp(r'(?:às|as)\s+(\d{1,2})\b').firstMatch(t);
  if (hm == null) return day;
  final h = int.parse(hm[1]!);
  final m = hm.groupCount >= 2 ? int.tryParse(hm[2] ?? '') ?? 0 : 0;
  if (h > 23 || m > 59) return day;
  return DateTime(day.year, day.month, day.day, h, m);
}
