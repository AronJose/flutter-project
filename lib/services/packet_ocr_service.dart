import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

enum ProductCategory { grocery, electronics, general }

extension ProductCategoryExt on ProductCategory {
  String get label => switch (this) {
        ProductCategory.grocery => 'Grocery',
        ProductCategory.electronics => 'Electronics',
        ProductCategory.general => 'General',
      };

  String get specStepTitle => switch (this) {
        ProductCategory.grocery => 'Point camera at Weight / Size',
        ProductCategory.electronics => 'Point camera at Specs / Model / Watt',
        ProductCategory.general => 'Point camera at Weight / Size / Spec',
      };

  String get specStepHint => switch (this) {
        ProductCategory.grocery => 'Example: 100g, 500ml, 1kg, 2L, 6 pcs',
        ProductCategory.electronics =>
          'Example: 65W, 240V, 5000mAh, 8GB/128GB, Model',
        ProductCategory.general => 'Example: 100g, 20W, 128GB, 32 inch, or Skip',
      };

  String get specChipLabel => switch (this) {
        ProductCategory.grocery => 'Weight',
        ProductCategory.electronics => 'Specs',
        ProductCategory.general => 'Size/Spec',
      };
}

class PacketScanResult {
  final String name;
  final String brand;
  final String weight;
  final ProductCategory category;
  final double price;
  final String rawText;

  const PacketScanResult({
    this.name = '',
    this.brand = '',
    this.weight = '',
    this.category = ProductCategory.general,
    this.price = 0.0,
    this.rawText = '',
  });

  /// Combines name and optional spec/weight cleanly for billing
  /// (e.g., "Amul Butter 100g" or "USB-C Charger 65W").
  String get fullName {
    final cleanName = name.trim();
    final cleanSpec = weight.trim();
    if (cleanSpec.isEmpty) return cleanName;
    if (cleanName.toLowerCase().contains(cleanSpec.toLowerCase())) {
      return cleanName;
    }
    return '$cleanName $cleanSpec'.trim();
  }

  bool get hasAnyData => name.isNotEmpty || weight.isNotEmpty || price > 0;
}

class PacketOcrService {
  static final ImagePicker _picker = ImagePicker();

  static final RegExp _electronicsKeywords = RegExp(
    r'\b(watt|watts|volt|volts|amp|mah|ram|rom|gb|tb|ssd|hdd|usb|type[\s\-]?c|'
    r'hdmi|led|lcd|oled|bulb|tube|fan|mixer|grinder|iron|heater|kettle|'
    r'charger|adapter|power\s*bank|cable|earbuds|headphone|speaker|bluetooth|'
    r'phone|mobile|tablet|laptop|tv|monitor|camera|battery|inverter|stabilizer|'
    r'switch|socket|extension|trimmer|razor|dryer|ac|fridge|refrigerator|'
    r'washing\s*machine|microwave|router|wifi|smartwatch|watch)\b',
    caseSensitive: false,
  );

  static final RegExp _groceryKeywords = RegExp(
    r'\b(milk|butter|curd|cheese|ghee|oil|rice|wheat|atta|dal|sugar|salt|tea|'
    r'coffee|masala|spice|noodle|noodles|biscuit|cookie|chips|snack|bread|cake|'
    r'juice|drink|soda|cola|water|soap|shampoo|detergent|paste|sauce|jam|'
    r'honey|flour|oats|cereal|chocolate|sweet|pickle|tomato|onion|potato|'
    r'apple|banana|mango|vegetable|fruit|fssai)\b',
    caseSensitive: false,
  );

  /// Detects likely product category from product name or OCR text.
  static ProductCategory detectCategory(String text) {
    if (_electronicsKeywords.hasMatch(text)) {
      return ProductCategory.electronics;
    }
    if (_groceryKeywords.hasMatch(text)) {
      return ProductCategory.grocery;
    }
    return ProductCategory.general;
  }

  /// Captures a photo of the product packet/label and extracts
  /// product name, category-aware spec/weight, and Indian MRP using ML Kit OCR.
  static Future<PacketScanResult?> scanPacketFromCamera({
    ImageSource source = ImageSource.camera,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError(
        'Packet OCR uses on-device ML Kit and works on the Android/iOS app.',
      );
    }

    final file = await _picker.pickImage(
      source: source,
      imageQuality: 90,
      maxWidth: 1600,
    );
    if (file == null) return null;

    return recognizeFromFilePath(file.path);
  }

