import 'package:flutter_project/main.dart';
import 'package:flutter_project/models/bill_models.dart';
import 'package:flutter_project/services/gemini_vision_service.dart';
import 'package:flutter_project/services/packet_ocr_service.dart';
import 'package:flutter_project/services/product_lookup_service.dart';
import 'package:flutter_project/services/receipt_service.dart';
import 'package:flutter_project/services/storage_service.dart';
import 'package:flutter_project/state/billing_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeLookupService extends ProductLookupService {
  final List<String> lookupOrder = [];

  @override
  Future<LookupResult> lookupBarcode(
    String rawBarcode, {
    required ShopSettings settings,
    CatalogProduct? cachedProduct,
  }) async {
    lookupOrder.add(rawBarcode);
    await Future<void>.delayed(const Duration(milliseconds: 25));
    if (cachedProduct != null && cachedProduct.price > 0) {
      return LookupResult(
        found: true,
        name: cachedProduct.name,
        brand: cachedProduct.brand,
        price: cachedProduct.price,
        source: 'Saved Catalog',
      );
    }
    if (rawBarcode == '111' || rawBarcode == '000000111') {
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
  List<CatalogProduct> _catalog = [];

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

  @override
  Future<List<CatalogProduct>> loadCatalog() async => List.from(_catalog);

  @override
  Future<void> saveCatalog(List<CatalogProduct> products) async {
    _catalog = List.from(products);
  }
}

void main() {
  test('Product name and brand cleaners keep exact concise names', () {
    expect(
      ProductLookupService.cleanProductName('Buy Amul Pasteurized Butter - Amazon.in'),
      'Amul Pasteurized Butter',
    );
    expect(
      ProductLookupService.cleanProductName('Coca-Cola Original | BigBasket'),
      'Coca-Cola Original',
    );
    expect(
      ProductLookupService.cleanBrandName('COCA-COLA SERVICES SA/NV'),
      'Coca-Cola',
    );
    expect(
      ProductLookupService.cleanBrandName('NESTLE INDIA PVT. LTD.'),
      'Nestle India',
    );
    expect(formatIndianCurrency(125000), '₹1,25,000.00');
    expect(formatIndianCurrency(26.25), '₹26.25');
    expect(
      ProductLookupService.barcodeVariants('302993918288'),
      ['302993918288', '0302993918288'],
    );
    expect(
      ProductLookupService.barcodeVariants('0302993918288'),
      ['0302993918288', '302993918288'],
    );
  });

  test('PacketOcrService parses product name and Indian MRP from label text', () {
    const sample = '''
NET WT 100g
Amul Pasteurized Butter
MFD: 01/12/2026
MRP Rs. 60.00 (incl. of all taxes)
FSSAI Lic. No. 10012021000071
''';
    final result = PacketOcrService.parsePacketText(sample);
    expect(result.name, 'Amul Pasteurized Butter');
    expect(result.category, ProductCategory.grocery);
    expect(result.weight, '100g');
    expect(result.fullName, 'Amul Pasteurized Butter 100g');
    expect(result.price, 60.0);

    const elecSample = '''
Fast USB-C Charger
Input: 240V Output: 65W
MRP ₹ 1,299.00
''';
    final elec = PacketOcrService.parsePacketText(elecSample);
    expect(elec.category, ProductCategory.electronics);
    expect(elec.weight.contains('65W'), isTrue);
    expect(elec.price, 1299.0);

    const wd40Sample = '''
WD-40
MULTI-USE PRODUCT
170 g
MRP ₹ 260.00
Rs. 1.53 Per g
''';
    final wd40 = PacketOcrService.parsePacketText(wd40Sample);
    expect(wd40.name, 'WD-40');
    expect(wd40.weight, '170g');
    expect(wd40.price, 260.0);

    const tataSample = '''
Tata Soulfull Millet Muesli
NET QUANTITY: 700 g
MRP ₹
Incl. of all taxes
489 (₹ 0.70/g)
BN: CC6J240489
''';
    final tata = PacketOcrService.parsePacketText(tataSample);
    expect(tata.name, 'Tata Soulfull Millet Muesli');
    expect(tata.weight, '700g');
    expect(tata.price, 489.0);
  });

  test('GeminiVisionService parses structured JSON product response', () {
    const raw = '''
```json
{
  "name": "Tata Soulfull Millet Muesli",
  "brand": "Tata Soulfull",
  "category": "grocery",
  "spec": "700 g",
  "price": 489
}
```
''';
    final result = GeminiVisionService.parseGeminiJson(raw);
    expect(result.name, 'Tata Soulfull Millet Muesli');
    expect(result.brand, 'Tata Soulfull');
    expect(result.category, ProductCategory.grocery);
    expect(result.weight, '700 g');
    expect(result.price, 489.0);
  });

  test('ReceiptService builds Indian WhatsApp link and short PDF description', () {
    expect(ReceiptService.normalizeWhatsAppPhone('9876543210'), '919876543210');
    expect(ReceiptService.normalizeWhatsAppPhone('09876543210'), '919876543210');
    expect(ReceiptService.normalizeWhatsAppPhone('+91 98765 43210'), '919876543210');

    final inv = Invoice(
      id: 'w1',
      invoiceNumber: 'INV-WA-001',
      createdAt: DateTime(2026, 12, 23, 18, 0),
      shopName: 'Kochi Smart Store',
      shopAddress: 'Kochi',
      shopPhone: '9876543210',
      items: const [
        BillItem(
          id: '1',
          barcode: '111',
          name: 'Butter',
          brand: 'Amul',
          price: 60,
          quantity: 1,
        ),
      ],
    );
    final desc = ReceiptService.shortDescription(inv);
    expect(desc.contains('Kochi Smart Store'), isTrue);
    expect(desc.contains('INV-WA-001'), isTrue);
    expect(desc.contains('PDF receipt'), isTrue);

    final waUri = ReceiptService.buildWhatsAppUri(
      inv,
      '9876543210',
      receiptUrl: 'https://aronjose.github.io/flutter-project/receipt.html?bill=abc',
    );
    expect(waUri, isNotNull);
    expect(waUri!.host, 'wa.me');
    expect(waUri.path, '/919876543210');
  });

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

    final url1 = invoice.toQrReceiptUrl('https://example.com/app/');
    expect(url1.startsWith('https://example.com/app/receipt.html?bill='), isTrue);
    final url2 = invoice.toQrReceiptUrl('https://example.com/receipt.html');
    expect(url2.startsWith('https://example.com/receipt.html?bill='), isTrue);
  });

  test('Duplicate scans update ONLY quantity and save most-selling suggestions',
      () async {
    final fakeLookup = _FakeLookupService();
    final controller = BillingController(
      lookupService: fakeLookup,
      storageService: _MemoryStorageService(),
    );

    final first = controller.enqueueBarcode('111');
    final whileSearching = controller.enqueueBarcode('111');
    expect(first.outcome, EnqueueOutcome.queuedNew);
    expect(whileSearching.outcome, EnqueueOutcome.alreadyQueued);
    expect(controller.queueLog.length, 1);

    controller.enqueueBarcode('222');
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(fakeLookup.lookupOrder, ['111', '222']);
    expect(controller.items.length, 2);
    expect(controller.queueLog.length, 2);
    expect(controller.items.firstWhere((i) => i.barcode == '111').quantity, 2);
    expect(controller.subtotal, 80.0);

    final repeat = controller.enqueueBarcode('111');
    expect(repeat.outcome, EnqueueOutcome.quantityUpdated);
    expect(repeat.quantity, 3);
    expect(controller.items.length, 2);
    expect(controller.queueLog.length, 2);

    final variant = controller.enqueueBarcode('000000111');
    expect(variant.outcome, EnqueueOutcome.quantityUpdated);
    expect(controller.items.length, 2);
    expect(controller.items.firstWhere((i) => i.barcode == '111').quantity, 4);

    // Save invoice -> most-selling suggestions rank '111' (4 sold) ahead of '222' (1 sold).
    await controller.saveCurrentInvoice();
    final topSuggestions = controller.suggestedProducts();
    expect(topSuggestions.first.barcode, '111');
    expect(topSuggestions.first.name, 'Test Chips');
    expect(controller.hasRealSalesHistory, isTrue);

    // Filtering suggestions by brand/name works.
    final filtered = controller.suggestedProducts(query: 'drink');
    expect(filtered.length, 1);
    expect(filtered.first.barcode, '222');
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
