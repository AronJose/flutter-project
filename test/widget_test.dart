import 'package:material_ui/material_ui.dart';
import 'package:flutter_project/main.dart';
import 'package:flutter_project/models/bill_models.dart';
import 'package:flutter_project/services/product_lookup_service.dart';
import 'package:flutter_project/services/storage_service.dart';
import 'package:flutter_project/state/billing_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeLookupService extends ProductLookupService {
  final List<String> lookupOrder = [];

  @override
  Future<LookupResult> lookupBarcode(
    String rawBarcode, {
    required ShopSettings settings,
  }) async {
    lookupOrder.add(rawBarcode);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (rawBarcode == '111') {
      return const LookupResult(
        found: true,
        name: 'Test Chips',
        brand: 'BrandA',
        price: 20,
        source: 'Fake',
        message: 'Found',
      );
    }
    if (rawBarcode == '222') {
      return const LookupResult(
        found: true,
        name: 'Test Drink',
        brand: 'BrandB',
        price: 40,
        source: 'Fake',
        message: 'Found',
      );
    }
    return const LookupResult(found: false, message: 'Missing');
  }
}

class _MemoryStorageService extends StorageService {
  ShopSettings _settings = const ShopSettings();
  List<Invoice> _invoices = [];

  @override
  Future<ShopSettings> loadSettings() async => _settings;

  @override
  Future<void> saveSettings(ShopSettings settings) async {
    _settings = settings;
  }

  @override
  Future<List<Invoice>> loadInvoices() async => List.from(_invoices);

  @override
  Future<void> saveInvoices(List<Invoice> invoices) async {
    _invoices = List.from(invoices);
  }
}

void main() {
  test('Invoice totals and QR payload round-trip', () {
    final invoice = Invoice(
      id: 'inv1',
      invoiceNumber: 'INV-20261222-001',
      createdAt: DateTime(2026, 12, 22, 14, 30),
      shopName: 'Kochi Mart',
      shopAddress: 'MG Road',
      shopPhone: '+91 90000 00000',
      customerName: 'Aron',
      customerEmail: 'aron@example.com',
      taxRate: 18,
      discount: 10,
      items: const [
        BillItem(
          id: 'i1',
          barcode: '8901491101837',
          name: "Lay's Magic Masala",
          brand: "Lay's",
          price: 20,
          quantity: 3,
        ),
        BillItem(
          id: 'i2',
          barcode: '8901262010016',
          name: 'Amul Butter',
          brand: 'Amul',
          price: 60,
          quantity: 1,
        ),
      ],
    );

    expect(invoice.subtotal, 120.0);
    expect(invoice.discountAmount, 10.0);
    expect(invoice.taxableAmount, 110.0);
    expect(invoice.taxAmount, closeTo(19.8, 0.001));
    expect(invoice.grandTotal, closeTo(129.8, 0.001));

    final encoded = invoice.encodeForQrUrl();
    final decoded = Invoice.tryDecodeFromQrUrl(encoded);
    expect(decoded, isNotNull);
    expect(decoded!.invoiceNumber, 'INV-20261222-001');
    expect(decoded.shopName, 'Kochi Mart');
    expect(decoded.customerEmail, 'aron@example.com');
    expect(decoded.items.length, 2);
    expect(decoded.grandTotal, closeTo(129.8, 0.001));
  });

  test('BillingController processes queued barcodes sequentially and bumps duplicates',
      () async {
    final fakeLookup = _FakeLookupService();
    final controller = BillingController(
      lookupService: fakeLookup,
      storageService: _MemoryStorageService(),
    );

    controller.enqueueBarcode('111');
    controller.enqueueBarcode('222');
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(fakeLookup.lookupOrder, ['111', '222']);
    expect(controller.items.length, 2);
    expect(controller.subtotal, 60.0);

    // Duplicate scan bumps quantity instead of creating a new line.
    controller.enqueueBarcode('111', bypassCooldown: true);
    expect(controller.items.length, 2);
    expect(controller.totalQuantity, 3);
    expect(controller.subtotal, 80.0);
  });

  testWidgets('Customer receipt standalone view renders Print, Save, and Email',
      (tester) async {
    final invoice = Invoice(
      id: 'inv_qr',
      invoiceNumber: 'INV-QR-001',
      createdAt: DateTime(2026, 12, 22, 15, 0),
      shopName: 'ScanBill Smart Store',
      shopAddress: 'Kochi',
      shopPhone: '9876543210',
      items: const [
        BillItem(
          id: '1',
          barcode: '8901719110016',
          name: 'Parle-G',
          brand: 'Parle',
          price: 10,
          quantity: 2,
        ),
      ],
    );

    await tester.pumpWidget(ScanBillApp(initialCustomerReceipt: invoice));
    await tester.pumpAndSettle();

    expect(find.text('Verified E-Receipt'), findsOneWidget);
    expect(find.text('Parle-G'), findsOneWidget);
    expect(find.text('Print'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
    expect(find.byIcon(Icons.print_rounded), findsOneWidget);
  });
}
