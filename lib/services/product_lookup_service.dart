import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/bill_models.dart';

class LookupResult {
  final bool found;
  final String name;
  final String brand;
  final double price;
  final String source;
  final String message;
  final String? imageUrl;

  const LookupResult({
    required this.found,
    this.name = '',
    this.brand = '',
    this.price = 0.0,
    this.source = 'Lookup',
    this.message = '',
    this.imageUrl,
  });

  bool get hasPrice => price > 0;
}

class DemoProduct {
  final String barcode;
  final String name;
  final String brand;
  final double price;

  const DemoProduct({
    required this.barcode,
    required this.name,
    required this.brand,
    required this.price,
  });
}

class ProductLookupService {
  final http.Client _client;

  ProductLookupService({http.Client? client})
      : _client = client ?? http.Client();

  /// Sample barcodes so the billing queue can be tested immediately without a camera.
  static const List<DemoProduct> demoCatalog = [
    DemoProduct(
      barcode: '8901491101837',
      name: "Lay's India's Magic Masala 50g",
      brand: "Lay's",
      price: 20.0,
    ),
    DemoProduct(
      barcode: '8901058000290',
      name: 'Maggi 2-Minute Masala Noodles 70g',
      brand: 'Nestle Maggi',
      price: 14.0,
    ),
    DemoProduct(
      barcode: '5449000000996',
      name: 'Coca-Cola Original Taste 500ml',
      brand: 'Coca-Cola',
      price: 40.0,
    ),
    DemoProduct(
      barcode: '8901262010016',
      name: 'Amul Pasteurised Butter 100g',
      brand: 'Amul',
      price: 60.0,
    ),
    DemoProduct(
      barcode: '8901719110016',
      name: 'Parle-G Original Glucose Biscuits',
      brand: 'Parle',
      price: 10.0,
    ),
  ];

  static final Map<String, DemoProduct> _demoByBarcode = {
    for (final p in demoCatalog) p.barcode: p,
  };

  Future<LookupResult> lookupBarcode(
    String rawBarcode, {
    required ShopSettings settings,
  }) async {
    final barcode = rawBarcode.trim();
    if (barcode.isEmpty) {
      return const LookupResult(
        found: false,
        source: 'Validator',
        message: 'Empty barcode received.',
      );
    }

    // 1. Optional Google Custom Search API (when user provides own API key & CSE ID).
    if (settings.hasGoogleSearchConfig) {
      final googleResult = await _lookupGoogleCustomSearch(barcode, settings);
      if (googleResult != null && googleResult.found) {
        return googleResult;
      }
    }

    // 2. Open Food Facts (free, no key — great for packaged groceries worldwide/India).
    final offResult = await _lookupOpenFoodFacts(barcode);
    if (offResult != null && offResult.found) {
      // If Open Food Facts returned name/brand without a price, try UPCitemdb or demo for price.
      if (!offResult.hasPrice) {
        final upcResult = await _lookupUpcItemDb(barcode);
        if (upcResult != null && upcResult.hasPrice) {
          return LookupResult(
            found: true,
            name: offResult.name.isNotEmpty ? offResult.name : upcResult.name,
            brand:
                offResult.brand.isNotEmpty ? offResult.brand : upcResult.brand,
            price: upcResult.price,
            source: 'Open Food Facts + UPCitemdb',
            imageUrl: offResult.imageUrl ?? upcResult.imageUrl,
            message: 'Found product name, brand, and reference price.',
          );
        }
        final demo = _demoByBarcode[barcode];
        if (demo != null) {
          return LookupResult(
            found: true,
            name: offResult.name.isNotEmpty ? offResult.name : demo.name,
            brand: offResult.brand.isNotEmpty ? offResult.brand : demo.brand,
            price: demo.price,
            source: 'Open Food Facts (MRP preset)',
            imageUrl: offResult.imageUrl,
            message: 'Found online! Applied sample MRP — tap to edit if needed.',
          );
        }
      }
      return offResult;
    }

    // 3. UPCitemdb free trial endpoint (often includes brand & price hints).
    final upcResult = await _lookupUpcItemDb(barcode);
    if (upcResult != null && upcResult.found) {
      return upcResult;
    }

    // 4. Built-in demo catalog fallback (offline/demo friendly).
    final demo = _demoByBarcode[barcode];
    if (demo != null) {
      return LookupResult(
        found: true,
        name: demo.name,
        brand: demo.brand,
        price: demo.price,
        source: 'Demo Catalog',
        message: 'Matched from demo catalog (name, brand & price).',
      );
    }

    return const LookupResult(
      found: false,
      source: 'Web Lookup',
      message: 'Product not found online. Tap to enter name, brand, and price.',
    );
  }

