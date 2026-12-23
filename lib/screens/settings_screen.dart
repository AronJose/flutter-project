import 'package:material_ui/material_ui.dart';

import '../models/bill_models.dart';
import '../state/billing_controller.dart';

class SettingsScreen extends StatefulWidget {
  final BillingController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _shopNameCtrl;
  late final TextEditingController _shopAddressCtrl;
  late final TextEditingController _shopPhoneCtrl;
  late final TextEditingController _currencyCtrl;
  late final TextEditingController _receiptUrlCtrl;
  late final TextEditingController _googleKeyCtrl;
  late final TextEditingController _googleCseCtrl;
  late final TextEditingController _smtpEmailCtrl;
  late final TextEditingController _smtpPasswordCtrl;
  late double _defaultTaxRate;

  @override
  void initState() {
    super.initState();
    final s = widget.controller.settings;
    _shopNameCtrl = TextEditingController(text: s.shopName);
    _shopAddressCtrl = TextEditingController(text: s.shopAddress);
    _shopPhoneCtrl = TextEditingController(text: s.shopPhone);
    _currencyCtrl = TextEditingController(text: s.currencySymbol);
    _receiptUrlCtrl = TextEditingController(text: s.receiptBaseUrl);
    _googleKeyCtrl = TextEditingController(text: s.googleApiKey);
    _googleCseCtrl = TextEditingController(text: s.googleCseId);
    _smtpEmailCtrl = TextEditingController(text: s.smtpEmail);
    _smtpPasswordCtrl = TextEditingController(text: s.smtpAppPassword);
    _defaultTaxRate = s.defaultTaxRate;
  }

  @override
  void dispose() {
    _shopNameCtrl.dispose();
    _shopAddressCtrl.dispose();
    _shopPhoneCtrl.dispose();
    _currencyCtrl.dispose();
    _receiptUrlCtrl.dispose();
    _googleKeyCtrl.dispose();
    _googleCseCtrl.dispose();
    _smtpEmailCtrl.dispose();
    _smtpPasswordCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final updated = ShopSettings(
      shopName: _shopNameCtrl.text.trim().isEmpty
          ? 'ScanBill Smart Store'
          : _shopNameCtrl.text.trim(),
      shopAddress: _shopAddressCtrl.text.trim(),
      shopPhone: _shopPhoneCtrl.text.trim(),
      currencySymbol: _currencyCtrl.text.trim().isEmpty
          ? '₹'
          : _currencyCtrl.text.trim(),
      defaultTaxRate: _defaultTaxRate,
      receiptBaseUrl: _receiptUrlCtrl.text.trim(),
      googleApiKey: _googleKeyCtrl.text.trim(),
      googleCseId: _googleCseCtrl.text.trim(),
      smtpEmail: _smtpEmailCtrl.text.trim(),
      smtpAppPassword: _smtpPasswordCtrl.text.trim(),
    );
    await widget.controller.updateSettings(updated);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Settings saved'),
        behavior: SnackBarBehavior.floating,
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const taxOptions = [0.0, 5.0, 12.0, 18.0];
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Shop & Lookup Settings',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Store Details (printed on bills)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _shopNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Shop Name',
                      prefixIcon: Icon(Icons.storefront_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _shopAddressCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Shop Address',
                      prefixIcon: Icon(Icons.location_on_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _shopPhoneCtrl,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'Phone Number',
                            prefixIcon: Icon(Icons.phone_outlined),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 1,
                        child: TextField(
                          controller: _currencyCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Currency',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Default GST Rate',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: taxOptions
                        .map(
                          (rate) => ChoiceChip(
                            label: Text('${rate.toStringAsFixed(0)}%'),
                            selected: _defaultTaxRate == rate,
                            onSelected: (_) =>
                                setState(() => _defaultTaxRate = rate),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Customer QR Web Receipt URL (Optional)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'When you deploy the web build of this app (e.g. Firebase Hosting / Cloud Run), paste that URL here. Every generated QR will then open the live Print / Save / Email receipt page on your customer\'s phone.',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _receiptUrlCtrl,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Receipt Base URL',
                      hintText: 'https://your-bill-app.web.app',
                      prefixIcon: Icon(Icons.link_rounded),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Google Custom Search API (Optional)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'By default, the AI Lookup Bot searches Open Food Facts & UPCitemdb for free. Add your own Google Custom Search API key & Engine ID to search Google directly for product names, brands, and price hints (stored locally on this device only).',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _googleKeyCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Google API Key',
                      prefixIcon: Icon(Icons.vpn_key_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _googleCseCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Search Engine ID (cx)',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Direct Email PDF (Gmail SMTP — Optional)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Enter your Gmail address and a 16-digit Google App Password to send the attached PDF receipt directly to customers without opening the email app. Stored locally on this device only.',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _smtpEmailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Sender Gmail Address',
                      hintText: 'yourshop@gmail.com',
                      prefixIcon: Icon(Icons.alternate_email_rounded),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _smtpPasswordCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Gmail App Password',
                      prefixIcon: Icon(Icons.lock_outline_rounded),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_rounded),
            label: const Text('Save Settings'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
