import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart' show openUrl;
import '../i18n/i18n.dart';
import '../theme.dart';
import 'reply_chart.dart';

/// Os blocos de uma resposta em Markdown.
sealed class ReplyBlock {
  const ReplyBlock();
}

class TextBlock extends ReplyBlock {
  const TextBlock(this.text, {this.heading = 0, this.quote = false});
  final String text;

  /// 1 a 6 num título; 0 num parágrafo.
  final int heading;
  final bool quote;
}

class ListItemBlock extends ReplyBlock {
  const ListItemBlock(this.text, this.marker, this.depth);
  final String text;

  /// "•", "1.", "☐" ou "☑".
  final String marker;
  final int depth;
}

class CodeBlock extends ReplyBlock {
  const CodeBlock(this.code, this.language, {this.closed = true});
  final String code, language;

  /// false enquanto o modelo ainda está escrevendo o bloco.
  final bool closed;
}

class TableBlock extends ReplyBlock {
  const TableBlock(this.header, this.rows, this.align);
  final List<String> header;
  final List<List<String>> rows;
  final List<TextAlign> align;
}

class RuleBlock extends ReplyBlock {
  const RuleBlock();
}

final _fence = RegExp(r'^\s*(```+|~~~+)\s*([\w+#.-]*)');
final _heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*$');
final _item = RegExp(r'^(\s*)([-*+•]|\d{1,3}[.)])\s+(.*)$');
final _rule = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');
final _tableSep = RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');

List<String> _cells(String line) {
  var s = line.trim();
  if (s.startsWith('|')) s = s.substring(1);
  if (s.endsWith('|') && !s.endsWith(r'\|')) s = s.substring(0, s.length - 1);
  return [for (final c in s.split(RegExp(r'(?<!\\)\|'))) c.replaceAll(r'\|', '|').trim()];
}

/// Separa o Markdown em blocos. Aceita texto pela metade (a resposta chega aos
/// poucos): um bloco de código sem fim vai até o final do texto.
List<ReplyBlock> parseReply(String text) {
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  final out = <ReplyBlock>[];
  final para = <String>[];
  void flush() {
    if (para.isNotEmpty) out.add(TextBlock(para.join('\n')));
    para.clear();
  }

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final f = _fence.firstMatch(line);
    if (f != null) {
      flush();
      final mark = f[1]!;
      final code = <String>[];
      var closed = false;
      for (i++; i < lines.length; i++) {
        final t = lines[i].trim();
        if (t.startsWith(mark) && t.replaceAll(mark[0], '').isEmpty) {
          closed = true;
          break;
        }
        code.add(lines[i]);
      }
      out.add(CodeBlock(code.join('\n'), f[2]!.toLowerCase(), closed: closed));
      continue;
    }
    if (line.trim().isEmpty) {
      flush();
      continue;
    }
    final h = _heading.firstMatch(line);
    if (h != null) {
      flush();
      out.add(TextBlock(h[2]!, heading: h[1]!.length));
      continue;
    }
    if (_rule.hasMatch(line)) {
      flush();
      out.add(const RuleBlock());
      continue;
    }
    if (line.contains('|') && i + 1 < lines.length && lines[i + 1].contains('-') && _tableSep.hasMatch(lines[i + 1])) {
      final header = _cells(line), sep = _cells(lines[i + 1]);
      if (header.length == sep.length) {
        flush();
        final rows = <List<String>>[];
        for (i += 2; i < lines.length && lines[i].contains('|'); i++) {
          final c = _cells(lines[i]);
          rows.add([for (var k = 0; k < header.length; k++) k < c.length ? c[k] : '']);
        }
        i--;
        out.add(TableBlock(header, rows, [
          for (final s in sep)
            s.endsWith(':') ? (s.startsWith(':') ? TextAlign.center : TextAlign.right) : TextAlign.left
        ]));
        continue;
      }
    }
    final it = _item.firstMatch(line);
    if (it != null) {
      flush();
      var body = it[3]!, marker = it[2]!;
      if (marker.length == 1) marker = '•';
      if (marker.endsWith(')')) marker = marker.replaceAll(')', '.');
      final task = RegExp(r'^\[([ xX])\]\s+').firstMatch(body);
      if (task != null) {
        marker = task[1] == ' ' ? '☐' : '☑';
        body = body.substring(task.end);
      }
      out.add(ListItemBlock(body, marker, (it[1]!.replaceAll('\t', '    ').length / 2).floor().clamp(0, 4)));
      continue;
    }
    if (line.trimLeft().startsWith('>')) {
      flush();
      final q = <String>[];
      for (; i < lines.length && lines[i].trimLeft().startsWith('>'); i++) {
        q.add(lines[i].trimLeft().substring(1).trimLeft());
      }
      i--;
      out.add(TextBlock(q.join('\n'), quote: true));
      continue;
    }
    para.add(line.trimRight());
  }
  flush();
  return out;
}

