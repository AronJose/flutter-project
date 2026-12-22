import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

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

  /// Fallback popular products shown only until the store builds its own sales history.
  static const List<DemoProduct> demoCatalog = [
    DemoProduct(
      barcode: '8901491101837',
      name: "Lay's Magic Masala",
      brand: "Lay's",
      price: 20.0,
    ),
    DemoProduct(
      barcode: '8901058000290',
      name: 'Maggi Masala Noodles',
      brand: 'Maggi',
      price: 14.0,
    ),
    DemoProduct(
      barcode: '5449000000996',
      name: 'Coca-Cola Original',
      brand: 'Coca-Cola',
      price: 40.0,
    ),
    DemoProduct(
      barcode: '8901262010016',
      name: 'Amul Pasteurized Butter',
      brand: 'Amul',
      price: 60.0,
    ),
    DemoProduct(
      barcode: '8901719110016',
      name: 'Parle-G Glucose Biscuits',
      brand: 'Parle',
      price: 10.0,
    ),
  ];

  static final Map<String, DemoProduct> _demoByBarcode = {
    for (final p in demoCatalog) p.barcode: p,
  };

  /// Opens a real Google Search tab/browser for checking the live MRP price.
  static Future<bool> openGooglePriceSearch({
    String? barcode,
    String? name,
    String? brand,
    String currencyCode = 'INR',
  }) async {
    final parts = <String>[
      if (brand != null && brand.trim().isNotEmpty) brand.trim(),
      if (name != null && name.trim().isNotEmpty) name.trim(),
      if (barcode != null && barcode.trim().isNotEmpty) barcode.trim(),
      'price',
      'MRP',
      currencyCode,
    ];
    final query = parts.join(' ').trim();
    if (query.isEmpty) return false;
    final uri = Uri.https('www.google.com', '/search', {'q': query});
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Cleans product title to keep only the exact core product name.
  static String cleanProductName(String raw) {
    var name = raw.trim();
    if (name.isEmpty) return '';
    // Remove common ecommerce suffixes after pipe/dash separators.
    name = name.replaceAll(
      RegExp(
        r'\s*[-|–—•:]\s*(Amazon|Flipkart|BigBasket|Blinkit|Zepto|Swiggy|JioMart|Walmart|Target|eBay|Buy Online|Price in India).*$',
        caseSensitive: false,
      ),
      '',
    );
    // Remove leading "Buy " marketing prefixes.
    name = name.replaceFirst(RegExp(r'^Buy\s+', caseSensitive: false), '');
    // Collapse whitespace.
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    // Trim trailing punctuation.
    name = name.replaceAll(RegExp(r'[,;|:\-]+$'), '').trim();
    return name;
  }

  /// Cleans legal corporate suffixes from brand strings and normalizes ALL-CAPS.
  static String cleanBrandName(String raw) {
    var brand = raw.split(',').first.trim();
    if (brand.isEmpty) return '';
    brand = brand.replaceAll(
      RegExp(
        r'\s+(SERVICES\s+SA/NV|SA/NV|PVT\.?\s*LTD\.?|PRIVATE\s+LIMITED|LIMITED|LTD\.?|INC\.?|LLC|CORP\.?|PLC|INDIA)$',
        caseSensitive: false,
      ),
      '',
    );
    brand = brand.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (brand.length > 3 && brand == brand.toUpperCase()) {
      brand = brand
          .split(' ')
          .map(
            (part) => part
                .split('-')
                .map(
                  (seg) => seg.isEmpty
                      ? seg
                      : '${seg[0].toUpperCase()}${seg.substring(1).toLowerCase()}',
                )
                .join('-'),
          )
          .join(' ');
    }
    return brand;
  }

  Future<LookupResult> lookupBarcode(
    String rawBarcode, {
    required ShopSettings settings,
    CatalogProduct? cachedProduct,
  }) async {
    final barcode = rawBarcode.trim();
    if (barcode.isEmpty) {
      return const LookupResult(
        found: false,
        source: 'Validator',
        message: 'Empty barcode received.',
      );
    }

    // 1. Instant hit from your shop's saved catalog (exact name & last edited price).
    if (cachedProduct != null && cachedProduct.price > 0) {
      return LookupResult(
        found: true,
        name: cleanProductName(cachedProduct.name),
        brand: cleanBrandName(cachedProduct.brand),
        price: cachedProduct.price,
        source: 'Saved Catalog',
        message: 'Loaded exact name & price from your store history.',
      );
    }

    // 2. Optional Google Custom Search API (when user provides own API key & CSE ID).
    if (settings.hasGoogleSearchConfig) {
      final googleResult = await _lookupGoogleCustomSearch(barcode, settings);
      if (googleResult != null && googleResult.found) {
        return googleResult;
      }
    }

    // 3. Open Food Facts (exact name & brand) + Open Prices API (INR price lookup).
    final offResult = await _lookupOpenFoodFacts(barcode);
    if (offResult != null && offResult.found) {
      double price = offResult.price;
      String source = offResult.source;
      String message = offResult.message;

      // Try Open Prices (INR) first.
      if (price <= 0) {
        final inrPrice = await _lookupOpenPricesInr(barcode);
        if (inrPrice != null && inrPrice > 0) {
          price = inrPrice;
          source = 'Open Food Facts + Open Prices';
          message = 'Found exact name & INR price online.';
        }
      }

      // On Android native, also check UPCitemdb if price is still missing.
      if (price <= 0 && !kIsWeb) {
        final upcResult = await _lookupUpcItemDb(barcode);
        if (upcResult != null && upcResult.hasPrice) {
          price = upcResult.price;
          source = 'Open Food Facts + UPCitemdb';
          message = 'Found exact name & reference price — tap Edit to adjust MRP.';
        }
      }

      // If still no price, check cached product name/demo fallback price.
      if (price <= 0 && cachedProduct != null && cachedProduct.price > 0) {
        price = cachedProduct.price;
        source = 'Saved Catalog';
      } else if (price <= 0) {
        final demo = _demoByBarcode[barcode];
        if (demo != null) {
          price = demo.price;
          source = 'Open Food Facts';
          message = 'Found exact name online — tap Edit or Google to verify MRP.';
        }
      }

      return LookupResult(
        found: true,
        name: offResult.name,
        brand: offResult.brand,
        price: price,
        source: source,
        imageUrl: offResult.imageUrl,
        message: message,
      );
    }

    // 4. UPCitemdb (Android native only — blocked by browser CORS on web).
    final upcResult = await _lookupUpcItemDb(barcode);
    if (upcResult != null && upcResult.found) {
      return upcResult;
    }

    // 5. Saved catalog name without price, or starter demo catalog fallback.
    if (cachedProduct != null && cachedProduct.name.isNotEmpty) {
      return LookupResult(
        found: true,
        name: cleanProductName(cachedProduct.name),
        brand: cleanBrandName(cachedProduct.brand),
        price: cachedProduct.price,
        source: 'Saved Catalog',
        message: cachedProduct.price > 0
            ? 'Loaded from store history.'
            : 'Found saved name — tap Edit or Google Price to set MRP.',
      );
    }

    final demo = _demoByBarcode[barcode];
    if (demo != null) {
      return LookupResult(
        found: true,
        name: demo.name,
        brand: demo.brand,
        price: demo.price,
        source: 'Starter Catalog',
        message: 'Matched starter item — tap Edit or Google Price to verify.',
      );
    }

    return const LookupResult(
      found: false,
      source: 'Web Lookup',
      message: 'Not found — tap Google Price or Edit to enter details.',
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
        'q': '"$barcode" price MRP INR',
        'num': '5',
      });
      final response = await _client.get(uri).timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      if (data is! Map) return null;
      final items = data['items'];
      if (items is! List || items.isEmpty) return null;

      final first = Map<String, dynamic>.from(items.first as Map);
      final title = cleanProductName(first['title']?.toString() ?? '');
      final brand = cleanBrandName(_extractBrandFromTitle(title));

      var price = 0.0;
      for (final rawItem in items.take(5)) {
        if (rawItem is! Map) continue;
        final pagemap = rawItem['pagemap'];
        if (pagemap is Map) {
          final offers = pagemap['offer'];
          if (offers is List) {
            for (final offer in offers) {
              if (offer is Map && offer['price'] != null) {
                final cur = offer['pricecurrency']?.toString().toUpperCase() ?? '';
                if (cur.isEmpty || cur == 'INR') {
                  final parsed = double.tryParse(
                    offer['price'].toString().replaceAll(',', ''),
                  );
                  if (parsed != null && parsed > 0) {
                    price = parsed;
                    break;
                  }
                }
              }
            }
          }
        }
        if (price > 0) break;
        final combined =
            '${rawItem['title'] ?? ''} ${rawItem['snippet'] ?? ''}';
        price = _extractPriceFromText(combined);
        if (price > 0) break;
      }

      if (title.isEmpty) return null;
      return LookupResult(
        found: true,
        name: title,
        brand: brand,
        price: price,
        source: 'Google Search API',
        message: price > 0
            ? 'Found via Google Search — tap Edit if needed.'
            : 'Found via Google Search — tap Google Price or Edit for MRP.',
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
        {'fields': 'product_name,product_name_en,brands,image_small_url'},
      );
      final response = await _client
          .get(uri, headers: {'User-Agent': 'ScanBillAI/1.0 (Flutter POS)'})
          .timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      if (data is! Map || data['status'] != 1) return null;
      final product = data['product'];
      if (product is! Map) return null;

      final rawName =
          (product['product_name_en']?.toString().trim().isNotEmpty == true
                  ? product['product_name_en'].toString()
                  : product['product_name']?.toString() ?? '')
              .trim();
      final exactName = cleanProductName(rawName);
      final brand = cleanBrandName(product['brands']?.toString() ?? '');

      if (exactName.isEmpty) return null;
      return LookupResult(
        found: true,
        name: exactName,
        brand: brand,
        price: 0.0,
        source: 'Open Food Facts',
        imageUrl: product['image_small_url']?.toString(),
        message: 'Found exact name — tap Google Price or Edit for MRP.',
      );
    } catch (_) {
      return null;
    }
  }

  /// Queries Open Prices specifically for INR entries matching this barcode.
  Future<double?> _lookupOpenPricesInr(String barcode) async {
    try {
      final uri = Uri.https(
        'prices.openfoodfacts.org',
        '/api/v1/prices',
        {'product_code': barcode, 'currency': 'INR', 'page_size': '3'},
      );
      final response = await _client
          .get(uri, headers: {'User-Agent': 'ScanBillAI/1.0 (Flutter POS)'})
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      if (data is! Map) return null;
      final items = data['items'];
      if (items is! List || items.isEmpty) return null;
      for (final item in items) {
        if (item is Map && item['currency']?.toString().toUpperCase() == 'INR') {
          final parsed = (item['price'] as num?)?.toDouble();
          if (parsed != null && parsed > 0) return parsed;
        }
      }
      return null;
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
      final title = cleanProductName(first['title']?.toString() ?? '');
      final brand = cleanBrandName(first['brand']?.toString() ?? '');
      final lowestPrice =
          (first['lowest_recorded_price'] as num?)?.toDouble() ?? 0.0;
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
            ? 'Found exact name & reference price — tap Edit to verify MRP.'
            : 'Found exact name — tap Google Price or Edit for MRP.',
      );
    } catch (_) {
      return null;
    }
  }

  double _extractPriceFromText(String text) {
    final inrMatch = RegExp(
      r'(?:₹|Rs\.?|INR|MRP\s*[:\-]?\s*₹?)\s*([0-9]{1,6}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    ).firstMatch(text);
    if (inrMatch != null) {
      final cleaned = inrMatch.group(1)!.replaceAll(',', '');
      return double.tryParse(cleaned) ?? 0.0;
    }
    return 0.0;
  }

  String _extractBrandFromTitle(String title) {
    final words =
        title.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '';
    return words.first.replaceAll(RegExp(r"[^A-Za-z0-9&'-]"), '');
  }
}