  /// Runs on-device ML Kit OCR on an existing image file path.
  static Future<PacketScanResult> recognizeFromFilePath(String path) async {
    if (kIsWeb) {
      throw UnsupportedError(
        'Packet OCR uses on-device ML Kit and works on the Android/iOS app.',
      );
    }
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFilePath(path);
      final recognized = await recognizer.processImage(inputImage);
      return parsePacketText(recognized.text);
    } finally {
      await recognizer.close();
    }
  }

  /// Pure-Dart parser for OCR text from grocery, electronics, or general retail labels.
  static PacketScanResult parsePacketText(
    String rawText, {
    ProductCategory? categoryOverride,
  }) {
    final lines = rawText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final price = extractMrp(rawText);
    final name = _extractProductName(lines);
    final detectedCategory =
        categoryOverride ?? detectCategory('$name\n$rawText');
    final spec = extractSpecs(rawText, category: detectedCategory);

    return PacketScanResult(
      name: name,
      brand: '',
      weight: spec,
      category: detectedCategory,
      price: price,
      rawText: rawText,
    );
  }

  static double extractMrp(String text) {
    // Remove per-unit rate annotations like "(₹ 0.70/g)", "Rs. 1.53 Per g", "₹0.50/ml"
    // so they are never mistaken for the product's actual MRP.
    final cleaned = text.replaceAll(
      RegExp(
        r'(?:₹|Rs\.?|INR)?\s*[0-9]+(?:\.[0-9]{1,2})?\s*(?:/|per\s+)(?:g|gm|gms|kg|ml|l|ltr|unit|pc|pcs|tab|cap)\b',
        caseSensitive: false,
      ),
      ' ',
    );

    final mrpPatterns = [
      // 1. Direct MRP label (e.g., "MRP Rs. 60.00", "M.R.P. ₹ 120", "MRP: 45/-")
      RegExp(
        r'M\.?\s*R\.?\s*P\.?\s*[:\-]?\s*(?:Rs\.?|₹|INR)?\s*([0-9]{1,6}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)',
        caseSensitive: false,
      ),
      // 2. MRP separated by "Incl. of all taxes" (e.g., Tata Soulfull: "MRP ₹\nIncl. of all taxes\n489")
      RegExp(
        r'M\.?\s*R\.?\s*P\.?[\s\S]{0,60}?(?:incl\.?\s*of\s*all\s*taxes|inclusive\s*of\s*all\s*taxes)[\s\S]{0,40}?([0-9]{1,6}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)',
        caseSensitive: false,
      ),
      // 3. Explicit currency symbol (e.g., "₹ 260.00", "Rs. 489")
      RegExp(
        r'(?:₹|Rs\.?|INR)\s*[:\-]?\s*([0-9]{1,6}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)',
        caseSensitive: false,
      ),
      // 4. Trailing "/-" format (e.g., "45/-")
      RegExp(
        r'([0-9]{1,5}(?:\.[0-9]{1,2})?)\s*/\s*-',
        caseSensitive: false,
      ),
    ];

    for (final pattern in mrpPatterns) {
      for (final match in pattern.allMatches(cleaned)) {
        final raw = match.group(1)?.replaceAll(',', '');
        final val = double.tryParse(raw ?? '');
        if (val != null && val > 0 && val <= 500000) {
          return val;
        }
      }
    }
    return 0.0;
  }

  /// Extracts category-appropriate specs:
  /// - Grocery: weight/volume/count (e.g., 100g, 500ml, 1kg, 2L)
  /// - Electronics: watt/volt/mAh/RAM/GB/TB/inch/model (e.g., 65W, 8GB/128GB, 240V)
  /// - General: electronics specs first, then grocery weight/size.
  static String extractSpecs(
    String text, {
    ProductCategory category = ProductCategory.general,
  }) {
    if (category == ProductCategory.grocery) {
      return extractWeight(text);
    }
    if (category == ProductCategory.electronics) {
      final elec = extractElectronicsSpec(text);
      if (elec.isNotEmpty) return elec;
      return extractWeight(text);
    }
    // General: pick whichever spec matches clearly.
    final elec = extractElectronicsSpec(text);
    if (elec.isNotEmpty) return elec;
    return extractWeight(text);
  }

  static String extractElectronicsSpec(String text) {
    final parts = <String>[];

    void addMatch(RegExp pattern, String Function(Match) format) {
      final m = pattern.firstMatch(text);
      if (m != null) {
        final value = format(m).trim();
        if (value.isNotEmpty && !parts.contains(value)) {
          parts.add(value);
        }
      }
    }

    // RAM/Storage combo (e.g. "8GB / 128GB" or "6GB RAM 128GB")
    final combo = RegExp(
      r'\b([1-9][0-9]?\s*GB)\s*(?:RAM\s*)?[/+,]\s*([0-9]{2,4}\s*(?:GB|TB))',
      caseSensitive: false,
    ).firstMatch(text);
    if (combo != null) {
      parts.add(
        '${combo.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase()}/${combo.group(2)!.replaceAll(RegExp(r'\s+'), '').toUpperCase()}',
      );
    } else {
      addMatch(
        RegExp(r'\b([0-9]{1,4})\s*(GB|TB)\b', caseSensitive: false),
        (m) => '${m.group(1)}${m.group(2)!.toUpperCase()}',
      );
    }

    // Watt / Volt / Amp / mAh
    addMatch(
      RegExp(r'\b([0-9]{1,4}(?:\.[0-9]+)?)\s*(W|Watt|Watts)\b',
          caseSensitive: false),
      (m) => '${m.group(1)}W',
    );
    addMatch(
      RegExp(r'\b([0-9]{1,4})\s*(mAh)\b', caseSensitive: false),
      (m) => '${m.group(1)}mAh',
    );
    addMatch(
      RegExp(r'\b([0-9]{1,3}(?:\.[0-9]+)?)\s*(V|Volt|Volts)\b',
          caseSensitive: false),
      (m) => '${m.group(1)}V',
    );

    // Screen/item size (e.g. 32 inch, 6.5")
    if (parts.isEmpty) {
      addMatch(
        RegExp(r'\b([0-9]{1,3}(?:\.[0-9]+)?)\s*(?:inch|inches|")\b',
            caseSensitive: false),
        (m) => '${m.group(1)}"',
      );
    }

    // Model number (e.g. Model: A2345 / Model No. X100)
    if (parts.isEmpty) {
      addMatch(
        RegExp(r'\bmodel(?:\s*no\.?)?\s*[:\-]?\s*([A-Z0-9\-]{3,16})\b',
            caseSensitive: false),
        (m) => 'Model ${m.group(1)!.toUpperCase()}',
      );
    }

    return parts.take(2).join(' ');
  }

  static String extractWeight(String text) {
    final match = RegExp(
      r'\b([0-9]{1,4}(?:\.[0-9]{1,2})?)\s*(kg|g|gm|gms|grams|ml|l|ltr|litre|liters|pcs|pack|fl\s*oz|oz)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (match == null) return '';
    final numPart = match.group(1)!.trim();
    final unitPart = match.group(2)!.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final normalizedUnit = switch (unitPart) {
      'gm' || 'gms' || 'grams' => 'g',
      'ltr' || 'litre' || 'liters' => 'L',
      'l' => 'L',
      _ => unitPart,
    };
    return '$numPart$normalizedUnit';
  }

  static final RegExp _boilerplateLine = RegExp(
    r'\b(m\.?r\.?p\.?|incl\.?|inclusive|all taxes|net\s*(wt|weight|qty|vol|volume)|'
    r'mfd|mfg|pkd|packed|exp|expiry|use\s*by|best\s*before|batch|lot\s*no|'
    r'fssai|lic\.?\s*no|customer\s*care|toll\s*free|ingredients|nutrition|'
    r'store\s*in|cool\s*and\s*dry|keep\s*away|made\s*in|marketed\s*by|'
    r'manufactured\s*by|regd\.?\s*office|copyright|www\.|http|@)\b',
    caseSensitive: false,
  );

  static String _extractProductName(List<String> lines) {
    String best = '';
    int bestScore = -1;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.length < 3 || line.length > 52) continue;
      if (_boilerplateLine.hasMatch(line)) continue;
      final letters = RegExp(r'[A-Za-z]').allMatches(line).length;
      final alnum = RegExp(r'[A-Za-z0-9]').allMatches(line).length;
      if (letters < 2 || alnum < line.length * 0.5) continue;
      if (RegExp(r'₹|Rs\.?|INR|/\-', caseSensitive: false).hasMatch(line)) {
        continue;
      }

      var score = 100 - (i * 8);
      if (i == 0) score += 20;
      if (line.length >= 4 && line.length <= 36) score += 10;
      final words = line.split(' ').where((w) => w.isNotEmpty).length;
      if (words >= 2 && words <= 5) score += 8;

      if (score > bestScore) {
        bestScore = score;
        best = line;
      }
    }

    return best.replaceAll(RegExp(r'[,;|:\-]+$'), '').trim();
  }
}
