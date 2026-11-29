"""Gera lib/i18n/translations.dart a partir do catálogo e das traduções.

    python tools/i18n/build_translations.py

catalog.json: os textos em pt-BR (na ordem em que foram marcados).
<idioma>.json: {"1": "tradução do 1º texto", "2": ...} (número = posição no
catálogo, começando em 1). Falta de tradução = fica o texto em pt-BR.
Confere se cada tradução tem os mesmos {0}, {1}… do original.
"""
import json
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
LANGS = {  # arquivo -> nome do enum AppLanguage
    'pt_PT': 'ptPT', 'en': 'en', 'es': 'es', 'fr': 'fr', 'it': 'it', 'de': 'de',
    'uk': 'uk', 'ru': 'ru', 'ja': 'ja', 'zh': 'zh',
}


def load_catalog():
    c = json.load(open(os.path.join(HERE, 'catalog.json'), encoding='utf-8'))
    # O conversor guardou "\n" do código como barra + n: vira quebra de linha.
    return [k.replace('\\n', '\n') for k in c]


def dart(s):
    return "'" + s.replace('\\', '\\\\').replace("'", "\\'").replace('$', '\\$').replace('\n', '\\n') + "'"


def main():
    keys = load_catalog()
    out = ["// GERADO por tools/i18n/build_translations.py — não edite à mão.",
           "// ignore_for_file: lines_longer_than_80_chars", '',
           "import 'i18n.dart';", '']
    cases = []
    for file, enum in LANGS.items():
        path = os.path.join(HERE, f'{file}.json')
        if not os.path.exists(path):
            continue
        tr = json.load(open(path, encoding='utf-8'))
        entries, bad = [], []
        for i, k in enumerate(keys, 1):
            v = tr.get(str(i))
            if v is None:
                continue
            if sorted(re.findall(r'\{\d+\}', k)) != sorted(re.findall(r'\{\d+\}', v)):
                bad.append(i)
                continue
            entries.append(f'  {dart(k)}: {dart(v)},')
        print(f'{file}: {len(entries)} de {len(keys)}' + (f' · ignorados (marcadores diferentes): {bad}' if bad else ''))
        out.append(f'const _{enum} = <String, String>{{')
        out.extend(entries)
        out.append('};\n')
        cases.append(f'      AppLanguage.{enum} => _{enum},')
    out.append('Map<String, String> translationsFor(AppLanguage l) => switch (l) {')
    out.extend(cases)
    out.append('      _ => const {},')
    out.append('    };')
    open(os.path.join(ROOT, 'lib', 'i18n', 'translations.dart'), 'w', encoding='utf-8', newline='\n').write('\n'.join(out) + '\n')


if __name__ == '__main__':
    main()
