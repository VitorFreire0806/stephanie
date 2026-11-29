"""Marca os textos da interface para tradução: 'Texto' vira tr('Texto').

Uso (na pasta do projeto):
    python tools/i18n/mark_strings.py            # converte os arquivos da interface
    python tools/i18n/mark_strings.py --dry      # só mostra o que faria

Também grava tools/i18n/catalog.json com todos os textos (pt-BR), a base
para as traduções. Interpolações viram {0}, {1}…:
    'Olá, $nome'  ->  tr('Olá, {0}', [nome])
Pula: strings raw (r''), chaves de mapa, padrões de switch/case, imports,
fontes, comandos de Process.run/start, regex e o que não parece texto.
"""
import json
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
TARGETS = [
    'lib/widgets', 'lib/cards', 'lib/settings', 'lib/main.dart',
    'lib/actions/quick_actions.dart', 'lib/services/alerts.dart',
]
IMPORT = "import 'package:stephanie/i18n/i18n.dart';"


def files():
    for t in TARGETS:
        p = os.path.join(ROOT, t)
        if p.endswith('.dart'):
            yield p
        else:
            for dp, _, fs in os.walk(p):
                for f in fs:
                    if f.endswith('.dart'):
                        yield os.path.join(dp, f)


class Str:
    def __init__(self, start, end, raw, parts):
        self.start, self.end, self.raw, self.parts = start, end, raw, parts


def scan_code(src, i, stop_at_brace=False):
    """Percorre código a partir de i; devolve (strings, fim). Com stop_at_brace,
    para no '}' que fecha uma interpolação ${...}."""
    strings = []
    depth = 0
    n = len(src)
    while i < n:
        c = src[i]
        if src.startswith('//', i):
            j = src.find('\n', i)
            i = n if j < 0 else j
            continue
        if src.startswith('/*', i):
            d, i = 1, i + 2
            while i < n and d:
                if src.startswith('/*', i):
                    d += 1; i += 2
                elif src.startswith('*/', i):
                    d -= 1; i += 2
                else:
                    i += 1
            continue
        raw = False
        if c in 'rR' and i + 1 < n and src[i + 1] in '\'"' and (i == 0 or not (src[i - 1].isalnum() or src[i - 1] == '_')):
            raw = True
            i += 1
            c = src[i]
        if c in '\'"':
            s, i = scan_string(src, i, raw)
            strings.append(s)
            continue
        if stop_at_brace:
            if c == '{':
                depth += 1
            elif c == '}':
                if depth == 0:
                    return strings, i
                depth -= 1
        i += 1
    return strings, i


def scan_string(src, i, raw):
    start = i - (1 if raw else 0)
    q = src[i]
    triple = src.startswith(q * 3, i)
    delim = q * 3 if triple else q
    i += len(delim)
    parts, buf = [], []
    n = len(src)
    while i < n:
        if src.startswith(delim, i):
            i += len(delim)
            break
        c = src[i]
        if not raw and c == '\\':
            buf.append(src[i:i + 2]); i += 2; continue
        if not raw and c == '$':
            if i + 1 < n and src[i + 1] == '{':
                if buf: parts.append(('t', ''.join(buf))); buf = []
                _, j = scan_code(src, i + 2, stop_at_brace=True)
                parts.append(('e', src[i + 2:j].strip()))
                i = j + 1
                continue
            m = re.match(r'\$([A-Za-z_][A-Za-z0-9_]*)', src[i:])
            if m:
                if buf: parts.append(('t', ''.join(buf))); buf = []
                parts.append(('e', m.group(1)))
                i += len(m.group(0))
                continue
        buf.append(c); i += 1
    if buf: parts.append(('t', ''.join(buf)))
    return Str(start, i, raw, parts), i


GAP = re.compile(r'(\s|//[^\n]*\n|/\*.*?\*/)*', re.S)


def groups(src, strings):
    """Junta literais adjacentes ('a' 'b' viram um texto só)."""
    out, cur = [], []
    for s in strings:
        if cur and GAP.fullmatch(src[cur[-1].end:s.start]) is not None:
            cur.append(s)
        else:
            if cur: out.append(cur)
            cur = [s]
    if cur: out.append(cur)
    return out