/// Um pedaço de texto com estilo.
class InlineSpan2 {
  const InlineSpan2(this.text, {this.bold = false, this.italic = false, this.strike = false, this.code = false, this.link});
  final String text;
  final bool bold, italic, strike, code;
  final String? link;
}

final _inline = RegExp(
    r'(`+)(.+?)\1(?!`)' // 1,2: código
    r'|\*\*(?=\S)(.+?\S?)\*\*(?!\*)' // 3: negrito
    r'|~~(?=\S)(.+?)~~' // 4: riscado
    r'|(?<![*\w])\*(?=[^\s*])([^*\n]*?[^\s*])\*(?![*\w])' // 5: itálico
    r'|(?<![_\w])_(?=[^\s_])([^\n]*?[^\s_])_(?![_\w])' // 6: itálico
    r'|\[([^\]\n]+)\]\((https?://[^\s)]+)\)' // 7,8: link
    r'|(https?://[^\s<>)\]]*[^\s<>)\].,;:!?])', // 9: endereço
    dotAll: true);

List<InlineSpan2> parseInline(String text, {bool bold = false, bool italic = false, bool strike = false}) {
  final out = <InlineSpan2>[];
  void plain(String s) {
    if (s.isNotEmpty) out.add(InlineSpan2(s, bold: bold, italic: italic, strike: strike));
  }

  var at = 0;
  for (final m in _inline.allMatches(text)) {
    plain(text.substring(at, m.start));
    at = m.end;
    if (m[2] != null) {
      out.add(InlineSpan2(m[2]!, code: true, bold: bold));
    } else if (m[3] != null) {
      out.addAll(parseInline(m[3]!, bold: true, italic: italic, strike: strike));
    } else if (m[4] != null) {
      out.addAll(parseInline(m[4]!, bold: bold, italic: italic, strike: true));
    } else if (m[5] != null || m[6] != null) {
      out.addAll(parseInline(m[5] ?? m[6]!, bold: bold, italic: true, strike: strike));
    } else if (m[7] != null) {
      out.add(InlineSpan2(m[7]!, bold: bold, italic: italic, link: m[8]));
    } else {
      out.add(InlineSpan2(m[9]!, bold: bold, italic: italic, link: m[9]));
    }
  }
  plain(text.substring(at));
  return out;
}

const mono = ['Cascadia Mono', 'Consolas', 'DejaVu Sans Mono', 'monospace'];

/// Uma resposta da assistente com Markdown desenhado: títulos, listas,
/// tabelas, código colorido e gráficos.
class RichReply extends StatefulWidget {
  const RichReply(this.text, {super.key, required this.palette, this.fontSize = 14});
  final String text;
  final StephaniePalette palette;
  final double fontSize;

  @override
  State<RichReply> createState() => _RichReplyState();
}

class _RichReplyState extends State<RichReply> {
  final _taps = <TapGestureRecognizer>[];

  void _clear() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  TextSpan _span(String text, TextStyle base) {
    final p = widget.palette;
    return TextSpan(style: base, children: [
      for (final s in parseInline(text))
        TextSpan(
          text: s.text,
          style: TextStyle(
            fontWeight: s.bold ? FontWeight.w700 : null,
            fontStyle: s.italic ? FontStyle.italic : null,
            decoration: s.strike
                ? TextDecoration.lineThrough
                : s.link != null
                    ? TextDecoration.underline
                    : null,
            decorationColor: s.link != null ? p.accent.withValues(alpha: 0.5) : null,
            color: s.link != null ? p.accent : null,
            fontFamily: s.code ? mono.first : null,
            fontFamilyFallback: s.code ? mono : null,
            fontSize: s.code ? (base.fontSize ?? 14) * 0.93 : null,
            backgroundColor: s.code ? p.text.withValues(alpha: 0.09) : null,
          ),
          recognizer: s.link == null ? null : _tap(s.link!),
          mouseCursor: s.link == null ? null : SystemMouseCursors.click,
        ),
    ]);
  }

