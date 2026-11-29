import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../app_state.dart';

/// Conta de e-mail lida por IMAP. A Stephanie só lê e grava rascunhos:
/// nunca envia nada.
class EmailAccount {
  EmailAccount({
    required this.id,
    required this.name,
    required this.host,
    this.port = 993,
    required this.user,
    required this.password,
  });

  final String id;
  final String name;
  final String host;
  final int port;
  final String user;
  final String password;

  Map<String, dynamic> toJson(String Function(String) protect) => {
        'id': id,
        'name': name,
        'host': host,
        'port': port,
        'user': user,
        'password': protect(password),
      };

  factory EmailAccount.fromJson(
          Map<String, dynamic> j, String Function(String) reveal) =>
      EmailAccount(
        id: j['id'] as String? ?? newId(),
        name: j['name'] as String? ?? '',
        host: j['host'] as String? ?? '',
        port: j['port'] as int? ?? 993,
        user: j['user'] as String? ?? '',
        password: reveal(j['password'] as String? ?? ''),
      );

  /// Servidor IMAP conhecido pelo domínio do e-mail.
  static String suggestHost(String email) {
    final d = email.split('@').last.toLowerCase();
    return switch (d) {
      'gmail.com' || 'googlemail.com' => 'imap.gmail.com',
      'outlook.com' || 'hotmail.com' || 'live.com' => 'outlook.office365.com',
      'yahoo.com' || 'yahoo.com.br' => 'imap.mail.yahoo.com',
      'icloud.com' || 'me.com' => 'imap.mail.me.com',
      'sapo.pt' => 'imap.sapo.pt',
      _ => d.isEmpty ? '' : 'imap.$d',
    };
  }
}

/// Resumo de um e-mail na lista.
class EmailSummary {
  EmailSummary(
      {required this.uid,
      required this.from,
      required this.subject,
      required this.date,
      required this.unread,
      this.messageId = ''});

  final int uid;
  final String from;
  final String subject;
  final DateTime? date;
  final bool unread;
  final String messageId;
}

class EmailFailure implements Exception {
  const EmailFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Cliente IMAP mínimo (TLS), só com o que a Stephanie precisa.
class ImapClient {
  ImapClient._(this._socket) {
    _sub = _socket.listen((d) {
      _buf.add(d);
      _wake();
    }, onError: (Object e) {
      _closed = true;
      _wake();
    }, onDone: () {
      _closed = true;
      _wake();
    });
  }

  final SecureSocket _socket;
  late final StreamSubscription<Uint8List> _sub;
  final _buf = BytesBuilder(copy: false);
  Uint8List _pending = Uint8List(0);
  Completer<void>? _waiter;
  bool _closed = false;
  int _tag = 0;

  /// Só para testes (servidor local com certificado próprio).
  static bool acceptAnyCertificate = false;

  static Future<ImapClient> connect(String host, int port,
      {Duration timeout = const Duration(seconds: 20)}) async {
    try {
      final s = await SecureSocket.connect(host, port,
          timeout: timeout,
          onBadCertificate: acceptAnyCertificate ? (_) => true : null);
      final c = ImapClient._(s);
      final greet = await c._readLine().timeout(timeout);
      if (!greet.startsWith('* OK') && !greet.startsWith('* PREAUTH')) {
        throw EmailFailure('O servidor de e-mail recusou a conexão: $greet');
      }
      return c;
    } on SocketException catch (e) {
      throw EmailFailure(
          'Não consegui conectar a $host:$port (${e.osError?.message.trim() ?? e.message}).');
    } on HandshakeException {
      throw EmailFailure('O certificado de $host não é válido.');
    } on TimeoutException {
      throw EmailFailure('$host não respondeu.');
    }
  }

