import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../models/bill_models.dart';
import '../services/packet_ocr_service.dart';
import '../services/product_lookup_service.dart';

Future<BillItem?> showItemEditorSheet(
  BuildContext context, {
  BillItem? existing,
  String? initialBarcode,
  String? initialName,
  String? initialBrand,
  double? initialPrice,
  String currencySymbol = '₹',
}) {
  return showModalBottomSheet<BillItem>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _ItemEditorForm(
      existing: existing,
      initialBarcode: initialBarcode,
      initialName: initialName,
      initialBrand: initialBrand,
      initialPrice: initialPrice,
      currencySymbol: currencySymbol,
    ),
  );
}

class _ItemEditorForm extends StatefulWidget {
  final BillItem? existing;
  final String? initialBarcode;
  final String? initialName;
  final String? initialBrand;
  final double? initialPrice;
  final String currencySymbol;

  const _ItemEditorForm({
    this.existing,
    this.initialBarcode,
    this.initialName,
    this.initialBrand,
    this.initialPrice,
    required this.currencySymbol,
  });

  @override
  State<_ItemEditorForm> createState() => _ItemEditorFormState();
}

class _ItemEditorFormState extends State<_ItemEditorForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _barcodeCtrl;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _brandCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _qtyCtrl;

  @override
  void initState() {
    super.initState();
    _barcodeCtrl = TextEditingController(
      text: widget.existing?.barcode ?? widget.initialBarcode ?? '',
    );
    _nameCtrl = TextEditingController(
      text: widget.existing?.name ?? widget.initialName ?? '',
    );
    _brandCtrl = TextEditingController(
      text: widget.existing?.brand ?? widget.initialBrand ?? '',
    );
    final price = widget.existing?.price ?? widget.initialPrice ?? 0.0;
    _priceCtrl = TextEditingController(
      text: price > 0 ? price.toStringAsFixed(2) : '',
    );
    _qtyCtrl = TextEditingController(
      text: (widget.existing?.quantity ?? 1).toString(),
    );
  }

  @override
  void dispose() {
    _barcodeCtrl.dispose();
    _nameCtrl.dispose();
    _brandCtrl.dispose();
    _priceCtrl.dispose();
    _qtyCtrl.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final price = double.tryParse(_priceCtrl.text.trim()) ?? 0.0;
    final qty = int.tryParse(_qtyCtrl.text.trim()) ?? 1;
    final id = widget.existing?.id ??
        'item_${DateTime.now().microsecondsSinceEpoch}';
    Navigator.of(context).pop(
      BillItem(
        id: id,
        barcode: _barcodeCtrl.text.trim(),
        name: _nameCtrl.text.trim(),
        brand: _brandCtrl.text.trim(),
        price: price,
        quantity: qty < 1 ? 1 : qty,
        source: widget.existing?.source ?? 'Manual',
        imageUrl: widget.existing?.imageUrl,
      ),
    );
  }

  bool _scanningPacket = false;

  Future<void> _scanPacket() async {
    setState(() => _scanningPacket = true);
    try {
      final result = await PacketOcrService.scanPacketFromCamera();
      if (!mounted || result == null) return;
      if (result.name.isNotEmpty) {
        _nameCtrl.text = result.name;
      }
      if (result.price > 0) {
        _priceCtrl.text = result.price.toStringAsFixed(2);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.hasAnyData
                ? 'Scanned packet! Please verify Name & MRP.'
                : 'No clear text found. Try closer lighting on the MRP label.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Packet scan failed: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _scanningPacket = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final isEditing = widget.existing != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      isEditing ? 'Edit Product' : 'Add Product',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  if (!kIsWeb)
                    FilledButton.tonalIcon(
                      onPressed: _scanningPacket ? null : _scanPacket,
                      icon: _scanningPacket
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.document_scanner_outlined, size: 17),
                      label: Text(_scanningPacket ? 'Reading...' : 'Scan Packet'),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Product Name *',
                  prefixIcon: Icon(Icons.inventory_2_outlined),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter product name' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _brandCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Brand',
                  prefixIcon: Icon(Icons.branding_watermark_outlined),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: _priceCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: 'Indian MRP (${widget.currencySymbol}) *',
                        prefixIcon: const Icon(Icons.currency_rupee),
                      ),
                      validator: (v) {
                        final parsed = double.tryParse((v ?? '').trim());
                        if (parsed == null || parsed <= 0) {
                          return 'Enter valid price';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _qtyCtrl,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Qty',
                        prefixIcon: Icon(Icons.numbers),
                      ),
                      validator: (v) {
                        final parsed = int.tryParse((v ?? '').trim());
                        if (parsed == null || parsed < 1) return 'Min 1';
                        return null;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _barcodeCtrl,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Barcode (optional)',
                  prefixIcon: Icon(Icons.qr_code_scanner),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Check Indian MRP (₹):',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.travel_explore_rounded, size: 15),
                    label: const Text('Google India'),
                    onPressed: () => ProductLookupService.openGooglePriceSearch(
                      barcode: _barcodeCtrl.text.trim(),
                      name: _nameCtrl.text.trim(),
                      brand: _brandCtrl.text.trim(),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.language_rounded, size: 15),
                    label: const Text('Official Site'),
                    onPressed: () => ProductLookupService.openOfficialSiteSearch(
                      barcode: _barcodeCtrl.text.trim(),
                      name: _nameCtrl.text.trim(),
                      brand: _brandCtrl.text.trim(),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.shopping_bag_outlined, size: 15),
                    label: const Text('Amazon.in'),
                    onPressed: () => ProductLookupService.openAmazonIndiaSearch(
                      name: _nameCtrl.text.trim(),
                      brand: _brandCtrl.text.trim(),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.storefront_outlined, size: 15),
                    label: const Text('Flipkart'),
                    onPressed: () => ProductLookupService.openFlipkartSearch(
                      name: _nameCtrl.text.trim(),
                      brand: _brandCtrl.text.trim(),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.check_rounded),
                label: Text(isEditing ? 'Update Item' : 'Add to Bill'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
