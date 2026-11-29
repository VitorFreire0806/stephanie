import 'dart:io';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Um item do orçamento.
class BudgetItem {
  const BudgetItem(this.description, this.quantity, this.unitPrice);

  final String description;
  final double quantity;
  final double unitPrice;

  double get total => quantity * unitPrice;

  Map<String, dynamic> toJson() =>
      {'d': description, 'q': quantity, 'v': unitPrice};

  factory BudgetItem.fromJson(Map<String, dynamic> j) => BudgetItem(
      j['d'] as String? ?? '',
      (j['q'] as num?)?.toDouble() ?? 1,
      (j['v'] as num?)?.toDouble() ?? 0);
}

/// Tipo do documento: orçamento ou recibo de pagamento.
enum DocKind { budget, receipt }

extension DocKindInfo on DocKind {
  String get label => this == DocKind.budget ? 'Orçamento' : 'Recibo';
  String get prefix => this == DocKind.budget ? 'ORC' : 'REC';
  String get folder => this == DocKind.budget ? 'Orçamentos' : 'Recibos';
}

class Budget {
  Budget({
    required this.number,
    required this.client,
    required this.items,
    this.contact = '',
    this.currency = '€',
    this.validityDays = 15,
    this.notes = '',
    this.kind = DocKind.budget,
    this.reference = '',
    this.clientDetails = '',
    DateTime? date,
  }) : date = date ?? DateTime.now();

  final DocKind kind;

  /// No recibo: o orçamento a que se refere (ex.: ORC-2026-0003).
  final String reference;

  /// NIF/CPF, morada etc. do cliente, uma informação por linha.
  final String clientDetails;

  final int number;
  final String client;
  final String contact;
  final List<BudgetItem> items;
  final String currency;
  final int validityDays;
  final String notes;
  final DateTime date;

  double get total => items.fold(0, (a, i) => a + i.total);

  String get code =>
      '${kind.prefix}-${date.year}-${number.toString().padLeft(4, '0')}';
}

/// Formata dinheiro no padrão brasileiro/português: 1.234,50.
String money(double v, String currency) {
  final neg = v < 0;
  final cents = (v.abs() * 100).round();
  final intPart = (cents ~/ 100).toString();
  final buf = StringBuffer();
  for (var i = 0; i < intPart.length; i++) {
    if (i > 0 && (intPart.length - i) % 3 == 0) buf.write('.');
    buf.write(intPart[i]);
  }
  final s = '$buf,${(cents % 100).toString().padLeft(2, '0')}';
  return '${neg ? '-' : ''}$currency $s';
}

/// Pasta onde os orçamentos ficam (Documentos\TechLab\Orçamentos).
Directory budgetsFolder([DocKind kind = DocKind.budget]) {
  final home = Platform.environment['USERPROFILE'] ??
      Platform.environment['HOME'] ??
      '.';
  final sep = Platform.pathSeparator;
  return Directory('$home${sep}Documents${sep}TechLab$sep${kind.folder}');
}

/// Fonte com acentos e símbolo do euro: a do sistema.
Future<pw.Font?> _systemFont({bool bold = false}) async {
  final candidates = Platform.isWindows
      ? [
          bold
              ? r'C:\Windows\Fonts\segoeuib.ttf'
              : r'C:\Windows\Fonts\segoeui.ttf',
          r'C:\Windows\Fonts\arial.ttf'
        ]
      : [
          bold
              ? '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
              : '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
          '/usr/share/fonts/TTF/DejaVuSans.ttf',
        ];
  for (final path in candidates) {
    final f = File(path);
    if (await f.exists()) {
      return pw.Font.ttf(ByteData.sublistView(await f.readAsBytes()));
    }
  }
  return null;
}

