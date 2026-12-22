import 'package:material_ui/material_ui.dart';

import '../models/bill_models.dart';
import '../state/billing_controller.dart';
import 'customer_qr_screen.dart';
import 'customer_receipt_screen.dart';

class HistoryScreen extends StatelessWidget {
  final BillingController controller;

  const HistoryScreen({super.key, required this.controller});

  Future<void> _confirmDelete(BuildContext context, Invoice invoice) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Saved Bill?'),
        content: Text('Remove invoice ${invoice.invoiceNumber}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteInvoice(invoice.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final bills = controller.savedInvoices;
        return Scaffold(
          appBar: AppBar(
            title: const Text(
              'Saved Bills',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          body: bills.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.receipt_long_outlined,
                        size: 56,
                        color: scheme.outline,
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'No saved bills yet',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Bills you save, print, or share as QR will appear here.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: bills.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final inv = bills[index];
                    return Card(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  CustomerReceiptScreen(invoice: inv),
                            ),
                          );
                        },
                        title: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              inv.invoiceNumber,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              inv.formatMoney(inv.grandTotal),
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                                color: scheme.primary,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 3),
                            Text(
                              '${inv.formattedDate} • ${inv.totalQuantity} item${inv.totalQuantity == 1 ? '' : 's'}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            if (inv.customerName.isNotEmpty ||
                                inv.customerEmail.isNotEmpty)
                              Text(
                                [
                                  if (inv.customerName.isNotEmpty)
                                    inv.customerName,
                                  if (inv.customerEmail.isNotEmpty)
                                    inv.customerEmail,
                                ].join(' • '),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => CustomerQrScreen(
                                          invoice: inv,
                                          settings: controller.settings,
                                        ),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.qr_code_2, size: 16),
                                  label: const Text('QR'),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton.icon(
                                  onPressed: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            CustomerReceiptScreen(invoice: inv),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.print_outlined, size: 16),
                                  label: const Text('View/Print'),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                                const Spacer(),
                                IconButton(
                                  tooltip: 'Delete bill',
                                  onPressed: () => _confirmDelete(context, inv),
                                  icon: Icon(
                                    Icons.delete_outline,
                                    color: scheme.error,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}
