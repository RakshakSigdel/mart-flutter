import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/estimated_bill.dart';

/// Generates a local A4 estimate; no sale is submitted to the server.
Future<Uint8List> buildEstimatedBillPdf(EstimatedBill bill) async {
  final nepaliFont = pw.Font.ttf(
    await rootBundle.load('assets/fonts/NotoSansDevanagari-Regular.ttf'),
  );
  final document = pw.Document();
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      theme: pw.ThemeData.withFont(fontFallback: [nepaliFont]),
      header: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Text(
            'ESTIMATED',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 28, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Company Name: ${bill.companyName}',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 30),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(child: pw.Text('Party Name: ${bill.partyName}')),
              pw.SizedBox(width: 16),
              pw.Text('Date (BS): ${bill.date}'),
            ],
          ),
          pw.SizedBox(height: 20),
        ],
      ),
      footer: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Divider(color: PdfColors.grey400),
          pw.Text(
            'Total Amount: NPR ${bill.total.toStringAsFixed(2)}',
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Estimated bill', style: const pw.TextStyle(fontSize: 9)),
              pw.Text(
                'Page ${context.pageNumber} of ${context.pagesCount}',
                style: const pw.TextStyle(fontSize: 9),
              ),
            ],
          ),
        ],
      ),
      build: (_) => [
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.5),
          columnWidths: const {
            0: pw.FixedColumnWidth(36),
            1: pw.FlexColumnWidth(4),
            2: pw.FlexColumnWidth(1.2),
            3: pw.FlexColumnWidth(1.3),
            4: pw.FlexColumnWidth(1.6),
          },
          children: [
            pw.TableRow(
              repeat: true,
              decoration: const pw.BoxDecoration(color: PdfColors.grey200),
              children: [
                for (final title in [
                  'Sl No.',
                  'Particulars',
                  'Quantity',
                  'Rate',
                  'Amount',
                ])
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 10,
                    ),
                    child: pw.Text(
                      title,
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
            for (
              var index = 0;
              index < (bill.lines.length < 10 ? 10 : bill.lines.length);
              index++
            )
              _row(index, index < bill.lines.length ? bill.lines[index] : null),
          ],
        ),
      ],
    ),
  );
  return document.save();
}

pw.TableRow _row(int index, EstimatedBillLine? line) {
  final cells = [
    '${index + 1}',
    line?.particulars ?? '',
    line == null ? '' : '${line.quantity}',
    line?.rate.toStringAsFixed(2) ?? '',
    line?.amount.toStringAsFixed(2) ?? '',
  ];
  return pw.TableRow(
    children: [
      for (var column = 0; column < cells.length; column++)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: pw.Text(
            cells[column],
            textAlign: column >= 2 ? pw.TextAlign.right : pw.TextAlign.left,
            style: const pw.TextStyle(fontSize: 10),
          ),
        ),
    ],
  );
}
