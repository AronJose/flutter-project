import 'package:material_ui/material_ui.dart';

import 'models/bill_models.dart';
import 'screens/customer_receipt_screen.dart';
import 'screens/scanner_screen.dart';
import 'state/billing_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ScanBillApp());
}

Invoice? _readInvoiceFromCurrentUrl() {
  final rawParam = Uri.base.queryParameters['bill'];
  if (rawParam != null && rawParam.isNotEmpty) {
    return Invoice.tryDecodeFromQrUrl(rawParam);
  }
  return null;
}

class ScanBillApp extends StatefulWidget {
  final BillingController? controller;
  final Invoice? initialCustomerReceipt;

  const ScanBillApp({
    super.key,
    this.controller,
    this.initialCustomerReceipt,
  });

  @override
  State<ScanBillApp> createState() => _ScanBillAppState();
}

class _ScanBillAppState extends State<ScanBillApp> {
  late final BillingController _controller;
  late final Invoice? _standaloneReceipt;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? BillingController();
    _standaloneReceipt =
        widget.initialCustomerReceipt ?? _readInvoiceFromCurrentUrl();
    if (_standaloneReceipt == null) {
      _controller.init();
    }
  }

  @override
  void dispose() {
    if (widget.controller == null) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF0F766E);
    return MaterialApp(
      title: 'ScanBill AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          surface: const Color(0xFFF8FAFC),
        ),
        scaffoldBackgroundColor: const Color(0xFFF1F5F9),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: Color(0xFF0F172A),
          elevation: 0,
          scrolledUnderElevation: 1,
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF8FAFC),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
          ),
        ),
      ),
      home: _standaloneReceipt != null
          ? CustomerReceiptScreen(
              invoice: _standaloneReceipt,
              standalone: true,
            )
          : ScannerScreen(controller: _controller),
    );
  }
}