  TapGestureRecognizer _tap(String url) {
    final t = TapGestureRecognizer()..onTap = () => openUrl(url);
    _taps.add(t);
    return t;
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final p = widget.palette, size = widget.fontSize;
    final base = TextStyle(color: p.text, fontSize: size, height: 1.45);
    final blocks = parseReply(widget.text);
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, b) in blocks.indexed)
            Padding(
              padding: EdgeInsets.only(
                  top: i == 0
                      ? 0
                      : b is ListItemBlock && blocks[i - 1] is ListItemBlock
                          ? 3
                          : b is TextBlock && b.heading > 0
                              ? 12
                              : 8),
              child: _block(b, base, p),
            ),
        ],
      ),
    );
  }

  Widget _block(ReplyBlock b, TextStyle base, StephaniePalette p) {
    final size = widget.fontSize;
    switch (b) {
      case TextBlock(:final text, :final heading, :final quote):
        if (heading > 0) {
          return Text.rich(_span(
              text,
              base.copyWith(
                  fontSize: size + const [0, 6, 4, 2, 1, 0, 0][heading], fontWeight: FontWeight.w700, height: 1.3)));
        }
        if (!quote) return Text.rich(_span(text, base));
        return Container(
          padding: const EdgeInsets.fromLTRB(12, 2, 0, 2),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: p.accent, width: 3))),
          child: Text.rich(_span(text, base.copyWith(color: p.mutedText))),
        );
      case ListItemBlock(:final text, :final marker, :final depth):
        return Padding(
          padding: EdgeInsets.only(left: 4 + depth * 16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: marker.length > 2 ? 28 : 20,
              child: Text(marker, style: base.copyWith(color: p.accent, fontWeight: FontWeight.w700)),
            ),
            Expanded(child: Text.rich(_span(text, base))),
          ]),
        );
      case RuleBlock():
        return Container(height: 1, color: p.border);
      case TableBlock():
        return _table(b, base, p);
      case CodeBlock(:final code, :final language, :final closed):
        if (isChartLanguage(language)) {
          final spec = ChartSpec.parse(code);
          if (spec != null) return ReplyChart(spec: spec, palette: p);
          if (!closed) {
            return Text(tr('Desenhando o gráfico…'), style: base.copyWith(color: p.mutedText));
          }
        }
        return _CodeBox(code: code, language: language, palette: p, fontSize: size);
    }
  }

  Widget _table(TableBlock t, TextStyle base, StephaniePalette p) {
    Widget cell(String s, int col, {bool head = false}) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text.rich(
              _span(
                  s,
                  base.copyWith(
                      fontSize: widget.fontSize - 1,
                      height: 1.35,
                      fontWeight: head ? FontWeight.w700 : null,
                      fontFeatures: const [FontFeature.tabularFigures()])),
              textAlign: t.align[col],
            ),
          ),
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: p.border),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              TableRow(
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: 0.13),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
                ),
                children: [for (final (c, s) in t.header.indexed) cell(s, c, head: true)],
              ),
              for (final r in t.rows)
                TableRow(
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
                  children: [for (final (c, s) in r.indexed) cell(s, c)],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodeBox extends StatefulWidget {
  const _CodeBox({required this.code, required this.language, required this.palette, required this.fontSize});
  final String code, language;
  final StephaniePalette palette;
  final double fontSize;

  @override
  State<_CodeBox> createState() => _CodeBoxState();
}

class _CodeBoxState extends State<_CodeBox> {
  bool _copied = false;
  Timer? _t;

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final dark = p.brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: dark ? Colors.black.withValues(alpha: 0.38) : p.text.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SelectionContainer.disabled(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 5, 6, 0),
            child: Row(children: [
              Expanded(
                child: Text(widget.language.isEmpty ? tr('código') : widget.language,
                    style: TextStyle(color: p.mutedText, fontSize: 11)),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: _copy,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  child: Text(_copied ? tr('Copiado') : tr('Copiar código'),
                      style: TextStyle(color: _copied ? StephaniePalette.ok : p.accent, fontSize: 11)),
                ),
              ),
            ]),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: Text.rich(
            TextSpan(children: [
              for (final (text, kind) in highlight(widget.code, widget.language))
                TextSpan(text: text, style: TextStyle(color: _color(kind, dark, p)))
            ]),
            softWrap: false,
            style: TextStyle(
                color: p.text,
                fontFamily: mono.first,
                fontFamilyFallback: mono,
                fontSize: widget.fontSize - 1,
                height: 1.45),
          ),
        ),
      ]),
    );
  }

  static Color? _color(CodeKind k, bool dark, StephaniePalette p) => switch (k) {
        CodeKind.plain => null,
        CodeKind.comment => p.mutedText,
        CodeKind.string => dark ? const Color(0xFFFFB86B) : const Color(0xFF9A4A00),
        CodeKind.number => dark ? const Color(0xFF7FD1FF) : const Color(0xFF005FA3),
        CodeKind.keyword => dark ? const Color(0xFFC79BFF) : const Color(0xFF6B2FB3),
      };
}

