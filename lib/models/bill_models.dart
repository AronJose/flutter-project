import 'dart:convert';

import 'package:intl/intl.dart';

String formatIndianCurrency(double value, {String symbol = '₹'}) {
  final formatter = NumberFormat.currency(
    locale: 'en_IN',
    symbol: symbol,
    decimalDigits: 2,
  );
  return formatter.format(value);
}

enum LookupStatus {
  queued,
  searching,
  found,
  needsPrice,
  notFound,
  error,
}

class BillItem {
  final String id;
  final String barcode;
  final String name;
  final String brand;
  final double price;
  final int quantity;
  final String source;
  final String? imageUrl;

  const BillItem({
    required this.id,
    required this.barcode,
    required this.name,
    required this.brand,
    required this.price,
    this.quantity = 1,
    this.source = 'Manual',
    this.imageUrl,
  });

  double get lineTotal => price * quantity;
  bool get needsPrice => price <= 0;

  BillItem copyWith({
    String? id,
    String? barcode,
    String? name,
    String? brand,
    double? price,
    int? quantity,
    String? source,
    String? imageUrl,
  }) {
    return BillItem(
      id: id ?? this.id,
      barcode: barcode ?? this.barcode,
      name: name ?? this.name,
      brand: brand ?? this.brand,
      price: price ?? this.price,
      quantity: quantity ?? this.quantity,
      source: source ?? this.source,
      imageUrl: imageUrl ?? this.imageUrl,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'barcode': barcode,
        'name': name,
        'brand': brand,
        'price': price,
        'quantity': quantity,
        'source': source,
        if (imageUrl != null) 'imageUrl': imageUrl,
      };

  factory BillItem.fromJson(Map<String, dynamic> json) => BillItem(
        id: json['id']?.toString() ?? '',
        barcode: json['barcode']?.toString() ?? '',
        name: json['name']?.toString() ?? 'Item',
        brand: json['brand']?.toString() ?? '',
        price: (json['price'] as num?)?.toDouble() ?? 0.0,
        quantity: (json['quantity'] as num?)?.toInt() ?? 1,
        source: json['source']?.toString() ?? 'Manual',
        imageUrl: json['imageUrl']?.toString(),
      );

  Map<String, dynamic> toCompactJson() => {
        'b': barcode,
        'n': name,
        'br': brand,
        'p': price,
        'q': quantity,
      };

  factory BillItem.fromCompactJson(Map<String, dynamic> json, int index) =>
      BillItem(
        id: 'qr_$index',
        barcode: json['b']?.toString() ?? '',
        name: json['n']?.toString() ?? 'Item',
        brand: json['br']?.toString() ?? '',
        price: (json['p'] as num?)?.toDouble() ?? 0.0,
        quantity: (json['q'] as num?)?.toInt() ?? 1,
        source: 'QR Receipt',
      );
}

class QueueEntry {
  final String id;
  final String barcode;
  final LookupStatus status;
  final String message;
  final String? source;
  final String? matchedName;
  final String? matchedBrand;
  final double? matchedPrice;
  final int quantity;
  final int pendingRepeat;
  final bool isQuantityUpdate;
  final DateTime createdAt;
  final String? itemId;

  const QueueEntry({
    required this.id,
    required this.barcode,
    required this.status,
    required this.message,
    this.source,
    this.matchedName,
    this.matchedBrand,
    this.matchedPrice,
    this.quantity = 1,
    this.pendingRepeat = 0,
    this.isQuantityUpdate = false,
    required this.createdAt,
    this.itemId,
  });

  QueueEntry copyWith({
    LookupStatus? status,
    String? message,
    String? source,
    String? matchedName,
    String? matchedBrand,
    double? matchedPrice,
    int? quantity,
    int? pendingRepeat,
    bool? isQuantityUpdate,
    DateTime? createdAt,
    String? itemId,
  }) {
    return QueueEntry(
      id: id,
      barcode: barcode,
      status: status ?? this.status,
      message: message ?? this.message,
      source: source ?? this.source,
      matchedName: matchedName ?? this.matchedName,
      matchedBrand: matchedBrand ?? this.matchedBrand,
      matchedPrice: matchedPrice ?? this.matchedPrice,
      quantity: quantity ?? this.quantity,
      pendingRepeat: pendingRepeat ?? this.pendingRepeat,
      isQuantityUpdate: isQuantityUpdate ?? this.isQuantityUpdate,
      createdAt: createdAt ?? this.createdAt,
      itemId: itemId ?? this.itemId,
    );
  }
}

/// Persisted product memory used for instant repeat lookups and dynamic Most-Selling suggestions.
class CatalogProduct {
  final String barcode;
  final String name;
  final String brand;
  final double price;
  final int soldCount;
  final DateTime lastUsedAt;
  final String source;

