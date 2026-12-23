import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/bill_models.dart';
import '../services/receipt_service.dart';
import 'customer_receipt_screen.dart';

enum _QrMode { link, offlineText }

class CustomerQrScreen extends StatefulWidget {
  final Invoice invoice;
  final ShopSettings settings;
  final VoidCallback? onStartNewBill;

  const CustomerQrScreen({
    super.key,
    required this.invoice,
    required this.settings,
    this.onStartNewBill,
  });

  @override
  State<CustomerQrScreen> createState() => _CustomerQrScreenState();
}

class _CustomerQrScreenState extends State<CustomerQrScreen> {
  late _QrMode _mode;

  String? get _effectiveBaseUrl {
    final configured = widget.settings.receiptBaseUrl.trim();
    if (configured.isNotEmpty) return configured;
    if (kIsWeb) {
      final origin = Uri.base.origin;
      if (origin.startsWith('http://') || origin.startsWith('https://')) {
        return origin;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _mode = _effectiveBaseUrl != null ? _QrMode.link : _QrMode.offlineText;
  }

  String get _qrPayload {
    final base = _effectiveBaseUrl;
    if (_mode == _QrMode.link && base != null) {
      return widget.invoice.toQrReceiptUrl(base);
    }
    return widget.invoice.toFormattedText();
  }

  Future<void> _openCustomerReceipt() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CustomerReceiptScreen(
          invoice: widget.invoice,
          qrData: _qrPayload,
        ),
      ),
    );
  }

  bool _sendingEmail = false;

  Future<void> _sendEmail() async {
    String email = widget.invoice.customerEmail;
    if (email.trim().isEmpty) {
      final entered = await promptCustomerEmailDialog(context);
      if (entered == null || entered.trim().isEmpty) return;
      email = entered.trim();
    }
    setState(() => _sendingEmail = true);
    try {
      final result = await ReceiptService.sendEmailWithPdf(
        widget.invoice,
        toEmail: email,
        settings: widget.settings,
        qrData: _qrPayload,
      );
      if (!mounted) return;
      if (result == EmailDeliveryResult.sentDirect) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('PDF receipt sent directly to $email!'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Email failed: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _sendingEmail = false);
    }
  }

  Future<void> _sendWhatsApp() async {
    String phone = widget.invoice.customerPhone;
    final entered = await promptCustomerPhoneDialog(
      context,
      initialPhone: phone,
    );
    if (entered == null || entered.trim().isEmpty) return;
    phone = entered.trim();

    final receiptUrl = _qrPayload.startsWith('http') ? _qrPayload : null;
    final ok = await ReceiptService.sendWhatsAppReceipt(
      widget.invoice,
      phone,
      receiptUrl: receiptUrl,
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open WhatsApp. Check the phone number.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasLink = _effectiveBaseUrl != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Customer QR Bill',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text(
                    widget.invoice.shopName,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${widget.invoice.invoiceNumber} • ${widget.invoice.formattedDate}',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: scheme.outlineVariant,
                        width: 1.5,
                      ),
                    ),
                    child: QrImageView(
                      data: _qrPayload,
                      version: QrVersions.auto,
                      size: 220,
                      errorCorrectionLevel: QrErrorCorrectLevel.M,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Total: ${widget.invoice.formatMoney(widget.invoice.grandTotal)}',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _mode == _QrMode.link && hasLink
                        ? 'Customer scans this QR to open their digital bill with Print, Save PDF & Email options.'
                        : 'Customer scans this QR to view the full itemized bill offline on any phone camera.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (hasLink) ...[
                    const SizedBox(height: 14),
                    SegmentedButton<_QrMode>(
                      segments: const [
                        ButtonSegment(
                          value: _QrMode.link,
                          icon: Icon(Icons.link, size: 16),
                          label: Text('Web Receipt'),
                        ),
                        ButtonSegment(
                          value: _QrMode.offlineText,
                          icon: Icon(Icons.offline_pin_outlined, size: 16),
                          label: Text('Offline Text'),
                        ),
                      ],
                      selected: {_mode},
                      onSelectionChanged: (selection) =>
                          setState(() => _mode = selection.first),
                    ),
                    if (_mode == _QrMode.link) ...[
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _qrPayload),
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Receipt link copied!'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('Copy Receipt Link'),
                      ),
                    ],
                  ] else ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            color: Color(0xFF4F46E5),
                            size: 18,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'To open the Digital Receipt page (Print / Save / Email) when scanned by any phone camera, host web/receipt.html and enter its URL in Settings → Receipt Base URL.',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFF3730A3),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _openCustomerReceipt,
            icon: const Icon(Icons.receipt_outlined),
            label: const Text('Open Customer Receipt View (Print / Save / Email)'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => ReceiptService.printReceipt(
                    widget.invoice,
                    qrData: _qrPayload,
                  ),
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: const Text('Print', maxLines: 1),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => ReceiptService.saveOrSharePdf(
                    widget.invoice,
                    qrData: _qrPayload,
                  ),
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: const Text('Save', maxLines: 1),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _sendingEmail ? null : _sendEmail,
                  icon: _sendingEmail
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.email_outlined, size: 18),
                  label: Text(_sendingEmail ? 'Sending' : 'Email', maxLines: 1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _sendWhatsApp,
            icon: const Icon(
              Icons.chat_rounded,
              size: 18,
              color: Color(0xFF16A34A),
            ),
            label: const Text('Send on WhatsApp (Direct Number)'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF15803D),
              side: const BorderSide(color: Color(0xFF86EFAC)),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () => ReceiptService.shareReceiptText(widget.invoice),
            icon: const Icon(Icons.share_outlined, size: 18),
            label: const Text('Share Receipt Text'),
          ),
          if (widget.onStartNewBill != null) ...[
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: widget.onStartNewBill,
              icon: const Icon(Icons.add_shopping_cart_rounded),
              label: const Text('Start New Customer Bill'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