enum CodeKind { plain, comment, string, number, keyword }

const _keywords = {
  // Palavras das linguagens mais comuns, sem separar por linguagem.
  'abstract', 'and', 'as', 'async', 'await', 'begin', 'bool', 'boolean', 'break', 'case', 'catch', 'char', 'class',
  'const', 'continue', 'def', 'default', 'del', 'do', 'done', 'double', 'echo', 'elif', 'else', 'end', 'enum', 'esac',
  'except', 'export', 'extends', 'false', 'fi', 'final', 'finally', 'float', 'fn', 'for', 'foreach', 'from', 'func',
  'function', 'global', 'if', 'implements', 'import', 'in', 'include', 'int', 'interface', 'is', 'lambda', 'let',
  'long', 'match', 'mut', 'namespace', 'new', 'nil', 'none', 'not', 'null', 'or', 'package', 'pass', 'private',
  'protected', 'public', 'pub', 'raise', 'return', 'self', 'static', 'string', 'struct', 'super', 'switch', 'then',
  'this', 'throw', 'true', 'try', 'type', 'typedef', 'union', 'unsigned', 'use', 'using', 'val', 'var', 'virtual',
  'void', 'volatile', 'while', 'with', 'yield',
};
const _sql = {
  'select', 'from', 'where', 'insert', 'into', 'values', 'update', 'set', 'delete', 'create', 'table', 'join', 'left',
  'inner', 'on', 'group', 'by', 'order', 'having', 'limit', 'and', 'or', 'not', 'null', 'as', 'distinct', 'desc', 'asc',
};

/// Colore o código de um jeito simples: comentários, textos, números e
/// palavras da linguagem.
List<(String, CodeKind)> highlight(String code, String language) {
  if (const {'', 'text', 'txt', 'markdown', 'md', 'output'}.contains(language)) return [(code, CodeKind.plain)];
  final hash = const {'python', 'py', 'bash', 'sh', 'shell', 'powershell', 'ps1', 'yaml', 'yml', 'toml', 'ruby', 'rb', 'r', 'dockerfile', 'ini', 'conf'}
      .contains(language);
  final sql = language == 'sql';
  final comment = sql
      ? r'--[^\n]*|/\*[\s\S]*?(?:\*/|$)'
      : hash
          ? r'(?<![\w$&{])#[^\n]*'
          : const {'html', 'xml', 'svg'}.contains(language)
              ? r'<!--[\s\S]*?(?:-->|$)'
              : r'(?<!:)//[^\n]*|/\*[\s\S]*?(?:\*/|$)';
  final re = RegExp('($comment)'
      r'''|("""[\s\S]*?(?:"""|$)|"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*')'''
      r'|(\b\d[\w.]*\b)'
      r'|([A-Za-z_]\w*)');
  final out = <(String, CodeKind)>[];
  var at = 0;
  for (final m in re.allMatches(code)) {
    final kind = m[1] != null
        ? CodeKind.comment
        : m[2] != null
            ? CodeKind.string
            : m[3] != null
                ? CodeKind.number
                : (sql ? _sql.contains(m[4]!.toLowerCase()) : _keywords.contains(m[4]!) || const {'True', 'False', 'None'}.contains(m[4]))
                    ? CodeKind.keyword
                    : null;
    if (kind == null) continue;
    if (m.start > at) out.add((code.substring(at, m.start), CodeKind.plain));
    out.add((m[0]!, kind));
    at = m.end;
  }
  if (at < code.length) out.add((code.substring(at), CodeKind.plain));
  return out;
}