  const CatalogProduct({
    required this.barcode,
    required this.name,
    required this.brand,
    required this.price,
    this.soldCount = 1,
    required this.lastUsedAt,
    this.source = 'Catalog',
  });

  CatalogProduct copyWith({
    String? name,
    String? brand,
    double? price,
    int? soldCount,
    DateTime? lastUsedAt,
    String? source,
  }) {
    return CatalogProduct(
      barcode: barcode,
      name: name ?? this.name,
      brand: brand ?? this.brand,
      price: price ?? this.price,
      soldCount: soldCount ?? this.soldCount,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      source: source ?? this.source,
    );
  }

  Map<String, dynamic> toJson() => {
        'barcode': barcode,
        'name': name,
        'brand': brand,
        'price': price,
        'soldCount': soldCount,
        'lastUsedAt': lastUsedAt.toIso8601String(),
        'source': source,
      };

  factory CatalogProduct.fromJson(Map<String, dynamic> json) => CatalogProduct(
        barcode: json['barcode']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        brand: json['brand']?.toString() ?? '',
        price: (json['price'] as num?)?.toDouble() ?? 0.0,
        soldCount: (json['soldCount'] as num?)?.toInt() ?? 1,
        lastUsedAt: DateTime.tryParse(json['lastUsedAt']?.toString() ?? '') ??
            DateTime.now(),
        source: json['source']?.toString() ?? 'Catalog',
      );
}

class ShopSettings {
  static const String defaultReceiptBaseUrl =
      'https://aronjose.github.io/flutter-project';

  final String shopName;
  final String shopAddress;
  final String shopPhone;
  final String currencySymbol;
  final double defaultTaxRate;
  final String receiptBaseUrl;
  final String googleApiKey;
  final String googleCseId;
  final String smtpEmail;
  final String smtpAppPassword;
  final String geminiApiKey;

  const ShopSettings({
    this.shopName = 'ScanBill Smart Store',
    this.shopAddress = 'MG Road, Kochi, Kerala',
    this.shopPhone = '+91 98765 43210',
    this.currencySymbol = '₹',
    this.defaultTaxRate = 0.0,
    this.receiptBaseUrl = defaultReceiptBaseUrl,
    this.googleApiKey = '',
    this.googleCseId = '',
    this.smtpEmail = '',
    this.smtpAppPassword = '',
    this.geminiApiKey = '',
  });

  bool get hasGoogleSearchConfig =>
      googleApiKey.trim().isNotEmpty && googleCseId.trim().isNotEmpty;

  bool get hasSmtpConfig =>
      smtpEmail.trim().isNotEmpty && smtpAppPassword.trim().isNotEmpty;

  bool get hasGeminiConfig => geminiApiKey.trim().isNotEmpty;

  ShopSettings copyWith({
    String? shopName,
    String? shopAddress,
    String? shopPhone,
    String? currencySymbol,
    double? defaultTaxRate,
    String? receiptBaseUrl,
    String? googleApiKey,
    String? googleCseId,
    String? smtpEmail,
    String? smtpAppPassword,
    String? geminiApiKey,
  }) {
    return ShopSettings(
      shopName: shopName ?? this.shopName,
      shopAddress: shopAddress ?? this.shopAddress,
      shopPhone: shopPhone ?? this.shopPhone,
      currencySymbol: currencySymbol ?? this.currencySymbol,
      defaultTaxRate: defaultTaxRate ?? this.defaultTaxRate,
      receiptBaseUrl: receiptBaseUrl ?? this.receiptBaseUrl,
      googleApiKey: googleApiKey ?? this.googleApiKey,
      googleCseId: googleCseId ?? this.googleCseId,
      smtpEmail: smtpEmail ?? this.smtpEmail,
      smtpAppPassword: smtpAppPassword ?? this.smtpAppPassword,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
    );
  }