def text_of(group):
    tpl, exprs = [], []
    for s in group:
        for kind, v in s.parts:
            if kind == 't':
                tpl.append(v)
            else:
                tpl.append('{%d}' % len(exprs)); exprs.append(v)
    return ''.join(tpl), exprs


SKIP_BEFORE = re.compile(
    r'(import|export|part|case|fontFamily:|RegExp\(|Key\(|debugPrint\(|tr\(|Process\.(run|start)\([^;]*|'
    r'==|!=|\[|\bhint:\s*r)\s*$')


def translatable(src, group):
    if any(s.raw for s in group):
        return None
    tpl, exprs = text_of(group)
    plain = re.sub(r'\{\d+\}', '', tpl)
    if '{' in plain or '}' in plain:
        return None
    if not re.search(r'[A-Za-zÀ-ÿ]{3}', plain):
        return None
    letters = re.sub(r'[^A-Za-zÀ-ÿ ]', '', plain)
    if re.fullmatch(r'[\w\-./\\:%@?=&#+]+', plain.strip()):
        # Uma palavra só: só se parecer rótulo (maiúscula ou acento).
        if not (plain[:1].isupper() or re.search(r'[À-ÿ]', plain)) or '_' in plain or '/' in plain or '.' in plain.strip('.…'):
            return None
    if '://' in plain or plain.startswith('-') or plain.startswith('\\$'):
        return None
    before = src[max(0, group[0].start - 160):group[0].start]
    if SKIP_BEFORE.search(before):
        return None
    after = src[group[-1].end:group[-1].end + 6].lstrip()
    if after.startswith('=>'):
        return None  # padrão de switch
    prev = before.rstrip()[-1:] if before.rstrip() else ''
    if after.startswith(':') and prev in '{,(':
        return None  # chave de mapa
    if letters.strip() == '':
        return None
    return tpl, exprs


def dart_escape(s):
    return s.replace('\\', '\\\\').replace("'", "\\'").replace('$', '\\$')


def unescape_dart(s):
    # O texto veio do código, já com escapes do Dart: normaliza o mínimo
    return s.replace("\\'", "'").replace('\\"', '"').replace('\\$', '$').replace('\\\\', '\\')


def convert(path, catalog, dry):
    src = open(path, encoding='utf-8').read()
    strings, _ = scan_code(src, 0)
    edits = []
    for g in groups(src, strings):
        r = translatable(src, g)
        if r is None:
            continue
        tpl, exprs = r
        key = unescape_dart(tpl)
        catalog.setdefault(key, os.path.relpath(path, ROOT).replace('\\', '/'))
        call = "tr('%s'%s)" % (dart_escape(key), (', [' + ', '.join(exprs) + ']') if exprs else '')
        edits.append((g[0].start, g[-1].end, call))
    if not edits or dry:
        return len(edits)
    for a, b, call in reversed(edits):
        src = src[:a] + call + src[b:]
    if 'i18n/i18n.dart' not in src and not src.lstrip().startswith('part of'):
        m = list(re.finditer(r"^import [^\n]+;\n", src, re.M))
        pos = m[-1].end() if m else 0
        src = src[:pos] + IMPORT + '\n' + src[pos:]
    open(path, 'w', encoding='utf-8', newline='\n').write(src)
    return len(edits)


def main():
    dry = '--dry' in sys.argv
    catalog_path = os.path.join(ROOT, 'tools', 'i18n', 'catalog.json')
    catalog = {}
    if os.path.exists(catalog_path):
        catalog = json.load(open(catalog_path, encoding='utf-8'))
    total = 0
    for f in files():
        n = convert(f, catalog, dry)
        if n:
            print(n, os.path.relpath(f, ROOT))
        total += n
    print('textos marcados:', total, '· no catálogo:', len(catalog))
    if not dry:
        json.dump(catalog, open(catalog_path, 'w', encoding='utf-8'), ensure_ascii=False, indent=1)


if __name__ == '__main__':
    main()
