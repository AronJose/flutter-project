import 'package:material_ui/material_ui.dart';

import '../models/bill_models.dart';
import '../services/product_lookup_service.dart';
import '../state/billing_controller.dart';

class AiBotDrawer extends StatelessWidget {
  final BillingController controller;
  final Future<void> Function(QueueEntry entry) onEditEntry;

  const AiBotDrawer({
    super.key,
    required this.controller,
    required this.onEditEntry,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const botAccent = Color(0xFF4F46E5);
    return Drawer(
      width: (MediaQuery.of(context).size.width * 0.86).clamp(290.0, 380.0),
      backgroundColor: const Color(0xFFF8FAFC),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final pending = controller.pendingCount;
            final attention = controller.needsAttentionCount;
            final entries = controller.queueLog;

            String subtitle;
            if (pending > 0) {
              subtitle = 'Searching $pending item${pending == 1 ? '' : 's'}...';
            } else if (attention > 0) {
              subtitle =
                  '$attention item${attention == 1 ? '' : 's'} need price';
            } else if (entries.isNotEmpty) {
              subtitle =
                  '${controller.items.length} unique • ${controller.totalQuantity} qty';
            } else {
              subtitle = 'Idle — scan a barcode';
            }

            return Column(
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      bottom: BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: botAccent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: pending > 0
                            ? const Padding(
                                padding: EdgeInsets.all(10),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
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
                            const Text(
                              'AI Side Bot',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 16,
                              ),
                            ),
                            Text(
                              subtitle,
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
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: entries.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.smart_toy_outlined,
                                  size: 46,
                                  color: botAccent.withValues(alpha: 0.45),
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  'AI Bot is ready',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Scan any barcode and I will look up the exact product name, brand, and price in the background.\n\nEach product stays in one row — repeats only update quantity.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: scheme.onSurfaceVariant,
                                    height: 1.45,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: entries.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            return _QueueCard(
                              entry: entries[index],
                              controller: controller,
                              onEdit: () => onEditEntry(entries[index]),
                            );
                          },
                        ),
                ),
                if (entries.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(
                        top: BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Total: ${controller.formatMoney(controller.grandTotal)}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        if (pending == 0)
                          TextButton.icon(
                            onPressed: controller.clearQueueHistory,
                            icon: const Icon(
                              Icons.cleaning_services_outlined,
                              size: 16,
                            ),
                            label: const Text('Clear'),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _QueueCard extends StatelessWidget {
  final QueueEntry entry;
  final BillingController controller;
  final VoidCallback onEdit;

  const _QueueCard({
    required this.entry,
    required this.controller,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Color badgeColor;
    String badgeText;
    IconData icon;

    switch (entry.status) {
      case LookupStatus.queued:
        badgeColor = const Color(0xFF64748B);
        badgeText = 'QUEUED';
        icon = Icons.schedule_rounded;
      case LookupStatus.searching:
        badgeColor = const Color(0xFF4F46E5);
        badgeText = 'SEARCHING';
        icon = Icons.travel_explore_rounded;
      case LookupStatus.found:
        badgeColor = const Color(0xFF059669);
        badgeText = entry.isQuantityUpdate ? 'QTY ${entry.quantity}' : 'ADDED';
        icon = Icons.check_circle_rounded;
      case LookupStatus.needsPrice:
        badgeColor = const Color(0xFFD97706);
        badgeText = 'SET PRICE';
        icon = Icons.edit_note_rounded;
      case LookupStatus.notFound:
        badgeColor = const Color(0xFFDC2626);
        badgeText = 'NOT FOUND';
        icon = Icons.search_off_rounded;
      case LookupStatus.error:
        badgeColor = const Color(0xFFDC2626);
        badgeText = 'RETRY';
        icon = Icons.error_outline_rounded;
    }

    final isSearching = entry.status == LookupStatus.queued ||
        entry.status == LookupStatus.searching;
    final hasPrice = (entry.matchedPrice ?? 0) > 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: badgeColor, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.matchedName?.isNotEmpty == true
                            ? entry.matchedName!
                            : 'Barcode ${entry.barcode}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (entry.matchedBrand?.isNotEmpty == true)
                            entry.matchedBrand!,
                          entry.message,
                        ].join(' • '),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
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
                    if (hasPrice) ...[
                      const SizedBox(height: 3),
                      Text(
                        entry.quantity > 1
                            ? '${entry.quantity}× ${controller.formatMoney(entry.matchedPrice!)}'
                            : controller.formatMoney(entry.matchedPrice!),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
            if (!isSearching) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 14),
                    label: Text(hasPrice ? 'Edit' : 'Set Price'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopupMenuButton<String>(
                    tooltip: 'Check Indian MRP online',
                    onSelected: (choice) {
                      switch (choice) {
                        case 'google':
                          ProductLookupService.openGooglePriceSearch(
                            barcode: entry.barcode,
                            name: entry.matchedName,
                            brand: entry.matchedBrand,
                          );
                        case 'official':
                          ProductLookupService.openOfficialSiteSearch(
                            barcode: entry.barcode,
                            name: entry.matchedName,
                            brand: entry.matchedBrand,
                          );
                        case 'amazon':
                          ProductLookupService.openAmazonIndiaSearch(
                            name: entry.matchedName,
                            brand: entry.matchedBrand,
                          );
                        case 'flipkart':
                          ProductLookupService.openFlipkartSearch(
                            name: entry.matchedName,
                            brand: entry.matchedBrand,
                          );
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'google',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.travel_explore_rounded, size: 18),
                          title: Text('Google India MRP'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'official',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.language_rounded, size: 18),
                          title: Text('Official Site'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'amazon',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.shopping_bag_outlined, size: 18),
                          title: Text('Amazon.in'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'flipkart',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.storefront_outlined, size: 18),
                          title: Text('Flipkart'),
                        ),
                      ),
                    ],
                    child: IgnorePointer(
                      child: OutlinedButton.icon(
                        onPressed: () {},
                        icon: const Icon(Icons.travel_explore_rounded, size: 14),
                        label: const Text('Check Price'),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          textStyle: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (entry.itemId != null)
                    IconButton(
                      tooltip: 'Add +1 Qty',
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          controller.updateQuantity(entry.itemId!, 1),
                      icon: Icon(
                        Icons.add_circle_outline,
                        size: 20,
                        color: scheme.primary,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