  Map<String, dynamic> toJson() => {
        'shopName': shopName,
        'shopAddress': shopAddress,
        'shopPhone': shopPhone,
        'currencySymbol': currencySymbol,
        'defaultTaxRate': defaultTaxRate,
        'receiptBaseUrl': receiptBaseUrl,
        'googleApiKey': googleApiKey,
        'googleCseId': googleCseId,
        'smtpEmail': smtpEmail,
        'smtpAppPassword': smtpAppPassword,
        'geminiApiKey': geminiApiKey,
      };

  factory ShopSettings.fromJson(Map<String, dynamic> json) => ShopSettings(
        shopName: json['shopName']?.toString() ?? 'ScanBill Smart Store',
        shopAddress: json['shopAddress']?.toString() ?? 'MG Road, Kochi, Kerala',
        shopPhone: json['shopPhone']?.toString() ?? '+91 98765 43210',
        currencySymbol: json['currencySymbol']?.toString() ?? '₹',
        defaultTaxRate: (json['defaultTaxRate'] as num?)?.toDouble() ?? 0.0,
        receiptBaseUrl:
            (json['receiptBaseUrl']?.toString().trim().isNotEmpty ?? false)
                ? json['receiptBaseUrl'].toString().trim()
                : defaultReceiptBaseUrl,
        googleApiKey: json['googleApiKey']?.toString() ?? '',
        googleCseId: json['googleCseId']?.toString() ?? '',
        smtpEmail: json['smtpEmail']?.toString() ?? '',
        smtpAppPassword: json['smtpAppPassword']?.toString() ?? '',
        geminiApiKey: json['geminiApiKey']?.toString() ?? '',
      );
}

class Invoice {
  final String id;
  final String invoiceNumber;
  final DateTime createdAt;
  final String shopName;
  final String shopAddress;
  final String shopPhone;
  final String customerName;
  final String customerEmail;
  final String customerPhone;
  final double taxRate;
  final double discount;
  final String currencySymbol;
  final List<BillItem> items;

  const Invoice({
    required this.id,
    required this.invoiceNumber,
    required this.createdAt,
    required this.shopName,
    required this.shopAddress,
    required this.shopPhone,
    this.customerName = '',
    this.customerEmail = '',
    this.customerPhone = '',
    this.taxRate = 0.0,
    this.discount = 0.0,
    this.currencySymbol = '₹',
    required this.items,
  });

  int get totalQuantity => items.fold(0, (sum, item) => sum + item.quantity);

  double get subtotal => items.fold(0.0, (sum, item) => sum + item.lineTotal);

  double get discountAmount => discount.clamp(0.0, subtotal);

  double get taxableAmount => (subtotal - discountAmount).clamp(0.0, subtotal);

  double get taxAmount => taxableAmount * (taxRate / 100.0);

  double get grandTotal => taxableAmount + taxAmount;

  String formatMoney(double value) =>
      formatIndianCurrency(value, symbol: currencySymbol);

  String get formattedDate => DateFormat('dd MMM yyyy, hh:mm a').format(createdAt);

  Map<String, dynamic> toJson() => {
        'id': id,
        'invoiceNumber': invoiceNumber,
        'createdAt': createdAt.toIso8601String(),
        'shopName': shopName,
        'shopAddress': shopAddress,
        'shopPhone': shopPhone,
        'customerName': customerName,
        'customerEmail': customerEmail,
        'customerPhone': customerPhone,
        'taxRate': taxRate,
        'discount': discount,
        'currencySymbol': currencySymbol,
        'items': items.map((e) => e.toJson()).toList(),
      };

