import 'package:material_ui/material_ui.dart';

import '../models/bill_models.dart';
import '../services/receipt_service.dart';
import '../state/billing_controller.dart';
import '../widgets/item_editor_sheet.dart';
import 'customer_qr_screen.dart';

class BillReviewScreen extends StatefulWidget {
  final BillingController controller;

  const BillReviewScreen({super.key, required this.controller});

  @override
  State<BillReviewScreen> createState() => _BillReviewScreenState();
}

class _BillReviewScreenState extends State<BillReviewScreen> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _discountCtrl;
  bool _saving = false;
  bool _customerExpanded = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.controller.customerName);
    _emailCtrl = TextEditingController(text: widget.controller.customerEmail);
    _phoneCtrl = TextEditingController(text: widget.controller.customerPhone);
    _discountCtrl = TextEditingController(
      text: widget.controller.discount > 0
          ? widget.controller.discount.toStringAsFixed(2)
          : '',
    );
    _customerExpanded = widget.controller.customerName.isNotEmpty ||
        widget.controller.customerEmail.isNotEmpty ||
        widget.controller.customerPhone.isNotEmpty;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _discountCtrl.dispose();
    super.dispose();
  }

  void _syncCustomer() {
    widget.controller.setCustomer(
      name: _nameCtrl.text,
      email: _emailCtrl.text,
      phone: _phoneCtrl.text,
    );
  }

  Future<void> _addItem() async {
    final added = await showItemEditorSheet(
      context,
      currencySymbol: widget.controller.settings.currencySymbol,
    );
    if (added != null) {
      widget.controller.addOrUpdateItem(added);
    }
  }

  Future<void> _editItem(BillItem item) async {
    final updated = await showItemEditorSheet(
      context,
      existing: item,
      currencySymbol: widget.controller.settings.currencySymbol,
    );
    if (updated != null) {
      widget.controller.addOrUpdateItem(updated);
    }
  }

  Future<Invoice> _saveInvoice({bool showSnack = true}) async {
    _syncCustomer();
    setState(() => _saving = true);
    try {
      final inv = await widget.controller.saveCurrentInvoice();
      if (mounted && showSnack) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved invoice ${inv.invoiceNumber}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return inv;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _printBill() async {
    if (widget.controller.items.isEmpty) return;
    final invoice = await _saveInvoice(showSnack: false);
    final qrData = _buildPreferredQrData(invoice);
    try {
      await ReceiptService.printReceipt(invoice, qrData: qrData);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open print dialog: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _generateQr() async {
    if (widget.controller.items.isEmpty) return;
    final invoice = await _saveInvoice(showSnack: false);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CustomerQrScreen(
          invoice: invoice,
          settings: widget.controller.settings,
          onStartNewBill: () {
            widget.controller.startNewBill();
            Navigator.of(context).popUntil((route) => route.isFirst);
          },
        ),
      ),
    );
  }

  String _buildPreferredQrData(Invoice invoice) {
    final configured = widget.controller.settings.receiptBaseUrl.trim();
    if (configured.isNotEmpty) {
      return invoice.toQrReceiptUrl(configured);
    }
    return invoice.toFormattedText();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final missingPriceCount = ctrl.items.where((e) => e.needsPrice).length;
        return Scaffold(
          appBar: AppBar(
            title: const Text(
              'Review Bill',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            actions: [
              TextButton.icon(
                onPressed: _addItem,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add'),
              ),
            ],
          ),
          body: ctrl.items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.shopping_cart_outlined,
                        size: 56,
                        color: scheme.outline,
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'No items in this bill yet',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Text('Back to Scanner'),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        children: [
                          if (missingPriceCount > 0)
                            Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(14),
                                border:
                                    Border.all(color: const Color(0xFFF59E0B)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.warning_amber_rounded,
                                    color: Color(0xFFB45309),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      '$missingPriceCount item${missingPriceCount == 1 ? '' : 's'} need a price — tap an item to enter MRP.',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: Color(0xFF92400E),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          _buildItemsCard(ctrl, scheme),
                          const SizedBox(height: 12),
                          _buildCustomerCard(scheme),
                          const SizedBox(height: 12),
                          _buildTaxAndDiscountCard(ctrl, scheme),
                          const SizedBox(height: 12),
                          _buildTotalsCard(ctrl, scheme),
                        ],
                      ),
                    ),
                    _buildActionBar(ctrl, scheme),
                  ],
                ),
        );
      },
    );
  }

  Widget _buildItemsCard(BillingController ctrl, ColorScheme scheme) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Items (${ctrl.totalQuantity})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                if (ctrl.lastSavedInvoice != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Saved ${ctrl.lastSavedInvoice!.invoiceNumber}',
                      style: const TextStyle(
                        color: Color(0xFF047857),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: ctrl.items.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final item = ctrl.items[index];
              return InkWell(
                onTap: () => _editItem(item),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Wrap(
                              spacing: 6,
                              runSpacing: 2,
                              children: [
                                if (item.brand.isNotEmpty)
                                  Text(
                                    item.brand,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                Text(
                                  item.needsPrice
                                      ? 'Tap to set price'
                                      : '${ctrl.formatMoney(item.price)} each',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: item.needsPrice
                                        ? const Color(0xFFB45309)
                                        : scheme.onSurfaceVariant,
                                    fontWeight: item.needsPrice
                                        ? FontWeight.w700
                                        : FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                            if (item.barcode.isNotEmpty)
                              Text(
                                item.barcode,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: scheme.outline,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            ctrl.formatMoney(item.lineTotal),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _qtyButton(
                                icon: item.quantity == 1
                                    ? Icons.delete_outline
                                    : Icons.remove,
                                color: item.quantity == 1
                                    ? scheme.error
                                    : scheme.primary,
                                onTap: () => ctrl.updateQuantity(item.id, -1),
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                child: Text(
                                  '${item.quantity}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              _qtyButton(
                                icon: Icons.add,
                                color: scheme.primary,
                                onTap: () => ctrl.updateQuantity(item.id, 1),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _qtyButton({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }

  Widget _buildCustomerCard(ColorScheme scheme) {
    return Card(
      child: Column(
        children: [
          ListTile(
            onTap: () => setState(() => _customerExpanded = !_customerExpanded),
            leading: Icon(Icons.person_outline, color: scheme.primary),
            title: const Text(
              'Customer Details (for Email / Receipt)',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
            ),
            trailing: Icon(
              _customerExpanded ? Icons.expand_less : Icons.expand_more,
            ),
          ),
          if (_customerExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                children: [
                  TextField(
                    controller: _nameCtrl,
                    onChanged: (_) => _syncCustomer(),
                    decoration: const InputDecoration(
                      labelText: 'Customer Name',
                      prefixIcon: Icon(Icons.badge_outlined),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    onChanged: (_) => _syncCustomer(),
                    decoration: const InputDecoration(
                      labelText: 'Customer Email',
                      prefixIcon: Icon(Icons.email_outlined),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    onChanged: (_) => _syncCustomer(),
                    decoration: const InputDecoration(
                      labelText: 'Customer Phone',
                      prefixIcon: Icon(Icons.phone_outlined),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTaxAndDiscountCard(BillingController ctrl, ColorScheme scheme) {
    const rates = [0.0, 5.0, 12.0, 18.0];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'GST & Discount',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: rates
                  .map(
                    (rate) => ChoiceChip(
                      label: Text('${rate.toStringAsFixed(0)}% GST'),
                      selected: ctrl.taxRate == rate,
                      onSelected: (_) => ctrl.setTaxRate(rate),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _discountCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              onChanged: (v) {
                ctrl.setDiscount(double.tryParse(v.trim()) ?? 0.0);
              },
              decoration: InputDecoration(
                labelText: 'Discount (${ctrl.settings.currencySymbol})',
                prefixIcon: const Icon(Icons.discount_outlined),
                isDense: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTotalsCard(BillingController ctrl, ColorScheme scheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _summaryRow('Subtotal', ctrl.formatMoney(ctrl.subtotal)),
            if (ctrl.discountAmount > 0)
              _summaryRow(
                'Discount',
                '-${ctrl.formatMoney(ctrl.discountAmount)}',
                valueColor: const Color(0xFF059669),
              ),
            if (ctrl.taxRate > 0)
              _summaryRow(
                'GST (${ctrl.taxRate.toStringAsFixed(0)}%)',
                ctrl.formatMoney(ctrl.taxAmount),
              ),
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Grand Total',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                Text(
                  ctrl.formatMoney(ctrl.grandTotal),
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 21,
                    color: scheme.primary,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13.5)),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionBar(BillingController ctrl, ColorScheme scheme) {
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
              child: OutlinedButton.icon(
                onPressed: _saving ? null : _saveInvoice,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('Save'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _saving ? null : _printBill,
                icon: const Icon(Icons.print_outlined, size: 18),
                label: const Text('Print'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                onPressed: _saving ? null : _generateQr,
                icon: const Icon(Icons.qr_code_2_rounded, size: 20),
                label: const Text('Generate QR'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
