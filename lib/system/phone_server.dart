import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../app_state.dart';
import '../i18n/i18n.dart';

/// Acesso pelo celular: uma página simples, servida pelo próprio app na rede
/// de casa, para ver a conversa e falar com a assistente.
///
/// Segurança: só aceita endereços da rede local (192.168.x, 10.x, 172.16-31.x)
/// e exige o código de acesso, que fica salvo como cookie no celular.
class PhoneServer {
  PhoneServer(this.app);

  final AppController app;
  HttpServer? _server;

  bool get running => _server != null;

  static String newToken() {
    const chars = 'abcdefghjkmnpqrstuvwxyz23456789';
    final r = math.Random.secure();
    return List.generate(10, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// Endereços deste computador na rede local (para digitar no celular).
  static Future<List<String>> localAddresses() async {
    final out = <String>[];
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (isPrivate(a)) out.add(a.address);
      }
    }
    return out;
  }

  static bool isPrivate(InternetAddress a) {
    if (a.isLoopback) return true;
    final b = a.rawAddress;
    if (b.length != 4) return false;
    return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168);
  }

  Future<String?> start() async {
    if (_server != null) return null;
    if (app.phoneToken.isEmpty) {
      app.phoneToken = newToken();
      app.changed();
    }
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, app.phonePort);
    } catch (e) {
      return tr('Não consegui abrir a porta {0}: {1}', [app.phonePort, e]);
    }
    _server!.listen(_handle, onError: (_) {});
    return null;
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  bool _authorized(HttpRequest r) {
    final t = r.uri.queryParameters['t'] ??
        r.cookies.where((c) => c.name == 'st').firstOrNull?.value ??
        r.headers.value('x-token');
    return t != null && t == app.phoneToken;
  }

  Future<void> _handle(HttpRequest r) async {
    final res = r.response;
    try {
      final remote = r.connectionInfo?.remoteAddress;
      if (remote == null || !isPrivate(remote)) {
        res.statusCode = HttpStatus.forbidden;
        return;
      }
      if (!_authorized(r)) {
        res.statusCode = HttpStatus.unauthorized;
        res.headers.contentType = ContentType.html;
        res.write(_loginPage());
        return;
      }
      if (r.uri.queryParameters.containsKey('t')) {
        res.cookies.add(Cookie('st', app.phoneToken)
          ..httpOnly = true
          ..path = '/'
          ..maxAge = 60 * 60 * 24 * 365);
      }
      switch ((r.method, r.uri.path)) {
        case ('GET', '/'):
          res.headers.contentType = ContentType.html;
          res.write(_page());
        case ('GET', '/api/state'):
          res.headers.contentType = ContentType.json;
          final msgs = app.chat.messages;
          res.write(jsonEncode({
            'name': app.assistantName,
            'thinking': app.chat.thinking.value,
            'streaming': app.chat.streaming.value,
            'messages': [
              for (final m in msgs.skip(msgs.length > 40 ? msgs.length - 40 : 0))
                {'user': m.fromUser, 'text': m.text, 'error': m.error}
            ],
          }));
        case ('POST', '/api/send'):
          final body = jsonDecode(await utf8.decoder.bind(r).join()) as Map<String, dynamic>;
          final text = '${body['text'] ?? ''}'.trim();
          if (text.isNotEmpty && !app.chat.thinking.value) unawaited(app.sendMessage(text));
          res.headers.contentType = ContentType.json;
          res.write('{"ok":true}');
        default:
          res.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      res.statusCode = HttpStatus.internalServerError;
    } finally {
      await res.close();
    }
  }

  String get _accent {
    final c = app.palette.accent.toARGB32() & 0xFFFFFF;
    return '#${c.toRadixString(16).padLeft(6, '0')}';
  }

  String _esc(String s) => const HtmlEscape().convert(s);

  String _loginPage() => '''<!doctype html><html lang="${app.language.bcp47}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>${_esc(app.assistantName)}</title>
<style>body{margin:0;font-family:system-ui,sans-serif;background:#0b0c0f;color:#f2f4f0;display:grid;place-items:center;height:100vh}
form{display:flex;flex-direction:column;gap:12px;width:min(320px,86vw)}input,button{font-size:18px;padding:14px;border-radius:14px;border:1px solid #333;background:#15171c;color:inherit}
button{background:$_accent;color:#000;border:0;font-weight:600}</style></head><body>
<form method="get" action="/"><h2>${_esc(app.assistantName)}</h2><input name="t" placeholder="${_esc(tr('Código de acesso'))}" autocomplete="one-time-code" autofocus>
<button>${_esc(tr('Entrar'))}</button></form></body></html>''';

  String _page() => '''<!doctype html><html lang="${app.language.bcp47}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="theme-color" content="#0b0c0f">
<title>${_esc(app.assistantName)}</title>
<style>
*{box-sizing:border-box}html,body{margin:0;height:100%;background:#0b0c0f;color:#f2f4f0;font-family:system-ui,sans-serif}
header{padding:14px 18px;padding-top:max(14px,env(safe-area-inset-top));letter-spacing:4px;font-weight:600;text-align:center;border-bottom:1px solid #222}
#log{position:absolute;top:56px;bottom:84px;left:0;right:0;overflow-y:auto;padding:14px;display:flex;flex-direction:column;gap:10px;overscroll-behavior:contain}
.m{max-width:85%;padding:10px 14px;border-radius:18px;line-height:1.4;white-space:pre-wrap;word-wrap:break-word;font-size:16px}
.u{align-self:flex-end;background:${_accent}33;border:1px solid ${_accent}88}.a{align-self:flex-start;background:#15171c;border:1px solid #262a31}.e{border-color:#ff5a5f}
.t{opacity:.6;font-style:italic}
form{position:fixed;bottom:0;left:0;right:0;display:flex;gap:8px;padding:12px;padding-bottom:max(12px,env(safe-area-inset-bottom));background:#0b0c0f;border-top:1px solid #222}
input{flex:1;font-size:16px;padding:14px 16px;border-radius:22px;border:1px solid #333;background:#15171c;color:inherit;min-width:0}
button{width:52px;border-radius:50%;border:0;background:$_accent;color:#000;font-size:22px;font-weight:700;touch-action:manipulation}
</style></head><body>
<header>${_esc(app.assistantName.toUpperCase())}</header><div id="log"></div>
<form id="f"><input id="q" placeholder="${_esc(tr('Fale com a {0}…', [app.assistantName]))}" autocomplete="off" enterkeyhint="send"><button aria-label="${_esc(tr('Enviar'))}">↑</button></form>
<script>
const log=document.getElementById('log');let last='';
async function load(){try{const r=await fetch('/api/state',{cache:'no-store'});if(!r.ok)return;const s=await r.json();
const key=JSON.stringify([s.messages.length,s.streaming,s.thinking,s.messages.at(-1)?.text]);if(key===last)return;last=key;
const atEnd=log.scrollHeight-log.scrollTop-log.clientHeight<60;log.innerHTML='';
for(const m of s.messages){const d=document.createElement('div');d.className='m '+(m.user?'u':'a')+(m.error?' e':'');d.textContent=m.text;log.appendChild(d);}
if(s.thinking){const d=document.createElement('div');d.className='m a t';d.textContent=s.streaming||'…';log.appendChild(d);}
if(atEnd)log.scrollTop=log.scrollHeight;}catch(e){}}
document.getElementById('f').onsubmit=async e=>{e.preventDefault();const q=document.getElementById('q');const t=q.value.trim();if(!t)return;q.value='';
await fetch('/api/send',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({text:t})});last='';load();};
load();setInterval(load,1200);
</script></body></html>''';
}