  Future<LookupResult?> _lookupGoogleCustomSearch(
    String barcode,
    ShopSettings settings,
  ) async {
    try {
      final uri = Uri.https('www.googleapis.com', '/customsearch/v1', {
        'key': settings.googleApiKey.trim(),
        'cx': settings.googleCseId.trim(),
        'q': '$barcode product name brand price',
        'num': '3',
      });
      final response = await _client.get(uri).timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      if (data is! Map) return null;
      final items = data['items'];
      if (items is! List || items.isEmpty) return null;

      final first = Map<String, dynamic>.from(items.first as Map);
      final title = (first['title']?.toString() ?? '')
          .replaceAll(RegExp(r'\s*[-|•].*$'), '')
          .trim();
      final snippet = items
          .take(3)
          .map((e) => (e as Map)['snippet']?.toString() ?? '')
          .join(' ');
      final price = _extractPriceFromText('$title $snippet');
      final brand = _extractBrandFromTitle(title);

      if (title.isEmpty) return null;
      return LookupResult(
        found: true,
        name: title,
        brand: brand,
        price: price,
        source: 'Google Search API',
        message: price > 0
            ? 'Found via Google Search (estimated price).'
            : 'Found via Google Search — tap to confirm MRP.',
      );
    } catch (_) {
      return null;
    }
  }

  Future<LookupResult?> _lookupOpenFoodFacts(String barcode) async {
    try {
      final uri = Uri.https(
        'world.openfoodfacts.org',
        '/api/v2/product/$barcode.json',
        {'fields': 'product_name,product_name_en,brands,quantity,image_small_url'},
      );
      final response = await _client
          .get(uri, headers: {'User-Agent': 'ScanBillAI/1.0 (Flutter POS)'})
          .timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      if (data is! Map || data['status'] != 1) return null;
      final product = data['product'];
      if (product is! Map) return null;

      final rawName = (product['product_name_en']?.toString().trim().isNotEmpty == true
              ? product['product_name_en'].toString()
              : product['product_name']?.toString() ?? '')
          .trim();
      final qty = product['quantity']?.toString().trim() ?? '';
      final fullName = qty.isNotEmpty && !rawName.toLowerCase().contains(qty.toLowerCase())
          ? '$rawName $qty'.trim()
          : rawName;
      final brand = (product['brands']?.toString() ?? '')
          .split(',')
          .map((e) => e.trim())
          .firstWhere((e) => e.isNotEmpty, orElse: () => '');

      if (fullName.isEmpty) return null;
      return LookupResult(
        found: true,
        name: fullName,
        brand: brand,
        price: 0.0,
        source: 'Open Food Facts',
        imageUrl: product['image_small_url']?.toString(),
        message: 'Found name & brand online — tap to set MRP price.',
      );
    } catch (_) {
      return null;
    }
  }

  Future<LookupResult?> _lookupUpcItemDb(String barcode) async {
    if (kIsWeb) return null;
    try {
      final uri = Uri.https(
        'api.upcitemdb.com',
        '/prod/trial/lookup',
        {'upc': barcode},
      );
      final response = await _client.get(uri).timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      if (data is! Map) return null;
      final items = data['items'];
      if (items is! List || items.isEmpty) return null;

      final first = Map<String, dynamic>.from(items.first as Map);
      final title = first['title']?.toString().trim() ?? '';
      final brand = first['brand']?.toString().trim() ?? '';
      final lowestPrice = (first['lowest_recorded_price'] as num?)?.toDouble() ?? 0.0;
      final images = first['images'];
      final imageUrl =
          images is List && images.isNotEmpty ? images.first.toString() : null;

      if (title.isEmpty) return null;
      return LookupResult(
        found: true,
        name: title,
        brand: brand,
        price: lowestPrice,
        source: 'UPCitemdb',
        imageUrl: imageUrl,
        message: lowestPrice > 0
            ? 'Found product, brand & reference price.'
            : 'Found name & brand — tap to set MRP price.',
      );
    } catch (_) {
      return null;
    }
  }

  double _extractPriceFromText(String text) {
    final inrMatch = RegExp(
      r'(?:₹|Rs\.?|INR)\s*([0-9]{1,6}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    ).firstMatch(text);
    if (inrMatch != null) {
      final cleaned = inrMatch.group(1)!.replaceAll(',', '');
      return double.tryParse(cleaned) ?? 0.0;
    }
    return 0.0;
  }

  String _extractBrandFromTitle(String title) {
    final words = title.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '';
    return words.first.replaceAll(RegExp(r"[^A-Za-z0-9&'-]"), '');
  }
}
