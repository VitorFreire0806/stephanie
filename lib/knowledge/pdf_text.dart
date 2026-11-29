import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Texto de um PDF. Usa o pdftotext se houver no computador (vem com o Git
/// para Windows e com o poppler no Linux); senão, um leitor próprio que
/// entende texto comum, fontes com mapa Unicode e objetos compactados.
/// PDF escaneado (só imagem) não tem texto: precisaria de OCR.
class PdfText {
  static String? _pdftotext;
  static bool _searched = false;

  static String? findPdftotext() {
    if (_searched) return _pdftotext;
    _searched = true;
    final candidates = <String>[
      if (Platform.isWindows) ...[
        r'C:\Program Files\Git\mingw64\bin\pdftotext.exe',
        r'C:\Program Files\Git\ucrt64\bin\pdftotext.exe',
        r'C:\Program Files (x86)\Git\mingw64\bin\pdftotext.exe',
      ] else ...[
        '/usr/bin/pdftotext',
        '/usr/local/bin/pdftotext',
      ],
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) return _pdftotext = c;
    }
    try {
      final r = Process.runSync(Platform.isWindows ? 'where' : 'which', ['pdftotext']);
      final p = (r.stdout as String).trim().split('\n').first.trim();
      if (r.exitCode == 0 && p.isNotEmpty) return _pdftotext = p;
    } catch (_) {}
    return null;
  }

  static Future<String> extract(File f) async {
    final tool = findPdftotext();
    if (tool != null) {
      try {
        final r = await Process.run(tool, ['-enc', 'UTF-8', '-q', f.path, '-'],
            stdoutEncoding: utf8);
        final out = (r.stdout as String).trim();
        if (r.exitCode == 0 && out.isNotEmpty) return out;
      } catch (_) {}
    }
    return extractBytes(await f.readAsBytes());
  }

  /// Leitor próprio (sem programas externos).
  static String extractBytes(Uint8List data) {
    final raw = latin1.decode(data);
    final objects = <int, String>{};
    final streams = <int, Uint8List>{};

    void readObjects(String src, Uint8List? bytes, int base) {
      for (final m in RegExp(r'(\d+)\s+\d+\s+obj\b').allMatches(src)) {
        final n = int.parse(m[1]!);
        final end = src.indexOf('endobj', m.end);
        if (end < 0) continue;
        final body = src.substring(m.end, end);
        objects[n] = body;
        final si = body.indexOf('stream');
        if (si >= 0 && bytes != null) {
          var start = m.end + si + 6;
          if (src.codeUnitAt(start) == 13) start++;
          if (src.codeUnitAt(start) == 10) start++;
          final len = RegExp(r'/Length\s+(\d+)(\s+\d+\s+R)?').firstMatch(body);
          var stop = src.indexOf('endstream', start);
          if (len != null && len[2] == null) {
            final l = int.parse(len[1]!);
            if (start + l <= src.length) stop = start + l;
          }
          if (stop > start) {
            streams[n] = _decode(body, bytes.sublist(base + start, base + stop));
          }
        }
      }
    }

    readObjects(raw, data, 0);
    // Objetos dentro de /ObjStm (PDF 1.5+).
    for (final e in [...objects.entries]) {
      if (!e.value.contains('/ObjStm')) continue;
      final s = streams[e.key];
      if (s == null) continue;
      final first = int.tryParse(RegExp(r'/First\s+(\d+)').firstMatch(e.value)?[1] ?? '');
      final count = int.tryParse(RegExp(r'/N\s+(\d+)').firstMatch(e.value)?[1] ?? '');
      if (first == null || count == null) continue;
      final text = latin1.decode(s);
      final header = text.substring(0, first.clamp(0, text.length)).trim().split(RegExp(r'\s+'));
      for (var i = 0; i + 1 < header.length && i ~/ 2 < count; i += 2) {
        final num = int.tryParse(header[i]), off = int.tryParse(header[i + 1]);
        if (num == null || off == null) continue;
        final nextOff = i + 3 < header.length ? int.tryParse(header[i + 3]) : null;
        final a = first + off;
        final b = nextOff == null ? text.length : first + nextOff;
        if (a < text.length) objects[num] = text.substring(a, b.clamp(a, text.length));
      }
    }

    // Fontes: nome do recurso (/F1) → mapa Unicode.
    final cmaps = <int, Map<int, String>>{};
    final codeBytes = <int, int>{};
    Map<int, String>? cmapFor(int fontObj) {
      if (cmaps.containsKey(fontObj)) return cmaps[fontObj];
      final body = objects[fontObj] ?? '';
      final ref = RegExp(r'/ToUnicode\s+(\d+)\s+\d+\s+R').firstMatch(body);
      Map<int, String>? map;
      if (ref != null) {
        final s = streams[int.parse(ref[1]!)];
        if (s != null) {
          final (m, width) = _parseCMap(latin1.decode(s));
          map = m;
          codeBytes[fontObj] = width;
        }
      }
      if (map == null && body.contains('/Identity-H')) codeBytes[fontObj] = 2;
      cmaps[fontObj] = map ?? {};
      return cmaps[fontObj];
    }

    final fontNames = <String, int>{};
    for (final body in objects.values) {
      final fm = RegExp(r'/Font\s*<<([^>]*)>>').firstMatch(body);
      if (fm == null) continue;
      for (final r in RegExp(r'/([\w.+-]+)\s+(\d+)\s+\d+\s+R').allMatches(fm[1]!)) {
        fontNames.putIfAbsent(r[1]!, () => int.parse(r[2]!));
      }
    }

    // Conteúdo das páginas, na ordem em que aparecem.
    final contentObjs = <int>[];
    for (final e in objects.entries) {
      if (!RegExp(r'/Type\s*/Page\b').hasMatch(e.value)) continue;
      final c = RegExp(r'/Contents\s*(\[[^\]]*\]|\d+\s+\d+\s+R)').firstMatch(e.value);
      if (c == null) continue;
      for (final r in RegExp(r'(\d+)\s+\d+\s+R').allMatches(c[1]!)) {
        contentObjs.add(int.parse(r[1]!));
      }
    }
    final pages = <String>[];
    for (final n in contentObjs) {
      final s = streams[n];
      if (s == null) continue;
      pages.add(_textOps(latin1.decode(s), (name) {
        final obj = fontNames[name];
        if (obj == null) return (null, 1);
        final map = cmapFor(obj);
        return (map == null || map.isEmpty ? null : map, codeBytes[obj] ?? 1);
      }));
    }
    return pages.join('\n\n').replaceAll(RegExp(r'[ \t]+'), ' ').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  static Uint8List _decode(String dict, Uint8List bytes) {
    if (!dict.contains('/FlateDecode')) return bytes;
    try {
      return Uint8List.fromList(const ZLibDecoder().decodeBytes(bytes));
    } catch (_) {
      return bytes;
    }
  }

  /// bfchar e bfrange do mapa ToUnicode. Devolve o mapa e os bytes por código.
  static (Map<int, String>, int) _parseCMap(String s) {
    final map = <int, String>{};
    var width = 1;
    String hexToStr(String h) {
      final units = <int>[];
      for (var i = 0; i + 4 <= h.length; i += 4) {
        units.add(int.parse(h.substring(i, i + 4), radix: 16));
      }
      if (h.length == 2) units.add(int.parse(h, radix: 16));
      return String.fromCharCodes(units);
    }

    final cs = RegExp(r'begincodespacerange\s*<([0-9a-fA-F]+)>').firstMatch(s);
    if (cs != null) width = (cs[1]!.length / 2).ceil();
    for (final block in RegExp(r'beginbfchar([\s\S]*?)endbfchar').allMatches(s)) {
      for (final m in RegExp(r'<([0-9a-fA-F]+)>\s*<([0-9a-fA-F]*)>').allMatches(block[1]!)) {
        map[int.parse(m[1]!, radix: 16)] = hexToStr(m[2]!);
        width = (m[1]!.length / 2).ceil();
      }
    }
    for (final block in RegExp(r'beginbfrange([\s\S]*?)endbfrange').allMatches(s)) {
      for (final m in RegExp(r'<([0-9a-fA-F]+)>\s*<([0-9a-fA-F]+)>\s*(<[0-9a-fA-F]+>|\[[^\]]*\])').allMatches(block[1]!)) {
        final lo = int.parse(m[1]!, radix: 16), hi = int.parse(m[2]!, radix: 16);
        width = (m[1]!.length / 2).ceil();
        final dst = m[3]!;
        if (dst.startsWith('[')) {
          final items = RegExp(r'<([0-9a-fA-F]+)>').allMatches(dst).map((x) => x[1]!).toList();
          for (var c = lo; c <= hi && c - lo < items.length; c++) {
            map[c] = hexToStr(items[c - lo]);
          }
        } else {
          final base = dst.substring(1, dst.length - 1);
          final start = int.parse(base, radix: 16);
          for (var c = lo; c <= hi && c - lo < 65536; c++) {
            map[c] = String.fromCharCode(start + (c - lo));
          }
        }
      }
    }
    return (map, width);
  }

  /// Operadores de texto: BT/ET, Tf, Tj, TJ, ', ", Td, TD, T*, Tm.
  static String _textOps(String c, (Map<int, String>?, int) Function(String font) fontOf) {
    final out = StringBuffer();
    Map<int, String>? cmap;
    var width = 1;
    final operands = <Object>[];
    var i = 0;
    // Posição do texto: palavras na mesma altura ficam na mesma linha.
    var curX = 0.0, curY = 0.0;
    double? lineY;
    var lineEndX = 0.0, fontSize = 10.0;
    var endsWithSpace = true;
    void emit(String s) {
      if (s.isEmpty) return;
      if (lineY == null) {
        lineY = curY;
      } else if ((curY - lineY!).abs() > 1.5) {
        out.write('\n');
        endsWithSpace = true;
        lineY = curY;
      } else if (curX > lineEndX + fontSize * 0.25 &&
          !endsWithSpace &&
          !s.startsWith(' ')) {
        // Distância maior que a largura estimada da palavra anterior: espaço.
        out.write(' ');
      }
      out.write(s);
      endsWithSpace = s.endsWith(' ');
      lineEndX = curX + s.length * fontSize * 0.42;
    }

    String decode(List<int> bytes) {
      if (cmap == null) {
        return width == 2
            ? ''
            : String.fromCharCodes(bytes.map((b) => _winAnsi[b] ?? b));
      }
      final sb = StringBuffer();
      for (var k = 0; k + width <= bytes.length; k += width) {
        var code = 0;
        for (var w = 0; w < width; w++) {
          code = (code << 8) | bytes[k + w];
        }
        sb.write(cmap[code] ?? '');
      }
      return sb.toString();
    }

    while (i < c.length) {
      final ch = c[i];
      if (ch == '(') {
        final bytes = <int>[];
        var depth = 1;
        i++;
        while (i < c.length && depth > 0) {
          final x = c[i];
          if (x == r'\') {
            i++;
            if (i >= c.length) break;
            final e = c[i];
            const esc = {'n': 10, 'r': 13, 't': 9, 'b': 8, 'f': 12};
            if (esc.containsKey(e)) {
              bytes.add(esc[e]!);
            } else if (RegExp(r'[0-7]').hasMatch(e)) {
              var oct = e;
              while (oct.length < 3 && i + 1 < c.length && RegExp(r'[0-7]').hasMatch(c[i + 1])) {
                oct += c[++i];
              }
              bytes.add(int.parse(oct, radix: 8) & 0xFF);
            } else if (e == '\n' || e == '\r') {
              // continuação de linha
            } else {
              bytes.add(e.codeUnitAt(0));
            }
          } else {
            if (x == '(') depth++;
            if (x == ')') depth--;
            if (depth > 0) bytes.add(x.codeUnitAt(0));
          }
          i++;
        }
        operands.add(bytes);
        continue;
      }
      if (ch == '<' && i + 1 < c.length && c[i + 1] != '<') {
        final end = c.indexOf('>', i);
        if (end < 0) break;
        var hex = c.substring(i + 1, end).replaceAll(RegExp(r'\s'), '');
        if (hex.length.isOdd) hex += '0';
        operands.add([for (var k = 0; k < hex.length; k += 2) int.parse(hex.substring(k, k + 2), radix: 16)]);
        i = end + 1;
        continue;
      }
      if (ch == '[' || ch == ']') {
        operands.add(ch);
        i++;
        continue;
      }
      if (ch == '/') {
        final m = RegExp(r'/([^\s/\[\]()<>{}%]+)').matchAsPrefix(c, i);
        if (m != null) {
          operands.add('/${m[1]}');
          i = m.end;
          continue;
        }
      }
      final word = RegExp(r'[A-Za-z\x27\x22*]+|[-+.\d]+').matchAsPrefix(c, i);
      if (word == null) {
        i++;
        continue;
      }
      final w = word[0]!;
      i = word.end;
      if (RegExp(r'^[-+.\d]+$').hasMatch(w)) {
        operands.add(double.tryParse(w) ?? 0);
        continue;
      }
      switch (w) {
        case 'Tf':
          final name = operands.whereType<String>().where((s) => s.startsWith('/')).lastOrNull;
          final size = operands.whereType<double>().lastOrNull;
          if (size != null && size > 0) fontSize = size;
          if (name != null) {
            final f = fontOf(name.substring(1));
            cmap = f.$1;
            width = f.$2;
          }
        case 'Tj':
        case "'":
        case '"':
          if (w != 'Tj') curY -= 12; // próxima linha
          final s = operands.whereType<List<int>>().lastOrNull;
          if (s != null) emit(decode(s));
        case 'TJ':
          final sb = StringBuffer();
          for (final o in operands) {
            if (o is List<int>) sb.write(decode(o));
            if (o is double && o < -180) sb.write(' ');
          }
          emit(sb.toString());
        case 'BT':
          curX = 0;
          curY = 0;
        case 'Td':
        case 'TD':
          final nums = operands.whereType<double>().toList();
          if (nums.length >= 2) {
            curX += nums[nums.length - 2];
            curY += nums[nums.length - 1];
          }
        case 'Tm':
          final nums = operands.whereType<double>().toList();
          if (nums.length >= 6) {
            curX = nums[nums.length - 2];
            curY = nums[nums.length - 1];
          }
        case 'T*':
          curY -= 12;
      }
      operands.clear();
    }
    return out.toString();
  }

  /// Diferenças do WinAnsiEncoding em relação ao Latin-1 (aspas, travessão, €).
  static const _winAnsi = {
    0x80: 0x20AC, 0x82: 0x201A, 0x84: 0x201E, 0x85: 0x2026, 0x91: 0x2018,
    0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013,
    0x97: 0x2014, 0x99: 0x2122,
  };
}