/// Gera o PDF e devolve o arquivo salvo.
Future<File> generateBudgetPdf(Budget b,
    {String company = 'Tech Lab Development'}) async {
  final regular = await _systemFont();
  final bold = await _systemFont(bold: true);
  pw.MemoryImage? logo;
  try {
    final data = await rootBundle.load('assets/branding/techlab-tl-512.png');
    logo = pw.MemoryImage(data.buffer.asUint8List());
  } catch (_) {}

  String two(int v) => v.toString().padLeft(2, '0');
  String d(DateTime t) => '${two(t.day)}/${two(t.month)}/${t.year}';
  final validUntil = b.date.add(Duration(days: b.validityDays));
  final dark = PdfColor.fromHex('#111318');
  final grey = PdfColor.fromHex('#6B7280');

  final doc = pw.Document(
    title: '${b.kind.label} ${b.code}',
    author: company,
    theme: pw.ThemeData.withFont(base: regular, bold: bold ?? regular),
  );
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 36, 40, 40),
    footer: (ctx) => pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(company, style: pw.TextStyle(color: grey, fontSize: 8)),
        pw.Text('Página ${ctx.pageNumber} de ${ctx.pagesCount}',
            style: pw.TextStyle(color: grey, fontSize: 8)),
      ],
    ),
    build: (ctx) => [
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          if (logo != null)
            pw.Container(width: 54, height: 54, child: pw.Image(logo)),
          if (logo != null) pw.SizedBox(width: 14),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(company,
                    style: pw.TextStyle(
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                        color: dark)),
                pw.Text(b.kind.label,
                    style: pw.TextStyle(fontSize: 11, color: grey)),
              ],
            ),
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(b.code,
                  style: pw.TextStyle(
                      fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.Text('Data: ${d(b.date)}',
                  style: const pw.TextStyle(fontSize: 9)),
              if (b.kind == DocKind.budget)
                pw.Text('Válido até: ${d(validUntil)}',
                    style: const pw.TextStyle(fontSize: 9))
              else if (b.reference.isNotEmpty)
                pw.Text('Ref.: ${b.reference}',
                    style: const pw.TextStyle(fontSize: 9)),
            ],
          ),
        ],
      ),
      pw.SizedBox(height: 22),
      pw.Container(
        padding: const pw.EdgeInsets.all(12),
        decoration: pw.BoxDecoration(
          color: PdfColor.fromHex('#F3F4F6'),
          borderRadius: pw.BorderRadius.circular(6),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('Cliente', style: pw.TextStyle(fontSize: 8, color: grey)),
            pw.Text(b.client,
                style:
                    pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
            if (b.contact.isNotEmpty)
              pw.Text(b.contact, style: const pw.TextStyle(fontSize: 10)),
            for (final line in b.clientDetails.split('\n'))
              if (line.trim().isNotEmpty)
                pw.Text(line.trim(), style: const pw.TextStyle(fontSize: 10)),
          ],
        ),
      ),
      pw.SizedBox(height: 18),
      pw.TableHelper.fromTextArray(
        headers: ['Descrição', 'Qtd.', 'Valor unit.', 'Total'],
        data: [
          for (final i in b.items)
            [
              i.description,
              i.quantity == i.quantity.roundToDouble()
                  ? i.quantity.toInt().toString()
                  : i.quantity.toString().replaceAll('.', ','),
              money(i.unitPrice, b.currency),
              money(i.total, b.currency),
            ],
        ],
        headerStyle: pw.TextStyle(
            color: PdfColors.white,
            fontWeight: pw.FontWeight.bold,
            fontSize: 10),
        headerDecoration: pw.BoxDecoration(color: dark),
        cellStyle: const pw.TextStyle(fontSize: 10),
        cellAlignments: {
          0: pw.Alignment.centerLeft,
          1: pw.Alignment.center,
          2: pw.Alignment.centerRight,
          3: pw.Alignment.centerRight,
        },
        columnWidths: {
          0: const pw.FlexColumnWidth(5),
          1: const pw.FlexColumnWidth(1),
          2: const pw.FlexColumnWidth(2),
          3: const pw.FlexColumnWidth(2),
        },
        border: pw.TableBorder(
            horizontalInside:
                pw.BorderSide(color: PdfColor.fromHex('#E5E7EB'))),
        oddRowDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#FAFAFA')),
      ),
      pw.SizedBox(height: 10),
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: pw.BoxDecoration(
              color: dark, borderRadius: pw.BorderRadius.circular(6)),
          child: pw.Text(
              '${b.kind == DocKind.receipt ? 'Total recebido' : 'Total'}: ${money(b.total, b.currency)}',
              style: pw.TextStyle(
                  color: PdfColors.white,
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold)),
        ),
      ),
      if (b.notes.trim().isNotEmpty) ...[
        pw.SizedBox(height: 22),
        pw.Text('Observações',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        pw.Text(b.notes,
            style: const pw.TextStyle(fontSize: 10, lineSpacing: 2)),
      ],
      if (b.kind == DocKind.receipt) ...[
        pw.SizedBox(height: 22),
        pw.Text(
            'Declaramos ter recebido de ${b.client} o valor acima, referente aos itens descritos.',
            style: const pw.TextStyle(fontSize: 10)),
        pw.SizedBox(height: 40),
        pw.Container(width: 220, height: 0.6, color: grey),
        pw.Text(company, style: pw.TextStyle(fontSize: 9, color: grey)),
        pw.SizedBox(height: 18),
        pw.Text(
            'Este recibo não substitui a fatura. Em Portugal, a fatura deve ser emitida em '
            'software certificado pela AT; no Brasil, a nota fiscal pela prefeitura ou SEFAZ.',
            style: pw.TextStyle(fontSize: 7.5, color: grey)),
      ],
    ],
  ));

  final dir = budgetsFolder(b.kind);
  await dir.create(recursive: true);
  final safe = b.client.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
  final file = File(
      '${dir.path}${Platform.pathSeparator}${b.code} - ${safe.isEmpty ? 'cliente' : safe}.pdf');
  await file.writeAsBytes(await doc.save());
  return file;
}
