import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:stephanie/ai/agent.dart';
import 'package:stephanie/ai/ai_models.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/app_state.dart';
import 'package:stephanie/features/features.dart';
import 'package:stephanie/knowledge/knowledge_base.dart';
import 'package:stephanie/knowledge/pdf_text.dart';
import 'package:stephanie/voice/voice_loop.dart';

AppController _offline() => AppController()
  ..persist = false
  ..live = false;

/// Servidor HTTP local que responde [handler] e guarda o último corpo recebido.
class _Mock {
  _Mock(this.server);
  final HttpServer server;
  final bodies = <Map<String, dynamic>>[];
  String get url => 'http://127.0.0.1:${server.port}';

  static Future<_Mock> start(
      FutureOr<void> Function(HttpRequest req, Map<String, dynamic> body, int call) handler) async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final m = _Mock(s);
    var calls = 0;
    s.listen((req) async {
      final text = await utf8.decoder.bind(req).join();
      final body = text.isEmpty ? <String, dynamic>{} : jsonDecode(text) as Map<String, dynamic>;
      m.bodies.add(body);
      await handler(req, body, calls++);
      await req.response.close();
    });
    return m;
  }
}

void _sse(HttpRequest req, List<Map<String, dynamic>> events, {bool openai = false}) {
  req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
  for (final e in events) {
    if (!openai) req.response.write('event: ${e['type']}\n');
    req.response.write('data: ${jsonEncode(e)}\n\n');
  }
  if (openai) req.response.write('data: [DONE]\n\n');
}