  void _wake() {
    final w = _waiter;
    _waiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<void> _more() async {
    if (_closed) throw const EmailFailure('A conexão com o e-mail caiu.');
    _waiter = Completer<void>();
    await _waiter!.future.timeout(const Duration(seconds: 40),
        onTimeout: () => throw const EmailFailure('O e-mail parou de responder.'));
  }

  void _absorb() {
    if (_buf.isEmpty) return;
    final add = _buf.takeBytes();
    final merged = Uint8List(_pending.length + add.length)
      ..setAll(0, _pending)
      ..setAll(_pending.length, add);
    _pending = merged;
  }

  Future<String> _readLine() async {
    while (true) {
      _absorb();
      for (var i = 0; i + 1 < _pending.length; i++) {
        if (_pending[i] == 13 && _pending[i + 1] == 10) {
          final line = latin1.decode(_pending.sublist(0, i));
          _pending = _pending.sublist(i + 2);
          return line;
        }
      }
      await _more();
    }
  }

  Future<Uint8List> _readBytes(int n) async {
    while (true) {
      _absorb();
      if (_pending.length >= n) {
        final out = _pending.sublist(0, n);
        _pending = _pending.sublist(n);
        return out;
      }
      await _more();
    }
  }

  /// Envia um comando e junta a resposta. Literais {n} viram bytes.
  /// Devolve as linhas "*" (com os literais anexados) e a linha final.
  Future<List<ImapLine>> command(String cmd, {Uint8List? literal}) async {
    final tag = 'S${++_tag}';
    _socket.add(utf8.encode('$tag $cmd\r\n'));
    final lines = <ImapLine>[];
    while (true) {
      var line = await _readLine();
      if (line.startsWith('+') && literal != null) {
        _socket.add(literal);
        _socket.add(utf8.encode('\r\n'));
        literal = null;
        continue;
      }
      final parts = <Uint8List>[];
      // Linha com literal no fim: {123}
      while (true) {
        final m = RegExp(r'\{(\d+)\}$').firstMatch(line);
        if (m == null) break;
        parts.add(await _readBytes(int.parse(m[1]!)));
        final rest = await _readLine();
        line = '${line.substring(0, m.start)}\u0000${parts.length - 1}\u0000$rest';
      }
      if (line.startsWith('$tag ')) {
        final status = line.substring(tag.length + 1);
        if (!status.startsWith('OK')) {
          throw EmailFailure(_explain(status));
        }
        return lines;
      }
      lines.add(ImapLine(line, parts));
    }
  }

  static String _explain(String status) {
    final s = status.toLowerCase();
    if (s.contains('authenticationfailed') ||
        s.contains('invalid credentials') ||
        s.contains('login failed') ||
        s.contains('authenticate failed')) {
      return 'Usuário ou senha recusados. No Gmail e no iCloud, use uma "senha de app" '
          '(não a senha normal da conta).';
    }
    if (s.contains('basicauthblocked') || s.contains('oauth')) {
      return 'Este provedor bloqueia login por senha (só aceita OAuth).';
    }
    return 'O servidor de e-mail recusou: ${status.replaceFirst(RegExp(r'^(NO|BAD)\s*'), '')}';
  }

  static String quote(String s) =>
      '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  Future<void> login(String user, String password) =>
      command('LOGIN ${quote(user)} ${quote(password)}');

  Future<void> logout() async {
    try {
      await command('LOGOUT').timeout(const Duration(seconds: 5));
    } catch (_) {}
    await close();
  }

  Future<void> close() async {
    await _sub.cancel();
    _socket.destroy();
  }
}

class ImapLine {
  ImapLine(this.text, this.literals);
  final String text;
  final List<Uint8List> literals;
}

/// Operações de alto nível sobre uma conta.
class EmailService {
  EmailService(this.account);

  final EmailAccount account;

  Future<T> _session<T>(Future<T> Function(ImapClient c) body) async {
    final c = await ImapClient.connect(account.host, account.port);
    try {
      await c.login(account.user, account.password);
      return await body(c);
    } finally {
      await c.logout();
    }
  }

  /// Testa a conta: devolve quantos não lidos há na caixa de entrada.
  Future<int> test() => _session((c) async {
        await c.command('EXAMINE INBOX');
        return (await _search(c, 'UNSEEN')).length;
      });

