"""Depois de marcar os textos, tira o 'const' de onde agora há tr(...).

Roda o flutter analyze, e para cada erro de constante remove o 'const'
mais próximo antes do erro (em declarações 'static const' / 'const x =',
troca por 'final'). Repete até não sobrar erro de constante.
"""
import os
import re
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
CONST_ERRORS = ('const_eval_method_invocation', 'invalid_constant', 'const_with_non_const',
                'const_initialized_with_non_constant_value', 'non_constant_list_element',
                'const_constructor_param_type_mismatch', 'non_constant_map_value',
                'const_with_non_constant_argument', 'non_constant_default_value',
                'non_constant_case_expression')
LINE = re.compile(r'^\s*error - .* - (.+?):(\d+):(\d+) - (\w+)\s*$')


def analyze():
    flutter = 'flutter.bat' if os.name == 'nt' else 'flutter'
    r = subprocess.run([flutter, 'analyze', '--no-fatal-infos'], cwd=ROOT, capture_output=True, text=True, encoding='utf-8', errors='replace')
    out = []
    for l in (r.stdout + r.stderr).splitlines():
        m = LINE.match(l)
        if m and m.group(4) in CONST_ERRORS:
            out.append((os.path.join(ROOT, m.group(1)), int(m.group(2)), int(m.group(3))))
    return out


def fix(path, line, col):
    src = open(path, encoding='utf-8').read()
    lines = src.split('\n')
    pos = sum(len(l) + 1 for l in lines[:line - 1]) + col - 1
    for m in reversed(list(re.finditer(r'\bconst\b', src[:pos]))):
        a = m.start()
        line_start = src.rfind('\n', 0, a) + 1
        prefix = src[line_start:a]
        if '//' in prefix or prefix.count("'") % 2:
            continue  # comentário ou string
        decl = re.match(r'\s*(static\s+)?$', prefix) and re.match(r'const\s+[\w<>?,\s]*\s\w+\s*=', src[a:a + 120])
        if decl:
            src = src[:a] + 'final' + src[a + 5:]
        else:
            src = src[:a] + src[m.end():].lstrip(' ') if src[m.end():m.end() + 1] == ' ' else src[:a] + src[m.end():]
        open(path, 'w', encoding='utf-8', newline='\n').write(src)
        return True
    return False


def main():
    for it in range(80):
        errs = analyze()
        print('rodada', it + 1, '·', len(errs), 'erros de constante')
        if not errs:
            return 0
        done = set()
        # Um por arquivo e por linha por rodada, de baixo para cima (posições não mudam).
        for path, line, col in sorted(errs, key=lambda e: (e[0], -e[1], -e[2])):
            if (path, line) in done:
                continue
            if fix(path, line, col):
                done.add((path, line))
    return 1


if __name__ == '__main__':
    sys.exit(main())
