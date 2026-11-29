import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../app_state.dart';

/// Um site que a Tech Lab mantém e quer acompanhar.
class SiteConfig {
  SiteConfig({required this.id, required this.name, required this.url});

  final String id;
  final String name;
  final String url;

  Uri? get uri {
    var u = url.trim();
    if (u.isEmpty) return null;
    if (!u.contains('://')) u = 'https://$u';
    return Uri.tryParse(u);
  }

  String get host => uri?.host ?? url;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'url': url};

  factory SiteConfig.fromJson(Map<String, dynamic> j) => SiteConfig(
        id: j['id'] as String? ?? newId(),
        name: j['name'] as String? ?? '',
        url: j['url'] as String? ?? '',
      );
}

/// Estado de um site na última verificação.
class SiteStatus {
  SiteStatus({
    required this.checked,
    required this.online,
    this.statusCode,
    this.latencyMs,
    this.error,
    this.sslExpires,
    this.sslIssuer,
    this.sslProblem,
    this.domainExpires,
  });

  final DateTime checked;
  final bool online;
  final int? statusCode;
  final int? latencyMs;
  final String? error;
  final DateTime? sslExpires;
  final String? sslIssuer;

  /// Certificado inválido para o endereço, expirado ou não confiável.
  final String? sslProblem;
  final DateTime? domainExpires;

  int? get sslDays => sslExpires?.difference(DateTime.now()).inDays;
  int? get domainDays => domainExpires?.difference(DateTime.now()).inDays;

  String describe(SiteConfig s) {
    String date(DateTime d) =>
        '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    final parts = <String>[
      online
          ? 'no ar (HTTP $statusCode, ${latencyMs ?? '?'} ms)'
          : 'FORA DO AR (${error ?? 'sem resposta'})',
      if (sslProblem != null) 'certificado com problema: $sslProblem',
      if (sslExpires != null)
        'certificado SSL vence em ${date(sslExpires!)} ($sslDays dias)',
      if (domainExpires != null)
        'domínio vence em ${date(domainExpires!)} ($domainDays dias)',
    ];
    return '${s.name.isEmpty ? s.host : s.name} (${s.host}): ${parts.join('; ')}.';
  }
}

/// Verifica os sites: no ar, tempo de resposta, certificado e domínio.
class SiteMonitor extends ChangeNotifier {
  SiteMonitor(this.sites);

  final List<SiteConfig> Function() sites;
  final _status = <String, SiteStatus>{};
  final _domainCache = <String, (DateTime, DateTime?)>{};
  Timer? _timer;
  bool checking = false;

  SiteStatus? statusOf(String id) => _status[id];

  /// Para testes: coloca um resultado sem acessar a rede.
  @visibleForTesting
  void setStatus(String id, SiteStatus s) {
    _status[id] = s;
    notifyListeners();
  }

  /// Verifica agora e depois a cada [every].
  void start({Duration every = const Duration(minutes: 5)}) {
    _timer?.cancel();
    checkAll();
    _timer = Timer.periodic(every, (_) => checkAll());
  }