  static Future<List<int>> _search(ImapClient c, String criteria) async {
    final lines = await c.command('UID SEARCH $criteria');
    final out = <int>[];
    for (final l in lines) {
      if (l.text.startsWith('* SEARCH')) {
        out.addAll(l.text
            .substring(8)
            .trim()
            .split(' ')
            .where((s) => s.isNotEmpty)
            .map(int.parse));
      }
    }
    return out..sort();
  }

  /// Os últimos [limit] e-mails da caixa de entrada (abre só para leitura:
  /// nada é marcado como lido).
  Future<List<EmailSummary>> recent(
          {int limit = 10, bool unreadOnly = false, int days = 14}) =>
      _session((c) async {
        await c.command('EXAMINE INBOX');
        final since = DateTime.now().subtract(Duration(days: days));
        const m = [
          'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
          'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
        ];
        final crit = '${unreadOnly ? 'UNSEEN ' : ''}SINCE ${since.day}-${m[since.month - 1]}-${since.year}';
        var uids = await _search(c, crit);
        if (uids.isEmpty) return const <EmailSummary>[];
        if (uids.length > limit) uids = uids.sublist(uids.length - limit);
        final lines = await c.command(
            'UID FETCH ${uids.join(',')} (UID FLAGS BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE MESSAGE-ID)])');
        final out = <EmailSummary>[];
        for (final l in lines) {
          final uid = int.tryParse(
              RegExp(r'UID (\d+)').firstMatch(l.text)?[1] ?? '');
          if (uid == null || l.literals.isEmpty) continue;
          final h = parseHeaders(latin1.decode(l.literals.first));
          out.add(EmailSummary(
            uid: uid,
            from: decodeHeader(h['from'] ?? ''),
            subject: decodeHeader(h['subject'] ?? '(sem assunto)'),
            date: parseMailDate(h['date'] ?? ''),
            unread: !l.text.contains(r'\Seen'),
            messageId: (h['message-id'] ?? '').trim(),
          ));
        }
        out.sort((a, b) => b.uid.compareTo(a.uid));
        return out;
      });

  /// Texto de um e-mail (até ~200 KB da mensagem).
  Future<String> read(int uid) => _session((c) async {
        await c.command('EXAMINE INBOX');
        final lines =
            await c.command('UID FETCH $uid (BODY.PEEK[]<0.200000>)');
        for (final l in lines) {
          if (l.literals.isNotEmpty) {
            final msg = parseMime(l.literals.first);
            final h = msg.headers;
            return 'De: ${decodeHeader(h['from'] ?? '')}\n'
                'Para: ${decodeHeader(h['to'] ?? '')}\n'
                'Data: ${h['date'] ?? ''}\n'
                'Assunto: ${decodeHeader(h['subject'] ?? '')}\n\n'
                '${msg.text.trim()}';
          }
        }
        throw EmailFailure('Não achei o e-mail $uid.');
      });

  /// Grava um rascunho na pasta de rascunhos. Não envia.
  Future<String> saveDraft(
          {required String to,
          required String subject,
          required String body,
          String inReplyTo = ''}) =>
      _session((c) async {
        final folder = await _draftsFolder(c);
        final now = DateTime.now().toUtc();
        final msg = StringBuffer()
          ..write('From: ${account.user}\r\n')
          ..write('To: $to\r\n')
          ..write('Subject: ${encodeHeader(subject)}\r\n')
          ..write('Date: ${formatMailDate(now)}\r\n')
          ..write(inReplyTo.isEmpty
              ? ''
              : 'In-Reply-To: $inReplyTo\r\nReferences: $inReplyTo\r\n')
          ..write('MIME-Version: 1.0\r\n')
          ..write('Content-Type: text/plain; charset=utf-8\r\n')
          ..write('Content-Transfer-Encoding: base64\r\n\r\n');
        final b64 = base64.encode(utf8.encode(body.replaceAll('\n', '\r\n')));
        for (var i = 0; i < b64.length; i += 76) {
          msg.write('${b64.substring(i, i + 76 > b64.length ? b64.length : i + 76)}\r\n');
        }
        final bytes = Uint8List.fromList(latin1.encode(msg.toString()));
        await c.command(
            'APPEND ${ImapClient.quote(folder)} (\\Draft \\Seen) {${bytes.length}}',
            literal: bytes);
        return folder;
      });

