import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/bill_models.dart';
import '../services/product_lookup_service.dart';
import '../state/billing_controller.dart';
import '../widgets/item_editor_sheet.dart';
import 'bill_review_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';

class ScannerScreen extends StatefulWidget {
  final BillingController controller;

  const ScannerScreen({super.key, required this.controller});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
    torchEnabled: false,
  );
  final TextEditingController _manualCtrl = TextEditingController();
  bool _torchOn = false;
  bool _cameraPaused = false;
  bool _queueExpanded = true;

  @override
  void dispose() {
    _scannerController.dispose();
    _manualCtrl.dispose();
    super.dispose();
  }

  void _onBarcodeDetect(BarcodeCapture capture) {
    if (_cameraPaused) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.trim().isNotEmpty) {
        final accepted = widget.controller.enqueueBarcode(value.trim());
        if (accepted && mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Queued barcode: ${value.trim()}'),
              duration: const Duration(milliseconds: 1100),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        break;
      }
    }
  }

  void _submitManualBarcode([String? overrideValue]) {
    final code = (overrideValue ?? _manualCtrl.text).trim();
    if (code.isEmpty) return;
    widget.controller.enqueueBarcode(code, bypassCooldown: true);
    if (overrideValue == null) {
      _manualCtrl.clear();
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _scannerController.toggleTorch();
      setState(() => _torchOn = !_torchOn);
    } catch (_) {}
  }

  Future<void> _switchCamera() async {
    try {
      await _scannerController.switchCamera();
    } catch (_) {}
  }

  Future<void> _openQueueEntryEditor(QueueEntry entry) async {
    final existing = widget.controller.findItemById(entry.itemId);
    final updated = await showItemEditorSheet(
      context,
      existing: existing,
      initialBarcode: entry.barcode,
      initialName: entry.matchedName,
      initialBrand: entry.matchedBrand,
      initialPrice: entry.matchedPrice,
      currencySymbol: widget.controller.settings.currencySymbol,
    );
    if (updated != null) {
      widget.controller.addOrUpdateItem(updated, queueEntryId: entry.id);
    }
  }

  Future<void> _openManualAdd() async {
    final added = await showItemEditorSheet(
      context,
      currencySymbol: widget.controller.settings.currencySymbol,
    );
    if (added != null) {
      widget.controller.addOrUpdateItem(added);
    }
  }

  Future<void> _goToBillReview() async {
    setState(() => _cameraPaused = true);
    try {
      await _scannerController.stop();
    } catch (_) {}
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BillReviewScreen(controller: widget.controller),
      ),
    );
    if (!mounted) return;
    setState(() => _cameraPaused = false);
    try {
      await _scannerController.start();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.qr_code_scanner_rounded,
                    color: scheme.primary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'ScanBill AI',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                      ),
                    ),
                    Text(
                      ctrl.settings.shopName,
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Saved Bills',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => HistoryScreen(controller: ctrl),
                    ),
                  );
                },
                icon: Badge(
                  isLabelVisible: ctrl.savedInvoices.isNotEmpty,
                  label: Text('${ctrl.savedInvoices.length}'),
                  child: const Icon(Icons.receipt_long_outlined),
                ),
              ),
              IconButton(
                tooltip: 'Settings',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SettingsScreen(controller: ctrl),
                    ),
                  );
                },
                icon: const Icon(Icons.settings_outlined),
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    _buildCameraCard(context, scheme),
                    const SizedBox(height: 12),
                    _buildManualEntryBar(scheme),
                    const SizedBox(height: 10),
                    _buildDemoChips(scheme),
                    const SizedBox(height: 14),
                    _buildAiQueueBotCard(context, scheme, ctrl),
                  ],
                ),
              ),
              _buildBottomCheckoutBar(context, scheme, ctrl),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCameraCard(BuildContext context, ColorScheme scheme) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 230,
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(
              controller: _scannerController,
              onDetect: _onBarcodeDetect,
              errorBuilder: (context, error) {
                return _buildCameraFallback(scheme, error.errorDetails?.message);
              },
            ),
            // Scan frame overlay
            Center(
              child: Container(
                width: 220,
                height: 120,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xFF2DD4BF).withValues(alpha: 0.9),
                    width: 2.5,
                  ),
                ),
                child: Align(
                  alignment: Alignment.center,
                  child: Container(
                    height: 2,
                    margin: const EdgeInsets.symmetric(horizontal: 14),
                    color: const Color(0xFF2DD4BF).withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
            // Top overlay controls
            Positioned(
              top: 10,
              left: 12,
              right: 12,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.center_focus_strong,
                          size: 14,
                          color: Color(0xFF5EEAD4),
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Continuous Scan ON',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      _overlayIconButton(
                        icon: _torchOn ? Icons.flash_on : Icons.flash_off,
                        onTap: _toggleTorch,
                      ),
                      const SizedBox(width: 8),
                      _overlayIconButton(
                        icon: Icons.cameraswitch_outlined,
                        onTap: _switchCamera,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Positioned(
              bottom: 10,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text(
                    'Point camera at barcode — AI Bot queues automatically',
                    style: TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _overlayIconButton({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
      ),
    );
  }

  Widget _buildCameraFallback(ColorScheme scheme, String? message) {
    return Container(
      color: const Color(0xFF0F172A),
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.videocam_off_outlined,
            color: Color(0xFF5EEAD4),
            size: 36,
          ),
          const SizedBox(height: 8),
          const Text(
            'Camera preview unavailable',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message ?? 'Allow camera permission, or type/tap a barcode below to test.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 11.5),
          ),
        ],
      ),
    );
  }

  Widget _buildManualEntryBar(ColorScheme scheme) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _manualCtrl,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submitManualBarcode(),
            decoration: InputDecoration(
              hintText: 'Enter barcode number...',
              prefixIcon: const Icon(Icons.barcode_reader, size: 20),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              suffixIcon: IconButton(
                tooltip: 'Add custom product',
                onPressed: _openManualAdd,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _submitManualBarcode,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          child: const Text('Scan'),
        ),
      ],
    );
  }

  Widget _buildDemoChips(ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Quick test barcodes (tap rapidly to test AI queue):',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: ProductLookupService.demoCatalog.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final product = ProductLookupService.demoCatalog[index];
              final shortName = product.name.split(' ').take(2).join(' ');
              return ActionChip(
                avatar: const Icon(Icons.bolt_rounded, size: 15),
                label: Text(
                  shortName,
                  style: const TextStyle(fontSize: 12),
                ),
                onPressed: () => _submitManualBarcode(product.barcode),
                visualDensity: VisualDensity.compact,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAiQueueBotCard(
    BuildContext context,
    ColorScheme scheme,
    BillingController ctrl,
  ) {
    final pending = ctrl.pendingCount;
    final attention = ctrl.needsAttentionCount;
    const botAccent = Color(0xFF4F46E5);

    String statusLabel;
    if (pending > 0) {
      statusLabel = 'Searching $pending queued item${pending == 1 ? '' : 's'}...';
    } else if (attention > 0) {
      statusLabel = '$attention item${attention == 1 ? '' : 's'} need price/details';
    } else if (ctrl.queueLog.isNotEmpty) {
      statusLabel = 'All scanned items processed!';
    } else {
      statusLabel = 'Ready — scan barcodes to start queue';
    }

    return Card(
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _queueExpanded = !_queueExpanded),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: botAccent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: pending > 0
                        ? const Padding(
                            padding: EdgeInsets.all(9),
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: botAccent,
                            ),
                          )
                        : const Icon(
                            Icons.smart_toy_rounded,
                            color: botAccent,
                            size: 22,
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'AI Lookup Bot Queue',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(width: 6),
                            if (ctrl.queueLog.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: botAccent.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '${ctrl.queueLog.length}',
                                  style: const TextStyle(
                                    color: botAccent,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: 12,
                            color: attention > 0
                                ? const Color(0xFFB45309)
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (ctrl.queueLog.isNotEmpty && pending == 0)
                    IconButton(
                      tooltip: 'Clear queue log',
                      onPressed: ctrl.clearQueueHistory,
                      icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                    ),
                  Icon(
                    _queueExpanded ? Icons.expand_less : Icons.expand_more,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_queueExpanded) ...[
            const Divider(height: 1),
            if (ctrl.queueLog.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                child: Text(
                  'Every barcode you scan joins this queue.\n'
                  'The AI Bot searches product name, brand, and price in the background so you can keep scanning without waiting.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: ctrl.queueLog.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final entry = ctrl.queueLog[index];
                  return _buildQueueTile(entry, ctrl);
                },
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildQueueTile(QueueEntry entry, BillingController ctrl) {
    Color badgeColor;
    String badgeText;
    IconData leadingIcon;

    switch (entry.status) {
      case LookupStatus.queued:
        badgeColor = const Color(0xFF64748B);
        badgeText = 'QUEUED';
        leadingIcon = Icons.schedule_rounded;
      case LookupStatus.searching:
        badgeColor = const Color(0xFF4F46E5);
        badgeText = 'SEARCHING';
        leadingIcon = Icons.travel_explore_rounded;
      case LookupStatus.found:
        badgeColor = const Color(0xFF059669);
        badgeText = 'ADDED';
        leadingIcon = Icons.check_circle_rounded;
      case LookupStatus.needsPrice:
        badgeColor = const Color(0xFFD97706);
        badgeText = 'ADD PRICE';
        leadingIcon = Icons.edit_note_rounded;
      case LookupStatus.notFound:
        badgeColor = const Color(0xFFDC2626);
        badgeText = 'NOT FOUND';
        leadingIcon = Icons.search_off_rounded;
      case LookupStatus.error:
        badgeColor = const Color(0xFFDC2626);
        badgeText = 'RETRY/EDIT';
        leadingIcon = Icons.error_outline_rounded;
    }

    final isInteractive = entry.status == LookupStatus.found ||
        entry.status == LookupStatus.needsPrice ||
        entry.status == LookupStatus.notFound ||
        entry.status == LookupStatus.error;

    return ListTile(
      dense: true,
      onTap: isInteractive ? () => _openQueueEntryEditor(entry) : null,
      leading: Icon(leadingIcon, color: badgeColor, size: 22),
      title: Text(
        entry.matchedName?.isNotEmpty == true
            ? entry.matchedName!
            : 'Barcode ${entry.barcode}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
      ),
      subtitle: Text(
        [
          if (entry.matchedBrand?.isNotEmpty == true) entry.matchedBrand!,
          entry.message,
        ].join(' • '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11.5),
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              badgeText,
              style: TextStyle(
                color: badgeColor,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          if ((entry.matchedPrice ?? 0) > 0) ...[
            const SizedBox(height: 2),
            Text(
              ctrl.formatMoney(entry.matchedPrice!),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomCheckoutBar(
    BuildContext context,
    ColorScheme scheme,
    BillingController ctrl,
  ) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${ctrl.totalQuantity} item${ctrl.totalQuantity == 1 ? '' : 's'} in bill',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    ctrl.formatMoney(ctrl.grandTotal),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: ctrl.items.isEmpty ? null : _goToBillReview,
              icon: const Icon(Icons.arrow_forward_rounded),
              label: const Text('Next • Bill'),
              style: FilledButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