void main() {
  // -------------------------------------------------------------------------
  group('Memória', () {
    test('guarda sem repetir, esquece e entra no contexto', () {
      final app = _offline();
      final m = app.features.memory;
      m.remember('O Raspberry fica na loja.');
      m.remember('o raspberry fica na loja');
      expect(m.facts, hasLength(1));
      m.remember('O cliente Padaria Sol prefere WhatsApp.');
      expect(app.features.context(), contains('Padaria Sol'));
      expect(m.forget('raspberry'), 1);
      expect(m.facts.single.text, contains('Padaria'));
      m.setEnabled(false);
      expect(app.features.context(), isNull);
    });

    test('a ferramenta lembrar recusa senhas', () async {
      final app = _offline();
      final t = app.features.tools().firstWhere((t) => t.name == 'lembrar');
      expect(await t.run({'fato': 'A senha do roteador é 1234'}), contains('Não guardo'));
      expect(app.features.memory.facts, isEmpty);
      expect(await t.run({'fato': 'O site da Ciontek usa WordPress'}), contains('Guardado'));
    });
  });

  // -------------------------------------------------------------------------
  group('Agenda própria', () {
    final now = DateTime(2026, 11, 30, 10, 0); // segunda-feira
    test('entende datas em português', () {
      expect(parseWhen('amanhã 15h', now: now), DateTime(2026, 12, 1, 15, 0));
      expect(parseWhen('quinta 9:30', now: now), DateTime(2026, 12, 3, 9, 30));
      expect(parseWhen('2026-12-10 14:00', now: now), DateTime(2026, 12, 10, 14, 0));
      expect(parseWhen('05/12 às 8', now: now), DateTime(2026, 12, 5, 8, 0));
      expect(parseWhen('depois de amanhã', now: now), DateTime(2026, 12, 2));
      expect(parseWhen('segunda 10h', now: now), DateTime(2026, 12, 7, 10, 0));
    });

    test('compromisso vira iCalendar e aparece no dia', () async {
      final app = _offline();
      final e = LocalEvent(id: 'abc', title: 'Reunião, Padaria Sol', start: DateTime(2026, 12, 3, 15), minutes: 45);
      expect(await app.features.agenda.add(e), isNull);
      final ics = e.toIcs();
      expect(ics, contains('BEGIN:VEVENT'));
      expect(ics, contains(r'SUMMARY:Reunião\, Padaria Sol'));
      expect(ics, contains('UID:abc@stephanie.techlab'));
      expect(app.features.agenda.forDay(DateTime(2026, 12, 3)).single.title, 'Reunião, Padaria Sol');
      expect(app.features.agenda.forDay(DateTime(2026, 12, 4)), isEmpty);
      final list = await agendaForDay(app, DateTime(2026, 12, 3));
      expect(list.single.calendar.name, 'Stephanie');
    });

    test('a ferramenta marca e desmarca', () async {
      final app = _offline();
      final tools = {for (final t in app.features.tools()) t.name: t};
      final r = await tools['criar_compromisso']!.run({'titulo': 'Dentista', 'inicio': '2026-12-09 09:15'});
      expect(r, contains('09/12/2026 09:15'));
      expect(app.features.agenda.events.single.minutes, 60);
      expect(tools['apagar_compromisso']!.confirm, isNotNull);
      expect(await tools['apagar_compromisso']!.run({'trecho': 'dentista'}), contains('Desmarcado'));
      expect(app.features.agenda.events, isEmpty);
    });

    test('CalDAV: envia por PUT com autenticação e apaga por DELETE', () async {
      final seen = <String>[];
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      s.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        seen.add('${req.method} ${req.uri.path} ${req.headers.value('authorization')} ${body.contains('BEGIN:VCALENDAR')}');
        req.response.statusCode = req.method == 'PUT' ? 201 : 204;
        await req.response.close();
      });
      final app = _offline();
      app.features.agenda.setCalDav(CalDavTarget(
          url: 'http://127.0.0.1:${s.port}/cal/pessoal', user: 'vitor', password: 'x'));
      final e = LocalEvent(id: 'e1', title: 'Teste', start: DateTime(2026, 12, 1, 9));
      expect(await app.features.agenda.add(e), isNull);
      expect(e.synced, isTrue);
      await app.features.agenda.remove('e1');
      await s.close(force: true);
      final auth = 'Basic ${base64.encode(utf8.encode('vitor:x'))}';
      expect(seen, ['PUT /cal/pessoal/e1.ics $auth true', 'DELETE /cal/pessoal/e1.ics $auth false']);
    });
  });

  // -------------------------------------------------------------------------
  group('Rotinas', () {
    test('horário, dias e uma vez por minuto', () {
      final r = Routine(id: 'r', name: 'Backup', action: RoutineAction.backup, hour: 3, minute: 0, days: [1, 2, 3, 4, 5]);
      expect(r.daysLabel, 'de segunda a sexta');
      final mon3 = DateTime(2026, 11, 30, 3, 0, 10);
      expect(r.isDue(mon3), isTrue);
      r.lastRun = mon3;
      expect(r.isDue(mon3.add(const Duration(seconds: 30))), isFalse);
      expect(r.isDue(DateTime(2026, 12, 5, 3, 0)), isFalse); // sábado
      expect(r.nextRun(DateTime(2026, 12, 4, 4, 0)), DateTime(2026, 12, 7, 3, 0));
    });

    test('o relógio dispara a rotina, o resultado vai para a rotina', () async {
      final app = _offline();
      final f = app.features;
      String? spoken;
      f.onBriefing = (t, s) async => spoken = t;
      final r = Routine(id: 'b', name: 'Resumo', action: RoutineAction.briefing, hour: 8, minute: 30);
      f.saveRoutine(r);
      expect(f.scheduler.tick(DateTime(2026, 11, 30, 8, 30, 5)), 1);
      expect(f.scheduler.tick(DateTime(2026, 11, 30, 8, 30, 25)), 0);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(spoken, matches(RegExp(r'^(Bom dia|Boa tarde|Boa noite)! Hoje é ')));
      expect(r.lastOk, isTrue);
    });

    test('rotina de servidor sem comando configurado falha e avisa', () async {
      final app = _offline();
      app.addServer(ServerConfig(id: 's', name: 'Raspberry', sshHost: '10.0.0.5', sshUser: 'pi'));
      final f = app.features;
      String? failed;
      f.onRoutineDone = (r, ok, m) => failed = ok ? null : m;
      final (ok, msg) = await f.runRoutine(
          Routine(id: 'x', name: 'Publicar', action: RoutineAction.publish, hour: 1, minute: 0, serverId: 's'));
      expect(ok, isFalse);
      expect(msg, contains('não tem esse comando'));
      expect(failed, isNotNull);
    });

    test('criar_rotina pede aprovação e entende "dias úteis"', () async {
      final app = _offline();
      app.addServer(ServerConfig(id: 's', name: 'Raspberry', sshHost: '10.0.0.5', sshUser: 'pi', backupCommand: '/home/pi/backup.sh'));
      final t = app.features.tools().firstWhere((t) => t.name == 'criar_rotina');
      expect(t.confirm!({'nome': 'Backup', 'acao': 'backup', 'horario': '03:00'}), contains('Backup'));
      final out = await t.run({'nome': 'Backup', 'acao': 'backup', 'horario': '3h', 'dias': 'uteis', 'servidor': 'rasp'});
      expect(out, contains('03:00'));
      expect(app.features.routines.single.days, [1, 2, 3, 4, 5]);
      expect(app.features.routines.single.serverId, 's');
    });
  });

  // -------------------------------------------------------------------------
  test('Registro de ações: guarda, corta a saída longa e descreve', () {
    final log = ActionLog();
    log.add(ActionEntry(
        time: DateTime(2026, 11, 30, 3), kind: 'backup', target: 'Raspberry', command: 'backup.sh', ok: true,
        exitCode: 0, output: 'x' * 5000, origin: 'rotina: Backup'));
    expect(log.entries.single.output.length, lessThan(2100));
    expect(log.describe(), contains('OK · backup em Raspberry: backup.sh (rotina: Backup)'));
    final back = ActionEntry.fromJson(log.entries.first.toJson());
    expect(back.exitCode, 0);
  });

  // -------------------------------------------------------------------------
  group('Sites', () {
    test('domínio registrável', () {
      expect(registrableDomain('www.loja.tech-lab.com.br'), 'tech-lab.com.br');
      expect(registrableDomain('ciontek.pt'), 'ciontek.pt');
      expect(registrableDomain('app.exemplo.com'), 'exemplo.com');
      expect(registrableDomain('a.b.co.uk'), 'b.co.uk');
    });

    test('no ar, 404 e porta fechada', () async {
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      s.listen((req) async {
        req.response.statusCode = req.uri.path == '/sumiu' ? 404 : 200;
        req.response.write('ok');
        await req.response.close();
      });
      Future<DateTime?> noDomain(String _) async => null;
      final ok = await probeSite(SiteConfig(id: '1', name: 'Local', url: 'http://127.0.0.1:${s.port}/'),
          domainLookup: noDomain);
      expect(ok.online, isTrue);
      expect(ok.statusCode, 200);
      expect(ok.latencyMs, isNotNull);
      final missing = await probeSite(SiteConfig(id: '2', name: 'Local', url: 'http://127.0.0.1:${s.port}/sumiu'),
          domainLookup: noDomain);
      expect(missing.online, isFalse);
      expect(missing.error, contains('404'));
      final port = s.port;
      await s.close(force: true);
      final down = await probeSite(SiteConfig(id: '3', name: 'x', url: 'http://127.0.0.1:$port/'),
          domainLookup: noDomain, timeout: const Duration(seconds: 3));
      expect(down.online, isFalse);
      expect(down.error, contains('sem conexão'));
    });

    test('alertas: site cai, certificado e domínio perto de vencer', () {
      final app = _offline()..alertsEnabled = true;
      final st = SiteStatus(
          checked: DateTime.now(),
          online: false,
          error: 'sem conexão',
          sslExpires: DateTime.now().add(const Duration(days: 5, hours: 1)),
          domainExpires: DateTime.now().add(const Duration(days: 20, hours: 1)));
      expect(st.describe(SiteConfig(id: 'a', name: 'Ciontek', url: 'ciontek.pt')), contains('FORA DO AR'));
      app.features.sites.add(SiteConfig(id: 'a', name: 'Ciontek', url: 'ciontek.pt'));
      app.features.siteMonitor.setStatus('a', st);
      app.alertCenter.checkSites();
      final titles = app.alertCenter.alerts.map((a) => a.title).toList();
      expect(titles, containsAll(['Ciontek fora do ar', 'Certificado de Ciontek vence em 5 dias', 'Domínio de Ciontek vence em 20 dias']));
      // Não repete o mesmo aviso na verificação seguinte.
      app.alertCenter.checkSites();
      expect(app.alertCenter.alerts, hasLength(titles.length));
      expect(st.sslDays, 5);
      expect(st.domainDays, 20);
    });
  });

  // -------------------------------------------------------------------------
  group('E-mail', () {
    test('MIME: multipart, quoted-printable, base64 e cabeçalhos codificados', () {
      expect(decodeHeader('=?UTF-8?B?T3LDp2FtZW50byBhcHJvdmFkbw==?='), 'Orçamento aprovado');
      expect(decodeHeader('=?ISO-8859-1?Q?Reuni=E3o_amanh=E3?='), 'Reunião amanhã');
      expect(decodeHeader('Sem codificação'), 'Sem codificação');
      final raw = 'From: =?UTF-8?Q?Jo=C3=A3o?= <joao@x.com>\r\n'
          'Subject: Teste\r\n'
          'Content-Type: multipart/alternative; boundary="b1"\r\n\r\n'
          '--b1\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n'
          'Ol=C3=A1, tudo bem? O pre=C3=A7o =C3=A9 1.450 =E2=82=AC.\r\n'
          '--b1\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n'
          '${base64.encode(utf8.encode('<p>HTML</p>'))}\r\n--b1--\r\n';
      final m = parseMime(Uint8List.fromList(latin1.encode(raw)));
      expect(m.text.trim(), 'Olá, tudo bem? O preço é 1.450 €.');
      expect(decodeHeader(m.headers['from']!), 'João <joao@x.com>');
      expect(parseMailDate('Mon, 30 Nov 2026 09:15:00 +0000')!.toUtc(), DateTime.utc(2026, 11, 30, 9, 15));
    });

    test('IMAP de verdade (servidor local com TLS): lista, abre e grava rascunho', () async {
      final openssl = [r'C:\Program Files\Git\usr\bin\openssl.exe', '/usr/bin/openssl'].firstWhere(
          (p) => File(p).existsSync(),
          orElse: () => '');
      if (openssl.isEmpty) return markTestSkipped('sem openssl para o certificado de teste');
      final dir = await Directory.systemTemp.createTemp('imap_test');
      final key = '${dir.path}/key.pem', cert = '${dir.path}/cert.pem';
      await Process.run(openssl,
          ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', key, '-out', cert, '-days', '1', '-subj', '/CN=localhost']);
      final ctx = SecurityContext()
        ..useCertificateChain(cert)
        ..usePrivateKey(key);
      final server = await SecureServerSocket.bind(InternetAddress.loopbackIPv4, 0, ctx);
      final appended = <String>[];
      final commands = <String>[];
      server.listen((sock) {
        sock.write('* OK IMAP pronto\r\n');
        var buffer = '';
        int? waitLiteral;
        String? literalTag;
        sock.listen((data) {
          buffer += latin1.decode(data);
          while (true) {
            if (waitLiteral != null) {
              if (buffer.length < waitLiteral! + 2) return;
              appended.add(buffer.substring(0, waitLiteral!));
              buffer = buffer.substring(waitLiteral! + 2);
              waitLiteral = null;
              sock.write('$literalTag OK APPEND feito\r\n');
              continue;
            }
            final i = buffer.indexOf('\r\n');
            if (i < 0) return;
            final line = buffer.substring(0, i);
            buffer = buffer.substring(i + 2);
            final tag = line.split(' ').first;
            final cmd = line.substring(tag.length + 1);
            commands.add(cmd.split(' ').first);
            if (cmd.startsWith('LOGIN')) {
              sock.write(cmd.contains('"errada"') ? '$tag NO [AUTHENTICATIONFAILED] Invalid credentials\r\n' : '$tag OK logado\r\n');
            } else if (cmd.startsWith('EXAMINE')) {
              sock.write('* 3 EXISTS\r\n$tag OK [READ-ONLY] ok\r\n');
            } else if (cmd.startsWith('UID SEARCH')) {
              sock.write('* SEARCH 7 9\r\n$tag OK\r\n');
            } else if (cmd.startsWith('UID FETCH 7,9')) {
              const h7 = 'From: Cliente <c@x.com>\r\nSubject: =?UTF-8?Q?Or=C3=A7amento?=\r\nDate: Mon, 30 Nov 2026 09:15:00 +0000\r\nMessage-ID: <m7@x>\r\n\r\n';
              const h9 = 'From: Banco <b@x.com>\r\nSubject: Aviso\r\nDate: Mon, 30 Nov 2026 10:00:00 +0000\r\n\r\n';
              sock.write('* 1 FETCH (UID 7 FLAGS () BODY[HEADER.FIELDS (FROM SUBJECT DATE MESSAGE-ID)] {${h7.length}}\r\n$h7)\r\n');
              sock.write('* 2 FETCH (UID 9 FLAGS (\\Seen) BODY[HEADER.FIELDS (FROM SUBJECT DATE MESSAGE-ID)] {${h9.length}}\r\n$h9)\r\n');
              sock.write('$tag OK\r\n');
            } else if (cmd.startsWith('UID FETCH 7 (BODY.PEEK[]')) {
              const msg = 'From: Cliente <c@x.com>\r\nTo: eu@x.com\r\nSubject: Teste\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nPode mandar o orçamento?\r\n';
              final bytes = utf8.encode(msg);
              sock.write('* 1 FETCH (UID 7 BODY[]<0> {${bytes.length}}\r\n');
              sock.add(bytes);
              sock.write(')\r\n$tag OK\r\n');
            } else if (cmd.startsWith('LIST')) {
              sock.write('* LIST (\\HasNoChildren) "/" "INBOX"\r\n* LIST (\\HasNoChildren \\Drafts) "/" "[Gmail]/Rascunhos"\r\n$tag OK\r\n');
            } else if (cmd.startsWith('APPEND')) {
              waitLiteral = int.parse(RegExp(r'\{(\d+)\}$').firstMatch(cmd)![1]!);
              literalTag = tag;
              sock.write('+ pronto\r\n');
            } else if (cmd.startsWith('LOGOUT')) {
              sock.write('* BYE\r\n$tag OK\r\n');
              sock.close();
            } else {
              sock.write('$tag BAD não sei\r\n');
            }
          }
        });
      });
      ImapClient.acceptAnyCertificate = true;
      try {
        final acc = EmailAccount(id: 'a', name: 'Teste', host: '127.0.0.1', port: server.port, user: 'eu@x.com', password: 'certa');
        final svc = EmailService(acc);
        final list = await svc.recent(limit: 10);
        expect(list.map((m) => m.uid), [9, 7]);
        expect(list.last.subject, 'Orçamento');
        expect(list.last.unread, isTrue);
        expect(list.first.unread, isFalse);
        expect(commands, contains('EXAMINE')); // abre só para leitura
        expect(await svc.read(7), contains('Pode mandar o orçamento?'));
        final folder = await svc.saveDraft(to: 'c@x.com', subject: 'Re: Orçamento', body: 'Segue em anexo.', inReplyTo: '<m7@x>');
        expect(folder, '[Gmail]/Rascunhos');
        expect(appended.single, contains('In-Reply-To: <m7@x>'));
        expect(appended.single, contains('Subject: =?UTF-8?B?'));
        expect(utf8.decode(base64.decode(appended.single.split('\r\n\r\n').last.replaceAll('\r\n', ''))),
            'Segue em anexo.');
        expect(commands, isNot(contains('STORE'))); // nunca marca nem apaga
        final wrong = EmailService(EmailAccount(
            id: 'b', name: '', host: '127.0.0.1', port: server.port, user: 'eu@x.com', password: 'errada'));
        await expectLater(wrong.test(), throwsA(isA<EmailFailure>().having((e) => e.message, 'msg', contains('senha de app'))));
      } finally {
        ImapClient.acceptAnyCertificate = false;
        await server.close();
        dir.deleteSync(recursive: true);
      }
    });
  });

  // -------------------------------------------------------------------------
  group('Clientes', () {
    test('salva, completa sem apagar dados e soma o que está a receber', () {
      final app = _offline();
      final book = app.features.clients;
      book.save(ClientInfo(id: '1', name: 'Padaria Sol', email: 'sol@x.com'));
      book.save(ClientInfo(id: '2', name: 'padaria sol', phone: '912 000 000'));
      expect(book.clients, hasLength(1));
      expect(book.clients.single.email, 'sol@x.com');
      expect(book.clients.single.phone, '912 000 000');
      expect(book.find('padaria')!.name, 'Padaria Sol');
      final d = DocRecord.fromJson({
        'code': 'ORC-2026-0001',
        'kind': 'budget',
        'number': 1,
        'client': 'Padaria Sol',
        'items': [
          {'d': 'Site', 'q': 1, 'v': 1450},
          {'d': 'Manutenção', 'q': 3, 'v': 89}
        ],
        'currency': '€',
        'date': '2026-11-30T10:00:00',
        'path': 'x.pdf',
        'status': 'accepted',
      });
      book.docs.add(d);
      expect(d.total, 1717);
      expect(book.openTotal('€'), 1717);
      expect(book.docsOf('PADARIA SOL'), hasLength(1));
    });
  });

  // -------------------------------------------------------------------------
  test('Resumo do dia com tarefas, servidores e rotinas', () async {
    final app = _offline();
    final f = app.features..userName = 'Vitor';
    app.addTask('Ligar para a Padaria Sol');
    app.addTask('Renovar domínio');
    f.saveRoutine(Routine(id: 'r', name: 'Backup da noite', action: RoutineAction.briefing, hour: 23, minute: 0));
    final t = await f.briefingText(now: DateTime(2026, 11, 30, 8, 30));
    expect(t, startsWith('Bom dia, Vitor! Hoje é segunda-feira, 30 de novembro.'));
    expect(t, contains('2 tarefas pendentes: Ligar para a Padaria Sol; Renovar domínio.'));
    expect(t, contains('Backup da noite às 23:00'));
    expect(f.briefingDue(DateTime(2026, 11, 30, 8, 30)), isTrue);
    f.markBriefingDone();
    expect(f.briefingDue(DateTime.now(), atStartup: true), isFalse);
  });

  // -------------------------------------------------------------------------
  test('PDF: o leitor próprio entende fontes com acento e o pdftotext também', () async {
    final font = File(r'C:\Windows\Fonts\arial.ttf');
    final doc = pw.Document();
    doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (_) => pw.Column(children: [
              pw.Text('Tabela de preços da Tech Lab',
                  style: font.existsSync()
                      ? pw.TextStyle(font: pw.Font.ttf(ByteData.sublistView(font.readAsBytesSync())))
                      : null),
              pw.Text('Manutencao mensal: 89 euros'),
            ])));
    final bytes = await doc.save();
    final own = PdfText.extractBytes(Uint8List.fromList(bytes));
    expect(own, contains('Manutencao mensal: 89 euros'));
    if (font.existsSync()) expect(own, contains('Tabela de preços da Tech Lab'));
    final f = File('${Directory.systemTemp.path}/stephanie_pdf_test.pdf')..writeAsBytesSync(bytes);
    final viaTool = await PdfText.extract(f);
    expect(viaTool, contains('89 euros'));
    f.deleteSync();
  });

  // -------------------------------------------------------------------------
  test('Busca por significado junta palavras e sentido', () async {
    final kb = KnowledgeBase()..embedder = _FakeEmbedder();
    kb
      ..addText('precos.md', 'Site institucional: a partir de 1.450 euros.')
      ..addText('suporte.md', 'Atendimento de segunda a sexta, das 9h às 18h.');
    await kb.embedAll();
    expect(kb.embedded, 2);
    // "valor" não aparece no texto: só o significado acha.
    final hits = await kb.searchSmart('qual o valor de um site?');
    expect(hits.first.chunk.file, 'precos.md');
    expect(hits.first.relevant, isTrue);
    expect(hits.first.similarity, greaterThan(0.6));
  });

  // -------------------------------------------------------------------------
  group('Interromper falando', () {
    test('voz alta por ~300 ms interrompe; eco constante não', () {
      final chat = ChatSession();
      final loop = VoiceLoop(chat: chat, resolveEngine: () => null, send: (_) async {});
      var interrupted = 0;
      loop.onBargeIn = () => interrupted++;
      chat.speaking.value = true;
      for (var i = 0; i < 40; i++) {
        loop.watchBargeIn(0.12); // eco da própria voz
      }
      expect(interrupted, 0);
      for (var i = 0; i < 3; i++) {
        loop.watchBargeIn(0.7);
      }
      expect(interrupted, 0); // muito curto (tosse, batida)
      loop.watchBargeIn(0.1);
      for (var i = 0; i < 5; i++) {
        loop.watchBargeIn(0.7);
      }
      expect(interrupted, 1);
      chat.speaking.value = false;
      for (var i = 0; i < 10; i++) {
        loop.watchBargeIn(0.9);
      }
      expect(interrupted, 1);
      loop.bargeIn = false;
      chat.speaking.value = true;
      for (var i = 0; i < 10; i++) {
        loop.watchBargeIn(0.9);
      }
      expect(interrupted, 1);
    });
  });

  // -------------------------------------------------------------------------
  // Protocolos dos provedores, com servidores locais que respondem como eles:
  // streaming, chamada de ferramenta e imagem anexada.
  group('Provedores (protocolo de ponta a ponta)', () {
    final tool = ToolSpec(
        name: 'data_hora_atual',
        description: 'hora',
        parameters: const {'type': 'object', 'properties': {}},
        run: (_) async => '2026-11-30 10:00');

    Future<(String, List<String>)> runAgent(AiProvider provider, _Mock m, {List<AgentImage> images = const []}) async {
      final client = AgentClient(AiModelConfig(id: 'x', name: 'x', provider: provider, baseUrl: m.url, model: 'modelo-teste', apiKey: 'k'));
      final msgs = <AgentMsg>[AgentMsg.user('Que horas são?', images: images)];
      final deltas = <String>[];
      for (var step = 0; step < 3; step++) {
        final r = await client.turn(msgs, system: 'sys', tools: [tool], onText: deltas.add);
        if (r.calls.isEmpty) return (r.text, deltas);
        msgs.add(AgentMsg.assistant(r.text, calls: r.calls, raw: r.raw));
        for (final c in r.calls) {
          msgs.add(AgentMsg.tool(c.id, c.name, await tool.run(c.args)));
        }
      }
      return ('', deltas);
    }

    test('Claude (Anthropic): SSE, tool_use, thinking repetido e imagem', () async {
      final m = await _Mock.start((req, body, call) {
        if (call == 0) {
          _sse(req, [
            {'type': 'message_start', 'message': {'model': 'claude-opus-5-5'}},
            {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'thinking', 'thinking': ''}},
            {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'thinking_delta', 'thinking': 'pensando'}},
            {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'signature_delta', 'signature': 'sig'}},
            {'type': 'content_block_stop', 'index': 0},
            {'type': 'content_block_start', 'index': 1, 'content_block': {'type': 'tool_use', 'id': 'tu1', 'name': 'data_hora_atual', 'input': {}}},
            {'type': 'content_block_delta', 'index': 1, 'delta': {'type': 'input_json_delta', 'partial_json': '{}'}},
            {'type': 'content_block_stop', 'index': 1},
            {'type': 'message_delta', 'delta': {'stop_reason': 'tool_use'}},
          ]);
        } else {
          _sse(req, [
            {'type': 'message_start', 'message': {'model': 'claude-opus-5-5'}},
            {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': ''}},
            {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': 'São 10h'}},
            {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': '.'}},
            {'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}},
          ]);
        }
      });
      final (text, deltas) = await runAgent(AiProvider.anthropic, m, images: [const AgentImage('image/jpeg', 'QUJD')]);
      await m.server.close(force: true);
      expect(text, 'São 10h.');
      expect(deltas, ['São 10h', '.']);
      final first = m.bodies.first;
      expect(first['tools'][0]['input_schema'], isNotNull);
      final content = first['messages'][0]['content'] as List;
      expect(content.first['type'], 'image');
      expect(content.first['source']['data'], 'QUJD');
      final second = m.bodies[1]['messages'] as List;
      expect(second[1]['content'][0]['type'], 'thinking'); // repetido como veio
      expect(second[1]['content'][0]['signature'], 'sig');
      expect(second[2]['content'][0]['type'], 'tool_result');
      expect(second[2]['content'][0]['tool_use_id'], 'tu1');
    });

    test('GPT (OpenAI Chat Completions): deltas de ferramenta em pedaços e imagem', () async {
      final m = await _Mock.start((req, body, call) {
        if (call == 0) {
          _sse(req, [
            {'choices': [{'delta': {'tool_calls': [{'index': 0, 'id': 'c1', 'type': 'function', 'function': {'name': 'data_hora_atual', 'arguments': ''}}]}}]},
            {'choices': [{'delta': {'tool_calls': [{'index': 0, 'function': {'arguments': '{}'}}]}}]},
            {'choices': [{'delta': {}, 'finish_reason': 'tool_calls'}]},
          ], openai: true);
        } else {
          _sse(req, [
            {'model': 'gpt-teste', 'choices': [{'delta': {'content': 'São '}}]},
            {'choices': [{'delta': {'content': '10h.'}, 'finish_reason': 'stop'}]},
          ], openai: true);
        }
      });
      final (text, _) = await runAgent(AiProvider.openai, m, images: [const AgentImage('image/png', 'QUJD')]);
      await m.server.close(force: true);
      expect(text, 'São 10h.');
      final user = (m.bodies.first['messages'] as List)[1];
      expect((user['content'] as List)[1]['image_url']['url'], 'data:image/png;base64,QUJD');
      final second = m.bodies[1]['messages'] as List;
      expect(second.last['role'], 'tool');
      expect(second.last['tool_call_id'], 'c1');
    });

    test('Gemini: functionCall, functionResponse e inline_data', () async {
      final m = await _Mock.start((req, body, call) {
        expect(req.uri.path, '/models/modelo-teste:streamGenerateContent');
        if (call == 0) {
          _sse(req, [
            {'candidates': [{'content': {'parts': [{'functionCall': {'name': 'data_hora_atual', 'args': {}}, 'thoughtSignature': 'ts'}]}}]},
          ]);
        } else {
          _sse(req, [
            {'candidates': [{'content': {'parts': [{'text': 'São 10h.'}]}}]},
          ]);
        }
      });
      final (text, _) = await runAgent(AiProvider.gemini, m, images: [const AgentImage('image/jpeg', 'QUJD')]);
      await m.server.close(force: true);
      expect(text, 'São 10h.');
      final parts = (m.bodies.first['contents'] as List).first['parts'] as List;
      expect(parts.first['inline_data']['data'], 'QUJD');
      final second = m.bodies[1]['contents'] as List;
      expect(second[1]['parts'][0]['thoughtSignature'], 'ts'); // assinatura repetida
      expect(second[2]['parts'][0]['functionResponse']['name'], 'data_hora_atual');
    });

    test('Ollama: NDJSON, tool_calls e images', () async {
      final m = await _Mock.start((req, body, call) {
        req.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
        if (call == 0) {
          req.response.write('${jsonEncode({'message': {'role': 'assistant', 'content': '', 'tool_calls': [{'function': {'name': 'data_hora_atual', 'arguments': {}}}]}, 'done': false})}\n');
          req.response.write('${jsonEncode({'done': true})}\n');
        } else {
          req.response.write('${jsonEncode({'message': {'content': 'São 10h.'}, 'done': true})}\n');
        }
      });
      final (text, _) = await runAgent(AiProvider.ollama, m, images: [const AgentImage('image/jpeg', 'QUJD')]);
      await m.server.close(force: true);
      expect(text, 'São 10h.');
      expect((m.bodies.first['messages'] as List)[1]['images'], ['QUJD']);
      expect((m.bodies[1]['messages'] as List).last['role'], 'tool');
    });
  });
}

/// Vetores de brinquedo: palavras do mesmo sentido viram a mesma dimensão.
class _FakeEmbedder extends Embedder {
  @override
  String get id => 'fake';

  static const _groups = [
    ['preço', 'precos', 'valor', 'custa', 'euros', '1.450'],
    ['site', 'institucional'],
    ['atendimento', 'horário', 'segunda', 'sexta'],
  ];

  @override
  Future<List<List<double>>> embed(List<String> texts, {bool query = false}) async => [
        for (final t in texts)
          [
            for (final g in _groups) g.where((w) => t.toLowerCase().contains(w)).length.toDouble(),
            0.1,
          ]
      ];
}