  static Future<String> _draftsFolder(ImapClient c) async {
    final lines = await c.command('LIST "" "*"');
    final names = <String>[];
    for (final l in lines) {
      final m = RegExp(r'^\* LIST \(([^)]*)\) (?:"[^"]*"|NIL) (.+)$').firstMatch(l.text);
      if (m == null) continue;
      var name = m[2]!.trim();
      if (name.startsWith('"') && name.endsWith('"')) {
        name = name.substring(1, name.length - 1).replaceAll(r'\"', '"');
      }
      if (m[1]!.toLowerCase().contains(r'\drafts')) return name;
      names.add(name);
    }
    for (final want in ['Drafts', 'INBOX.Drafts', 'Rascunhos', 'INBOX.Rascunhos']) {
      for (final n in names) {
        if (n.toLowerCase() == want.toLowerCase()) return n;
      }
    }
    return 'Drafts';
  }
}

// ---------------------------------------------------------------------------
// MIME

class MimePart {
  MimePart(this.headers, this.text);
  final Map<String, String> headers;
  final String text;
}

/// Cabeçalhos (com linhas continuadas) em minúsculas.
Map<String, String> parseHeaders(String raw) {
  final out = <String, String>{};
  String? last;
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    if (line.isEmpty) break;
    if ((line.startsWith(' ') || line.startsWith('\t')) && last != null) {
      out[last] = '${out[last]} ${line.trim()}';
      continue;
    }
    final i = line.indexOf(':');
    if (i <= 0) continue;
    last = line.substring(0, i).trim().toLowerCase();
    out[last] = line.substring(i + 1).trim();
  }
  return out;
}

/// Lê uma mensagem e devolve o melhor texto (text/plain, ou o HTML limpo).
MimePart parseMime(Uint8List raw) {
  final s = latin1.decode(raw);
  final split = RegExp(r'\r?\n\r?\n').firstMatch(s);
  final head = split == null ? s : s.substring(0, split.start);
  final body = split == null ? '' : s.substring(split.end);
  final h = parseHeaders(head);
  return MimePart(h, _bodyText(h, body));
}

String _bodyText(Map<String, String> h, String body) {
  final ct = (h['content-type'] ?? 'text/plain').toLowerCase();
  if (ct.startsWith('multipart/')) {
    final b = RegExp(r'boundary="?([^";]+)"?', caseSensitive: false)
        .firstMatch(h['content-type'] ?? '')?[1];
    if (b == null) return body;
    final parts = body.split('--$b');
    String? plain, html;
    for (final p in parts.skip(1)) {
      if (p.startsWith('--')) break;
      final m = RegExp(r'\r?\n\r?\n').firstMatch(p);
      if (m == null) continue;
      final ph = parseHeaders(p.substring(0, m.start).trimLeft());
      final pct = (ph['content-type'] ?? 'text/plain').toLowerCase();
      if ((ph['content-disposition'] ?? '').toLowerCase().startsWith('attachment')) {
        continue;
      }
      final text = _bodyText(ph, p.substring(m.end));
      if (pct.startsWith('text/plain') || pct.startsWith('multipart/')) {
        plain ??= text;
      } else if (pct.startsWith('text/html')) {
        html ??= text;
      }
    }
    return plain ?? html ?? '';
  }
  final enc = (h['content-transfer-encoding'] ?? '').toLowerCase().trim();
  final charset = RegExp(r'charset="?([\w-]+)"?', caseSensitive: false)
          .firstMatch(h['content-type'] ?? '')?[1] ??
      'utf-8';
  List<int> bytes;
  if (enc == 'base64') {
    try {
      bytes = base64.decode(body.replaceAll(RegExp(r'\s'), ''));
    } catch (_) {
      bytes = latin1.encode(body);
    }
  } else if (enc == 'quoted-printable') {
    bytes = decodeQuotedPrintable(body);
  } else {
    bytes = latin1.encode(body);
  }
  var text = decodeCharset(bytes, charset);
  if (ct.startsWith('text/html')) text = htmlToText(text);
  return text;
}

List<int> decodeQuotedPrintable(String s, {bool header = false}) {
  final out = <int>[];
  final src = s.replaceAll(RegExp(r'=\r?\n'), '');
  for (var i = 0; i < src.length; i++) {
    final c = src[i];
    if (c == '=' && i + 2 < src.length) {
      final v = int.tryParse(src.substring(i + 1, i + 3), radix: 16);
      if (v != null) {
        out.add(v);
        i += 2;
        continue;
      }
    }
    if (header && c == '_') {
      out.add(32);
    } else {
      out.add(src.codeUnitAt(i) & 0xFF);
    }
  }
  return out;
}

String decodeCharset(List<int> bytes, String charset) {
  final cs = charset.toLowerCase();
  if (cs == 'utf-8' || cs == 'utf8') {
    return utf8.decode(bytes, allowMalformed: true);
  }
  if (cs == 'us-ascii' || cs.startsWith('iso-8859') || cs.contains('1252') || cs == 'latin1') {
    return latin1.decode(bytes, allowInvalid: true);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// "=?UTF-8?B?…?=" e "=?ISO-8859-1?Q?…?=" viram texto normal.
String decodeHeader(String raw) {
  final joined = raw.replaceAll(RegExp(r'\?=\s+=\?'), '?==?');
  final decoded = joined.replaceAllMapped(
      RegExp(r'=\?([^?]+)\?([bBqQ])\?([^?]*)\?=', caseSensitive: false), (m) {
    final cs = m[1]!, kind = m[2]!.toUpperCase(), data = m[3]!;
    try {
      final bytes = kind == 'B'
          ? base64.decode(base64.normalize(data))
          : decodeQuotedPrintable(data, header: true);
      return decodeCharset(bytes, cs);
    } catch (_) {
      return data;
    }
  });
  // Cabeçalhos vêm em latin1 do socket; se for UTF-8 cru, conserta.
  try {
    final asBytes = latin1.encode(decoded);
    final utf = utf8.decode(asBytes);
    return utf.trim();
  } catch (_) {
    return decoded.trim();
  }
}

String encodeHeader(String s) => RegExp(r'^[\x20-\x7e]*$').hasMatch(s)
    ? s
    : '=?UTF-8?B?${base64.encode(utf8.encode(s))}?=';

String htmlToText(String html) => html
    .replaceAll(RegExp(r'<(script|style)[\s\S]*?</\1>', caseSensitive: false), ' ')
    .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</tr>|</li>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), ' ')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll(RegExp(r'&#39;|&apos;'), "'")
    .replaceAll(RegExp(r'[ \t]+'), ' ')
    .replaceAll(RegExp(r'\n\s*\n+'), '\n\n')
    .trim();

DateTime? parseMailDate(String s) {
  final m = RegExp(r'(\d{1,2}) (\w{3}) (\d{4}) (\d{1,2}):(\d{2})(?::(\d{2}))? ?([+-]\d{4})?')
      .firstMatch(s);
  if (m == null) return null;
  const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  final mon = months.indexOf(m[2]!.toLowerCase()) + 1;
  if (mon == 0) return null;
  var d = DateTime.utc(int.parse(m[3]!), mon, int.parse(m[1]!), int.parse(m[4]!),
      int.parse(m[5]!), int.tryParse(m[6] ?? '') ?? 0);
  final tz = m[7];
  if (tz != null) {
    final sign = tz.startsWith('-') ? -1 : 1;
    final mins = int.parse(tz.substring(1, 3)) * 60 + int.parse(tz.substring(3, 5));
    d = d.subtract(Duration(minutes: sign * mins));
  }
  return d.toLocal();
}

String formatMailDate(DateTime utc) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String two(int v) => v.toString().padLeft(2, '0');
  return '${days[utc.weekday - 1]}, ${utc.day} ${months[utc.month - 1]} ${utc.year} '
      '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)} +0000';
}