  factory Invoice.fromJson(Map<String, dynamic> json) => Invoice(
        id: json['id']?.toString() ?? '',
        invoiceNumber: json['invoiceNumber']?.toString() ?? 'INV-0001',
        createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
            DateTime.now(),
        shopName: json['shopName']?.toString() ?? 'ScanBill Smart Store',
        shopAddress: json['shopAddress']?.toString() ?? '',
        shopPhone: json['shopPhone']?.toString() ?? '',
        customerName: json['customerName']?.toString() ?? '',
        customerEmail: json['customerEmail']?.toString() ?? '',
        customerPhone: json['customerPhone']?.toString() ?? '',
        taxRate: (json['taxRate'] as num?)?.toDouble() ?? 0.0,
        discount: (json['discount'] as num?)?.toDouble() ?? 0.0,
        currencySymbol: json['currencySymbol']?.toString() ?? '₹',
        items: ((json['items'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => BillItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );

  /// Encodes this invoice as compact base64url JSON for URL-based QR receipts.
  String encodeForQrUrl() {
    final compact = {
      'inv': invoiceNumber,
      'dt': createdAt.toIso8601String(),
      'sn': shopName,
      'sa': shopAddress,
      'sp': shopPhone,
      'cn': customerName,
      'ce': customerEmail,
      'cp': customerPhone,
      'tx': taxRate,
      'ds': discount,
      'cs': currencySymbol,
      'it': items.map((e) => e.toCompactJson()).toList(),
    };
    return base64UrlEncode(utf8.encode(jsonEncode(compact)));
  }

  /// Decodes a compact QR payload back into an [Invoice].
  static Invoice? tryDecodeFromQrUrl(String encoded) {
    try {
      final normalized = base64Url.normalize(encoded.trim());
      final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final rawItems = (map['it'] as List?) ?? [];
      return Invoice(
        id: 'qr_${map['inv'] ?? DateTime.now().millisecondsSinceEpoch}',
        invoiceNumber: map['inv']?.toString() ?? 'INV-QR',
        createdAt: DateTime.tryParse(map['dt']?.toString() ?? '') ??
            DateTime.now(),
        shopName: map['sn']?.toString() ?? 'ScanBill Smart Store',
        shopAddress: map['sa']?.toString() ?? '',
        shopPhone: map['sp']?.toString() ?? '',
        customerName: map['cn']?.toString() ?? '',
        customerEmail: map['ce']?.toString() ?? '',
        customerPhone: map['cp']?.toString() ?? '',
        taxRate: (map['tx'] as num?)?.toDouble() ?? 0.0,
        discount: (map['ds'] as num?)?.toDouble() ?? 0.0,
        currencySymbol: map['cs']?.toString() ?? '₹',
        items: [
          for (var i = 0; i < rawItems.length; i++)
            if (rawItems[i] is Map)
              BillItem.fromCompactJson(
                Map<String, dynamic>.from(rawItems[i] as Map),
                i,
              ),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  String toQrReceiptUrl(String baseUrl) {
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/*$'), '');
    final payload = encodeForQrUrl();
    final endpoint =
        cleanBase.endsWith('.html') ? cleanBase : '$cleanBase/receipt.html';
    return '$endpoint?bill=$payload';
  }

  /// Plain-text formatted receipt for offline QR scanning, email, and sharing.
  String toFormattedText() {
    final buf = StringBuffer();
    buf.writeln(shopName.toUpperCase());
    if (shopAddress.isNotEmpty) buf.writeln(shopAddress);
    if (shopPhone.isNotEmpty) buf.writeln('Ph: $shopPhone');
    buf.writeln('--------------------------------');
    buf.writeln('Invoice: $invoiceNumber');
    buf.writeln('Date: $formattedDate');
    if (customerName.isNotEmpty) buf.writeln('Customer: $customerName');
    if (customerPhone.isNotEmpty) buf.writeln('Phone: $customerPhone');
    if (customerEmail.isNotEmpty) buf.writeln('Email: $customerEmail');
    buf.writeln('--------------------------------');
    for (final item in items) {
      final brandLabel = item.brand.isNotEmpty ? ' (${item.brand})' : '';
      buf.writeln('${item.name}$brandLabel');
      buf.writeln(
        '  ${item.quantity} x ${formatMoney(item.price)} = ${formatMoney(item.lineTotal)}',
      );
    }
    buf.writeln('--------------------------------');
    buf.writeln('Subtotal: ${formatMoney(subtotal)}');
    if (discountAmount > 0) {
      buf.writeln('Discount: -${formatMoney(discountAmount)}');
    }
    if (taxRate > 0) {
      buf.writeln('GST (${taxRate.toStringAsFixed(0)}%): ${formatMoney(taxAmount)}');
    }
    buf.writeln('TOTAL: ${formatMoney(grandTotal)}');
    buf.writeln('--------------------------------');
    buf.writeln('Thank you for shopping with us!');
    return buf.toString();
  }
}
