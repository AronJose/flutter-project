import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/bill_models.dart';

class ReceiptService {
  static String _pdfCurrency(String symbol) {
    // Built-in Helvetica PDF font lacks the ₹ glyph; render Rs. cleanly in PDF.
    return symbol == '₹' ? 'Rs. ' : symbol;
  }

  static Future<Uint8List> buildReceiptPdf(
    Invoice invoice, {
    String? qrData,
  }) async {
    final doc = pw.Document();
    final cur = _pdfCurrency(invoice.currencySymbol);
    String fmt(double v) => formatIndianCurrency(v, symbol: cur);

    final qrPayload = qrData ?? invoice.toFormattedText();

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.roll80,
        margin: const pw.EdgeInsets.all(12),
        build: (context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Text(
                invoice.shopName.toUpperCase(),
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              if (invoice.shopAddress.isNotEmpty)
                pw.Text(
                  invoice.shopAddress,
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(fontSize: 8),
                ),
              if (invoice.shopPhone.isNotEmpty)
                pw.Text(
                  'Ph: ${invoice.shopPhone}',
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(fontSize: 8),
                ),
              pw.SizedBox(height: 6),
              pw.Divider(thickness: 0.7),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Inv: ${invoice.invoiceNumber}',
                    style: const pw.TextStyle(fontSize: 8),
                  ),
                  pw.Text(
                    invoice.formattedDate,
                    style: const pw.TextStyle(fontSize: 7.5),
                  ),
                ],
              ),
              if (invoice.customerName.isNotEmpty)
                pw.Text(
                  'Customer: ${invoice.customerName}',
                  style: const pw.TextStyle(fontSize: 8),
                ),
              if (invoice.customerPhone.isNotEmpty)
                pw.Text(
                  'Phone: ${invoice.customerPhone}',
                  style: const pw.TextStyle(fontSize: 8),
                ),
              if (invoice.customerEmail.isNotEmpty)
                pw.Text(
                  'Email: ${invoice.customerEmail}',
                  style: const pw.TextStyle(fontSize: 8),
                ),
              pw.Divider(thickness: 0.7),
              pw.Row(
                children: [
                  pw.Expanded(
                    flex: 5,
                    child: pw.Text(
                      'ITEM',
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Text(
                      'QTY',
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.Expanded(
                    flex: 3,
                    child: pw.Text(
                      'AMOUNT',
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 4),
              ...invoice.items.map(
                (item) => pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 2),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Expanded(
                        flex: 5,
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              item.name,
                              style: const pw.TextStyle(fontSize: 8.5),
                            ),
                            if (item.brand.isNotEmpty)
                              pw.Text(
                                item.brand,
                                style: const pw.TextStyle(
                                  fontSize: 7,
                                  color: PdfColors.grey700,
                                ),
                              ),
                          ],
                        ),
                      ),
                      pw.Expanded(
                        flex: 2,
                        child: pw.Text(
                          '${item.quantity}x${item.price.toStringAsFixed(0)}',
                          textAlign: pw.TextAlign.center,
                          style: const pw.TextStyle(fontSize: 7.5),
                        ),
                      ),
                      pw.Expanded(
                        flex: 3,
                        child: pw.Text(
                          fmt(item.lineTotal),
                          textAlign: pw.TextAlign.right,
                          style: const pw.TextStyle(fontSize: 8.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              pw.Divider(thickness: 0.7),
              _totalRow('Subtotal', fmt(invoice.subtotal)),
              if (invoice.discountAmount > 0)
                _totalRow('Discount', '-${fmt(invoice.discountAmount)}'),
              if (invoice.taxRate > 0)
                _totalRow(
                  'GST (${invoice.taxRate.toStringAsFixed(0)}%)',
                  fmt(invoice.taxAmount),
                ),
              pw.SizedBox(height: 4),
              _totalRow('GRAND TOTAL', fmt(invoice.grandTotal), bold: true),
              pw.SizedBox(height: 10),
              if (qrPayload.length < 1800)
                pw.Center(
                  child: pw.BarcodeWidget(
                    barcode: pw.Barcode.qrCode(),
                    data: qrPayload,
                    width: 82,
                    height: 82,
                  ),
                ),
              pw.SizedBox(height: 6),
              pw.Text(
                'Scan QR for digital bill',
                textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'Thank you for shopping with us!',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: 8.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          );
        },
      ),
    );

    return doc.save();
  }

  static pw.Widget _totalRow(String label, String value, {bool bold = false}) {
    final style = pw.TextStyle(
      fontSize: bold ? 10 : 8.5,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: style),
          pw.Text(value, style: style),
        ],
      ),
    );
  }

  static Future<void> printReceipt(Invoice invoice, {String? qrData}) async {
    await Printing.layoutPdf(
      name: '${invoice.invoiceNumber}.pdf',
      onLayout: (_) => buildReceiptPdf(invoice, qrData: qrData),
    );
  }

  static Future<void> saveOrSharePdf(Invoice invoice, {String? qrData}) async {
    final bytes = await buildReceiptPdf(invoice, qrData: qrData);
    await Printing.sharePdf(
      bytes: bytes,
      filename: '${invoice.invoiceNumber}.pdf',
    );
  }

  static Future<void> shareReceiptText(Invoice invoice) async {
    await SharePlus.instance.share(
      ShareParams(
        text: invoice.toFormattedText(),
        subject: 'Receipt ${invoice.invoiceNumber} - ${invoice.shopName}',
      ),
    );
  }

  static Future<bool> emailReceipt(
    Invoice invoice, {
    String? overrideEmail,
  }) async {
    final to = (overrideEmail ?? invoice.customerEmail).trim();
    final subject = 'Receipt ${invoice.invoiceNumber} - ${invoice.shopName}';
    final body = invoice.toFormattedText();
    final uri = Uri(
      scheme: 'mailto',
      path: to,
      query: 'subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}',
    );
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
