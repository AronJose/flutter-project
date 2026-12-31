import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/bill_models.dart';
import '../services/gemini_vision_service.dart';
import '../services/packet_ocr_service.dart';
import '../services/product_lookup_service.dart';
import '../state/billing_controller.dart';
import '../widgets/ai_bot_drawer.dart';
import '../widgets/item_editor_sheet.dart';
import 'bill_review_screen.dart';
import 'guided_packet_scan_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';

class ScannerScreen extends StatefulWidget {
  final BillingController controller;

  const ScannerScreen({super.key, required this.controller});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
    torchEnabled: false,
  );
  final TextEditingController _manualCtrl = TextEditingController();

  bool _torchOn = false;
  bool _cameraPaused = false;
  bool _cameraUnavailable = false;
  String _searchQuery = '';

  /// One-shot scan gate: once the camera scans a barcode, it locks until the
  /// user sees the success result and taps "Scan Next" (prevents continuous spam).
  String? _gatedEntryId;
  LookupStatus? _lastFeedbackStatus;
  int? _lastFeedbackQty;
  String? _lastFeedbackEntryId;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerUpdated);
    _manualCtrl.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerUpdated);
    _manualCtrl.removeListener(_onSearchChanged);
    _scannerController.dispose();
    _manualCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final next = _manualCtrl.text.trim();
    if (next != _searchQuery && mounted) {
      setState(() => _searchQuery = next);
    }
  }

  void _onControllerUpdated() {
    final gatedId = _gatedEntryId;
    if (gatedId == null) return;
    final entry = widget.controller.findQueueEntryById(gatedId);
    if (entry == null) return;

    final isDone = entry.status == LookupStatus.found ||
        entry.status == LookupStatus.needsPrice ||
        entry.status == LookupStatus.notFound ||
        entry.status == LookupStatus.error;

    if (isDone &&
        (_lastFeedbackEntryId != entry.id ||
            _lastFeedbackStatus != entry.status ||
            _lastFeedbackQty != entry.quantity)) {
      _lastFeedbackEntryId = entry.id;
      _lastFeedbackStatus = entry.status;
      _lastFeedbackQty = entry.quantity;
      _playScanFeedback(success: entry.status == LookupStatus.found);

      // Automatically open guided live camera wizard when barcode has no online data.
      if (!kIsWeb &&
          entry.status == LookupStatus.notFound &&
          _autoGuidedEntryId != entry.id &&
          !_cameraPaused) {
        _autoGuidedEntryId = entry.id;
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Barcode data not found — opening guided packet camera...',
            ),
            duration: Duration(milliseconds: 1400),
            behavior: SnackBarBehavior.floating,
          ),
        );
        Future<void>.delayed(const Duration(milliseconds: 950), () {
          if (mounted && _gatedEntryId == entry.id && !_cameraPaused) {
            _openGuidedPacketScan(entry);
          }
        });
      }
    }
  }

  String? _autoGuidedEntryId;

  Future<void> _openGuidedPacketScan(QueueEntry entry) async {
    if (_cameraPaused) return;
    setState(() => _cameraPaused = true);
    try {
      await _scannerController.stop();
    } catch (_) {}
    if (!mounted) return;

    PacketScanResult? scanned;
    try {
      scanned = await Navigator.of(context).push<PacketScanResult>(
        MaterialPageRoute(
          builder: (_) => GuidedPacketScanScreen(
            barcode: entry.barcode,
            initialName: entry.matchedName,
            initialPrice: entry.matchedPrice,
            currencySymbol: widget.controller.settings.currencySymbol,
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _cameraPaused = false);
        try {
          await _scannerController.start();
        } catch (_) {}
      }
    }

    if (!mounted || scanned == null) return;

    final fullName = scanned.fullName.isNotEmpty
        ? scanned.fullName
        : (entry.matchedName ?? '');
    final price = scanned.price > 0 ? scanned.price : (entry.matchedPrice ?? 0.0);

    // If both name and MRP were read cleanly, save immediately to bill + local catalog!
    if (fullName.isNotEmpty && price > 0) {
      final existing = widget.controller.findItemById(entry.itemId);
      final item = BillItem(
        id: existing?.id ?? 'item_${DateTime.now().microsecondsSinceEpoch}',
        barcode: entry.barcode,
        name: fullName,
        brand: entry.matchedBrand ?? '',
        price: price,
        quantity: existing?.quantity ?? 1,
        source: 'Packet Scan',
      );
      widget.controller.addOrUpdateItem(item, queueEntryId: entry.id);
      _unlockNextScan();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved "$fullName" (${widget.controller.formatMoney(price)}) for future scans!',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Otherwise open the editor pre-filled with whatever was captured.
    final existing = widget.controller.findItemById(entry.itemId);
    final updated = await showItemEditorSheet(
      context,
      existing: existing,
      initialBarcode: entry.barcode,
      initialName: fullName,
      initialBrand: entry.matchedBrand,
      initialPrice: price,
      currencySymbol: widget.controller.settings.currencySymbol,
    );
    if (updated != null) {
      widget.controller.addOrUpdateItem(updated, queueEntryId: entry.id);
      _unlockNextScan();
    }
  }

  /// Directly analyzes a product packet/label with NO barcode using the guided live camera.
  Future<void> _scanProductWithoutBarcode() async {
    if (kIsWeb) {
      await _openManualAdd();
      return;
    }
    if (_cameraPaused) return;
    setState(() => _cameraPaused = true);
    try {
      await _scannerController.stop();
    } catch (_) {}
    if (!mounted) return;

    PacketScanResult? scanned;
    try {
      if (widget.controller.settings.hasGeminiConfig) {
        try {
          scanned = await GeminiVisionService.captureAndAnalyze(
            apiKey: widget.controller.settings.geminiApiKey,
          );
          if (scanned == null) return;
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Gemini scan unavailable ($e) — using offline OCR'),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        }
      }
      if (scanned == null && mounted) {
        scanned = await Navigator.of(context).push<PacketScanResult>(
          MaterialPageRoute(
            builder: (_) => GuidedPacketScanScreen(
              barcode: '',
              currencySymbol: widget.controller.settings.currencySymbol,
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _cameraPaused = false);
        try {
          await _scannerController.start();
        } catch (_) {}
      }
    }

    if (!mounted || scanned == null) return;
    final fullName = scanned.fullName;
    final price = scanned.price;

    if (fullName.isNotEmpty && price > 0) {
      final item = BillItem(
        id: 'item_${DateTime.now().microsecondsSinceEpoch}',
        barcode: '',
        name: fullName,
        brand: '',
        price: price,
        quantity: 1,
        source: 'Product Camera',
      );
      widget.controller.addOrUpdateItem(item);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Added "$fullName" (${widget.controller.formatMoney(price)})!',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final added = await showItemEditorSheet(
      context,
      initialName: fullName,
      initialPrice: price,
      currencySymbol: widget.controller.settings.currencySymbol,
    );
    if (added != null) {
      widget.controller.addOrUpdateItem(added);
    }
  }

  void _playScanFeedback({required bool success}) {
    if (success) {
      HapticFeedback.mediumImpact();
      SystemSound.play(SystemSoundType.click);
    } else {
      HapticFeedback.heavyImpact();
    }
  }

  void _onBarcodeDetect(BarcodeCapture capture) {
    if (_cameraPaused || _gatedEntryId != null) return;

    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.trim().isNotEmpty) {
        final code = value.trim();
        final result = widget.controller.enqueueBarcode(code);
        if (!result.accepted || result.entryId == null) continue;

        HapticFeedback.selectionClick();
        setState(() {
          _gatedEntryId = result.entryId;
          _lastFeedbackEntryId = null;
          _lastFeedbackStatus = null;
          _lastFeedbackQty = null;
        });

        if (result.outcome == EnqueueOutcome.quantityUpdated) {
          _lastFeedbackEntryId = result.entryId;
          _lastFeedbackStatus = LookupStatus.found;
          _lastFeedbackQty = result.quantity;
          _playScanFeedback(success: true);
        }

        if (mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(result.message),
              duration: const Duration(milliseconds: 1400),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        break;
      }
    }
  }

  void _unlockNextScan() {
    setState(() {
      _gatedEntryId = null;
      _lastFeedbackEntryId = null;
      _lastFeedbackStatus = null;
      _lastFeedbackQty = null;
    });
  }

  void _incrementGatedItem(QueueEntry entry) {
    final result = widget.controller.enqueueBarcode(
      entry.barcode,
      incrementIfPending: true,
    );
    if (result.accepted && result.entryId != null) {
      setState(() {
        _gatedEntryId = result.entryId;
        _lastFeedbackEntryId = result.entryId;
        _lastFeedbackStatus = LookupStatus.found;
        _lastFeedbackQty = result.quantity;
      });
      _playScanFeedback(success: true);
    }
  }

  void _submitManualBarcode([String? overrideValue]) {
    final code = (overrideValue ?? _manualCtrl.text).trim();
    if (code.isEmpty) return;
    final result = widget.controller.enqueueBarcode(code);
    if (overrideValue == null) {
      _manualCtrl.clear();
    }
    if (result.accepted && mounted) {
      if (result.outcome == EnqueueOutcome.quantityUpdated) {
        _playScanFeedback(success: true);
      } else {
        HapticFeedback.selectionClick();
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message),
          duration: const Duration(milliseconds: 1300),
          behavior: SnackBarBehavior.floating,
        ),
      );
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
      initialBarcode:
          RegExp(r'^\d+$').hasMatch(_searchQuery) ? _searchQuery : null,
      initialName:
          _searchQuery.isNotEmpty && !RegExp(r'^\d+$').hasMatch(_searchQuery)
              ? _searchQuery
              : null,
      currencySymbol: widget.controller.settings.currencySymbol,
    );
    if (added != null) {
      widget.controller.addOrUpdateItem(added);
      _manualCtrl.clear();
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
    setState(() {
      _cameraPaused = false;
      _gatedEntryId = null;
      _lastFeedbackEntryId = null;
      _lastFeedbackStatus = null;
      _lastFeedbackQty = null;
    });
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
        final gatedEntry = ctrl.findQueueEntryById(_gatedEntryId);
        final latestEntry = ctrl.queueLog.isNotEmpty ? ctrl.queueLog.first : null;
        return Scaffold(
          key: _scaffoldKey,
          endDrawer: AiBotDrawer(
            controller: ctrl,
            onEditEntry: _openQueueEntryEditor,
          ),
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
          body: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                      children: [
                        _buildCameraCard(context, scheme, ctrl, gatedEntry),
                        const SizedBox(height: 12),
                        _buildManualEntryBar(scheme),
                        const SizedBox(height: 12),
                        _buildMostSellingSuggestions(scheme, ctrl),
                        if (latestEntry != null) ...[
                          const SizedBox(height: 12),
                          _buildLatestScanPill(latestEntry, ctrl, scheme),
                        ],
                      ],
                    ),
                  ),
                  _buildBottomCheckoutBar(context, scheme, ctrl),
                ],
              ),
              // Floating AI Side Bot handle anchored on the right edge
              Positioned(
                right: 0,
                top: 265,
                child: _buildFloatingSideBotTab(ctrl),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFloatingSideBotTab(BillingController ctrl) {
    const botAccent = Color(0xFF4F46E5);
    final pending = ctrl.pendingCount;
    final attention = ctrl.needsAttentionCount;
    final total = ctrl.queueLog.length;

    return Material(
      color: botAccent,
      elevation: 6,
      shadowColor: botAccent.withValues(alpha: 0.45),
      borderRadius: const BorderRadius.horizontal(left: Radius.circular(24)),
      child: InkWell(
        onTap: () => _scaffoldKey.currentState?.openEndDrawer(),
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  if (pending > 0)
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  else
                    const Icon(
                      Icons.smart_toy_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  if (attention > 0)
                    Positioned(
                      right: -3,
                      top: -3,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFBBF24),
                          shape: BoxShape.circle,
                          border: Border.all(color: botAccent, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 6),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'AI Bot',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 11,
                      height: 1.1,
                    ),
                  ),
                  Text(
                    pending > 0
                        ? '$pending live'
                        : total > 0
                            ? '$total item${total == 1 ? '' : 's'}'
                            : 'Queue',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 9.5,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLatestScanPill(
    QueueEntry entry,
    BillingController ctrl,
    ColorScheme scheme,
  ) {
    final hasPrice = (entry.matchedPrice ?? 0) > 0;
    final isSearching = entry.status == LookupStatus.queued ||
        entry.status == LookupStatus.searching;
    final Color statusColor = isSearching
        ? const Color(0xFF4F46E5)
        : entry.status == LookupStatus.found
            ? const Color(0xFF059669)
            : entry.status == LookupStatus.needsPrice
                ? const Color(0xFFD97706)
                : const Color(0xFFDC2626);

    return Card(
      child: InkWell(
        onTap: () => _scaffoldKey.currentState?.openEndDrawer(),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.matchedName?.isNotEmpty == true
                          ? entry.matchedName!
                          : 'Barcode ${entry.barcode}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      isSearching
                          ? 'Looking up exact name & price...'
                          : [
                              if (hasPrice)
                                ctrl.formatMoney(entry.matchedPrice!),
                              'Qty ${entry.quantity}',
                              if (!hasPrice) 'Needs price',
                            ].join(' • '),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: hasPrice
                            ? scheme.onSurfaceVariant
                            : const Color(0xFFB45309),
                      ),
                    ),
                  ],
                ),
              ),
              if (!isSearching) ...[
                IconButton(
                  tooltip: 'Search Price on Google',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    ProductLookupService.openGooglePriceSearch(
                      barcode: entry.barcode,
                      name: entry.matchedName,
                      brand: entry.matchedBrand,
                    );
                  },
                  icon: const Icon(Icons.travel_explore_rounded, size: 19),
                ),
                IconButton(
                  tooltip: 'Edit Name / Price',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _openQueueEntryEditor(entry),
                  icon: const Icon(Icons.edit_outlined, size: 19),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCameraCard(
    BuildContext context,
    ColorScheme scheme,
    BillingController ctrl,
    QueueEntry? gatedEntry,
  ) {
    final isLocked = gatedEntry != null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Container(
        height: 310,
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(
              controller: _scannerController,
              onDetect: _onBarcodeDetect,
              errorBuilder: (context, error) {
                if (!_cameraUnavailable) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && !_cameraUnavailable) {
                      setState(() => _cameraUnavailable = true);
                    }
                  });
                }
                return _buildCameraFallback(error.errorDetails?.message);
              },
            ),
            if (!_cameraUnavailable && !isLocked)
              Center(
                child: Container(
                  width: 235,
                  height: 135,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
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
            if (!isLocked)
              Positioned(
                top: 12,
                left: 12,
                right: 12,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.verified_user_outlined,
                            size: 14,
                            color: Color(0xFF5EEAD4),
                          ),
                          SizedBox(width: 6),
                          Text(
                            'One-Shot Lock ON',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!_cameraUnavailable)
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
            if (!_cameraUnavailable && !isLocked)
              Positioned(
                bottom: 12,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Text(
                      'One-shot scan • Confirms before next',
                      style: TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
              ),
            if (isLocked) _buildScanGateOverlay(gatedEntry, ctrl),
          ],
        ),
      ),
    );
  }

  Widget _buildScanGateOverlay(QueueEntry entry, BillingController ctrl) {
    final isLoading = entry.status == LookupStatus.queued ||
        entry.status == LookupStatus.searching;
    final isSuccess = entry.status == LookupStatus.found;
    final isNeedsPrice = entry.status == LookupStatus.needsPrice;

    final Color accent;
    final IconData icon;
    final String heading;
    if (isLoading) {
      accent = const Color(0xFF818CF8);
      icon = Icons.travel_explore_rounded;
      heading = 'Looking up barcode...';
    } else if (isSuccess) {
      accent = const Color(0xFF10B981);
      icon = Icons.check_circle_rounded;
      heading = entry.isQuantityUpdate
          ? 'Same Product • Qty Updated!'
          : 'Scan Success • Added!';
    } else if (isNeedsPrice) {
      accent = const Color(0xFFF59E0B);
      icon = Icons.edit_note_rounded;
      heading = 'Found! Enter Price';
    } else {
      accent = const Color(0xFFEF4444);
      icon = Icons.search_off_rounded;
      heading = 'Not Found Online';
    }

    return Container(
      color: const Color(0xEB0F172A),
      padding: const EdgeInsets.all(18),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (isLoading)
            const SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: Color(0xFF818CF8),
              ),
            )
          else
            Icon(icon, color: accent, size: 44),
          const SizedBox(height: 8),
          Text(
            heading,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: accent,
              fontWeight: FontWeight.w800,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            entry.matchedName?.isNotEmpty == true
                ? entry.matchedName!
                : 'Barcode ${entry.barcode}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 14.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            isLoading
                ? 'Camera paused so no duplicates are created.'
                : [
                    if (entry.matchedBrand?.isNotEmpty == true)
                      entry.matchedBrand!,
                    if ((entry.matchedPrice ?? 0) > 0)
                      ctrl.formatMoney(entry.matchedPrice!),
                    'Qty: ${entry.quantity}',
                  ].join(' • '),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (isSuccess)
                OutlinedButton.icon(
                  onPressed: () => _incrementGatedItem(entry),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('+1 Qty'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              if (!isLoading) ...[
                if (!kIsWeb && !isSuccess)
                  OutlinedButton.icon(
                    onPressed: () => _openGuidedPacketScan(entry),
                    icon: const Icon(Icons.document_scanner_outlined, size: 17),
                    label: const Text('Scan Packet'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _openQueueEntryEditor(entry),
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  label: const Text('Edit'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    ProductLookupService.openGooglePriceSearch(
                      barcode: entry.barcode,
                      name: entry.matchedName,
                      brand: entry.matchedBrand,
                    );
                  },
                  icon: const Icon(Icons.travel_explore_rounded, size: 17),
                  label: const Text('Google'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
              FilledButton.icon(
                onPressed: _unlockNextScan,
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                label: Text(isLoading ? 'Cancel' : 'Scan Next'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                ),
              ),
            ],
          ),
        ],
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

  Widget _buildCameraFallback(String? message) {
    return Container(
      color: const Color(0xFF0F172A),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.videocam_off_outlined,
            color: Color(0xFF5EEAD4),
            size: 40,
          ),
          const SizedBox(height: 10),
          const Text(
            'Camera preview unavailable',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message ??
                'Allow camera permission, or enter/tap a suggestion below.',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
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
              hintText: 'Enter barcode or search product...',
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

  Widget _buildMostSellingSuggestions(
    ColorScheme scheme,
    BillingController ctrl,
  ) {
    final suggestions = ctrl.suggestedProducts(query: _searchQuery, limit: 8);
    final isTyping = _searchQuery.isNotEmpty;
    final headerText = isTyping
        ? 'Matching suggestions'
        : ctrl.hasRealSalesHistory
            ? 'Most selling in your store'
            : 'Popular suggestions (auto-updates from your sales)';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              isTyping
                  ? Icons.manage_search_rounded
                  : Icons.local_fire_department_rounded,
              size: 15,
              color: isTyping ? scheme.primary : const Color(0xFFEA580C),
            ),
            const SizedBox(width: 5),
            Text(
              headerText,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: suggestions.length + (isTyping ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              if (isTyping && index == suggestions.length) {
                return ActionChip(
                  avatar: const Icon(Icons.travel_explore_rounded, size: 15),
                  label: Text(
                    'Google: "$_searchQuery"',
                    style: const TextStyle(fontSize: 12),
                  ),
                  onPressed: () {
                    ProductLookupService.openGooglePriceSearch(
                      name: _searchQuery,
                    );
                  },
                  visualDensity: VisualDensity.compact,
                );
              }
              final product = suggestions[index];
              final label = product.soldCount > 0
                  ? '${product.name} • ${product.soldCount}×'
                  : product.name;
              return ActionChip(
                avatar: Icon(
                  product.soldCount > 0
                      ? Icons.trending_up_rounded
                      : Icons.bolt_rounded,
                  size: 15,
                ),
                label: Text(
                  label,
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
                    '${ctrl.items.length} item${ctrl.items.length == 1 ? '' : 's'} • ${ctrl.totalQuantity} qty',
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
            IconButton.filledTonal(
              tooltip: 'Scan product without barcode (Camera AI)',
              onPressed: _scanProductWithoutBarcode,
              style: IconButton.styleFrom(
                padding: const EdgeInsets.all(13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.camera_alt_outlined, size: 22),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: ctrl.items.isEmpty ? null : _goToBillReview,
              icon: const Icon(Icons.arrow_forward_rounded),
              label: const Text('Next • Bill'),
              style: FilledButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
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