  Future<void> checkAll() async {
    if (checking) return;
    checking = true;
    notifyListeners();
    try {
      await Future.wait([for (final s in sites()) check(s)]);
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  Future<SiteStatus> check(SiteConfig s) async {
    final st = await probeSite(s, domainLookup: _domainExpiry);
    _status[s.id] = st;
    notifyListeners();
    return st;
  }

  void forget(String id) {
    _status.remove(id);
    notifyListeners();
  }

  /// O domínio muda pouco: consulta uma vez por dia.
  Future<DateTime?> _domainExpiry(String host) async {
    final domain = registrableDomain(host);
    final cached = _domainCache[domain];
    if (cached != null && DateTime.now().difference(cached.$1).inHours < 24) {
      return cached.$2;
    }
    final d = await rdapExpiry(domain);
    _domainCache[domain] = (DateTime.now(), d);
    return d;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Testa um site: HTTP (seguindo redirecionamentos), certificado e domínio.
Future<SiteStatus> probeSite(SiteConfig s,
    {Future<DateTime?> Function(String host)? domainLookup,
    Duration timeout = const Duration(seconds: 15)}) async {
  final uri = s.uri;
  if (uri == null || uri.host.isEmpty) {
    return SiteStatus(
        checked: DateTime.now(), online: false, error: 'endereço inválido');
  }
  int? code, ms;
  String? error;
  final sw = Stopwatch()..start();
  final client = HttpClient()
    ..userAgent = 'Stephanie/$kAppVersion (monitor de sites)'
    ..connectionTimeout = timeout;
  try {
    final req = await client.getUrl(uri).timeout(timeout);
    req.followRedirects = true;
    req.maxRedirects = 6;
    final resp = await req.close().timeout(timeout);
    code = resp.statusCode;
    ms = sw.elapsedMilliseconds;
    await resp.drain<void>().timeout(timeout, onTimeout: () {});
    if (code >= 500) error = 'erro do servidor ($code)';
    if (code == 404) error = 'página não encontrada (404)';
  } on HandshakeException catch (e) {
    error = 'certificado recusado (${e.message})';
  } on SocketException catch (e) {
    error = e.osError?.message.isNotEmpty == true
        ? 'sem conexão (${e.osError!.message.trim()})'
        : 'sem conexão';
  } on TimeoutException {
    error = 'não respondeu em ${timeout.inSeconds} s';
  } catch (e) {
    error = '$e';
  } finally {
    client.close(force: true);
  }

  DateTime? sslEnd;
  String? issuer, sslProblem;
  if (uri.scheme == 'https') {
    try {
      var bad = false;
      final sock = await SecureSocket.connect(uri.host, uri.hasPort ? uri.port : 443,
              timeout: timeout, onBadCertificate: (c) {
        bad = true;
        return true;
      });
      final cert = sock.peerCertificate;
      sslEnd = cert?.endValidity;
      issuer = cert?.issuer;
      if (bad) sslProblem = 'não confiável ou não vale para ${uri.host}';
      if (sslEnd != null && sslEnd.isBefore(DateTime.now())) {
        sslProblem = 'expirado';
      }
      sock.destroy();
    } catch (_) {
      // O erro de conexão já aparece no teste HTTP.
    }
  }

  // O navegador recusou o certificado e não deu para ler os detalhes.
  if (sslProblem == null && error != null && error.startsWith('certificado recusado')) {
    sslProblem = 'recusado (vencido, falso ou de outro endereço)';
  }

  DateTime? domainEnd;
  try {
    domainEnd = await (domainLookup ?? (h) => rdapExpiry(registrableDomain(h)))(uri.host);
  } catch (_) {}

  return SiteStatus(
    checked: DateTime.now(),
    online: error == null && code != null && code < 400,
    statusCode: code,
    latencyMs: ms,
    error: error ?? (code != null && code >= 400 ? 'HTTP $code' : null),
    sslExpires: sslEnd,
    sslIssuer: issuer,
    sslProblem: sslProblem,
    domainExpires: domainEnd,
  );
}

/// "www.loja.tech-lab.com.br" → "tech-lab.com.br".
String registrableDomain(String host) {
  final parts = host.toLowerCase().split('.').where((p) => p.isNotEmpty).toList();
  if (parts.length <= 2) return parts.join('.');
  const second = {'com', 'net', 'org', 'gov', 'edu', 'co', 'ac', 'nom', 'art', 'blog', 'eco', 'app'};
  final take = second.contains(parts[parts.length - 2]) && parts.last.length == 2 ? 3 : 2;
  return parts.sublist(parts.length - take).join('.');
}

/// Data de expiração do domínio pelo RDAP (o sucessor do WHOIS).
/// Nem todos os registros publicam RDAP; nesse caso devolve null.
Future<DateTime?> rdapExpiry(String domain) async {
  final client = HttpClient()
    ..userAgent = 'Stephanie/$kAppVersion'
    ..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(Uri.parse('https://rdap.org/domain/$domain'));
    req.headers.set(HttpHeaders.acceptHeader, 'application/rdap+json');
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      await resp.drain<void>();
      return null;
    }
    final j = jsonDecode(await resp.transform(utf8.decoder).join())
        as Map<String, dynamic>;
    for (final e in (j['events'] as List? ?? const [])) {
      final action = '${(e as Map)['eventAction']}'.toLowerCase();
      if (action.contains('expiration')) {
        return DateTime.tryParse('${e['eventDate']}');
      }
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}
