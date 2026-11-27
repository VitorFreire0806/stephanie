import 'dart:convert';
import 'dart:io';

import '../app_state.dart';

/// Um compromisso de um dia, já com o horário local.
class AgendaEvent {
  const AgendaEvent({
    required this.title,
    required this.start,
    required this.allDay,
    required this.calendar,
  });

  final String title;
  final DateTime start;
  final bool allDay;
  final CalendarSource calendar;
}

/// Baixa e lê a agenda (formato iCal / .ics). Google, Outlook, iCloud e
/// qualquer outra agenda que publique um link .ics funcionam do mesmo jeito.
Future<List<AgendaEvent>> fetchEventsForDay(
    CalendarSource cal, DateTime day) async {
  final url = cal.url.trim().replaceFirst(RegExp('^webcals?://'), 'https://');
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'Stephanie/$kAppVersion';
  try {
    final req = await client.getUrl(Uri.parse(url));
    final resp = await req.close().timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw HttpException('HTTP ${resp.statusCode}');
    }
    final text = await resp.transform(utf8.decoder).join();
    return parseIcsForDay(text, day, cal);
  } finally {
    client.close(force: true);
  }
}

List<AgendaEvent> parseIcsForDay(String ics, DateTime day, CalendarSource cal) {
  // Linhas que começam com espaço continuam a anterior (RFC 5545).
  final lines = ics
      .replaceAll('\r\n', '\n')
      .replaceAll(RegExp(r'\n[ \t]'), '')
      .split('\n');
  final dayStart = DateTime(day.year, day.month, day.day);
  final events = <AgendaEvent>[];
  Map<String, String>? cur;
  final props = <String, String>{};

  for (final line in lines) {
    if (line == 'BEGIN:VEVENT') {
      cur = {};
      props.clear();
      continue;
    }
    if (line == 'END:VEVENT' && cur != null) {
      final e = _eventOn(cur, dayStart, cal);
      if (e != null) events.add(e);
      cur = null;
      continue;
    }
    if (cur == null) continue;
    final i = line.indexOf(':');
    if (i <= 0) continue;
    final head = line.substring(0, i);
    final name = head.split(';').first.toUpperCase();
    cur[name] = line.substring(i + 1);
    cur['$name#params'] = head;
  }
  events.sort((a, b) {
    if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
    return a.start.compareTo(b.start);
  });
  return events;
}

AgendaEvent? _eventOn(Map<String, String> e, DateTime day, CalendarSource cal) {
  final raw = e['DTSTART'];
  if (raw == null) return null;
  if ((e['STATUS'] ?? '').toUpperCase() == 'CANCELLED') return null;
  final allDay =
      raw.length == 8 || (e['DTSTART#params'] ?? '').contains('VALUE=DATE');
  final start = _parseDate(raw);
  if (start == null) return null;
  final startDay = DateTime(start.year, start.month, start.day);

  final rrule = e['RRULE'];
  final occurs =
      rrule == null ? startDay == day : _recursOn(rrule, start, startDay, day);
  if (!occurs) return null;

  final title = (e['SUMMARY'] ?? '(sem título)')
      .replaceAll(r'\n', ' ')
      .replaceAll(r'\,', ',')
      .replaceAll(r'\;', ';')
      .replaceAll(r'\\', r'\');
  return AgendaEvent(
    title: title,
    start: DateTime(day.year, day.month, day.day, start.hour, start.minute),
    allDay: allDay,
    calendar: cal,
  );
}

DateTime? _parseDate(String v) {
  final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?')
      .firstMatch(v);
  if (m == null) return null;
  final p = [for (var i = 1; i <= 6; i++) int.tryParse(m.group(i) ?? '') ?? 0];
  if (m.group(7) == 'Z') {
    return DateTime.utc(p[0], p[1], p[2], p[3], p[4], p[5]).toLocal();
  }
  // Horário com TZID é tratado como horário local deste computador.
  return DateTime(p[0], p[1], p[2], p[3], p[4], p[5]);
}

const _weekdays = {
  'MO': 1,
  'TU': 2,
  'WE': 3,
  'TH': 4,
  'FR': 5,
  'SA': 6,
  'SU': 7
};

/// Regras de repetição mais comuns: diária, semanal (com BYDAY), mensal e anual.
/// COUNT e EXDATE ainda não são considerados.
bool _recursOn(String rule, DateTime start, DateTime startDay, DateTime day) {
  if (day.isBefore(startDay)) return false;
  final r = {
    for (final part in rule.split(';'))
      if (part.contains('=')) part.split('=')[0]: part.split('=')[1],
  };
  final until = r['UNTIL'] == null ? null : _parseDate(r['UNTIL']!);
  if (until != null && day.isAfter(until)) return false;
  final interval = int.tryParse(r['INTERVAL'] ?? '1') ?? 1;
  final days = day.difference(startDay).inDays;

  switch (r['FREQ']) {
    case 'DAILY':
      return days % interval == 0;
    case 'WEEKLY':
      final by = (r['BYDAY'] ?? '')
          .split(',')
          .map((d) => _weekdays[d.replaceAll(RegExp(r'[^A-Z]'), '')])
          .whereType<int>()
          .toSet();
      final allowed = by.isEmpty ? {startDay.weekday} : by;
      final mondayStart =
          startDay.subtract(Duration(days: startDay.weekday - 1));
      final weeks = day.difference(mondayStart).inDays ~/ 7;
      return allowed.contains(day.weekday) && weeks % interval == 0;
    case 'MONTHLY':
      final months =
          (day.year - startDay.year) * 12 + day.month - startDay.month;
      return day.day == startDay.day && months % interval == 0;
    case 'YEARLY':
      return day.month == startDay.month &&
          day.day == startDay.day &&
          (day.year - startDay.year) % interval == 0;
  }
  return false;
}
