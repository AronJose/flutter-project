import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

class PacketScanResult {
  final String name;
  final String brand;
  final String weight;
  final double price;
  final String rawText;

  const PacketScanResult({
    this.name = '',
    this.brand = '',
    this.weight = '',
    this.price = 0.0,
    this.rawText = '',
  });

  /// Combines name and optional weight cleanly for billing (e.g., "Amul Butter 100g").
  String get fullName {
    final cleanName = name.trim();
    final cleanWeight = weight.trim();
    if (cleanWeight.isEmpty) return cleanName;
    if (cleanName.toLowerCase().contains(cleanWeight.toLowerCase())) {
      return cleanName;
    }
    return '$cleanName $cleanWeight'.trim();
  }

  bool get hasAnyData => name.isNotEmpty || weight.isNotEmpty || price > 0;
}

class PacketOcrService {
  static final ImagePicker _picker = ImagePicker();

  /// Captures a photo of the product packet/MRP label and extracts
  /// product name, weight, and Indian MRP using on-device ML Kit OCR (free & offline).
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

  /// Pure-Dart parser for OCR text from Indian retail product packets.
  /// Extracts Indian MRP (₹), weight/size (g/kg/ml/L), and the cleanest product name.
  static PacketScanResult parsePacketText(String rawText) {
    final lines = rawText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final price = extractMrp(rawText);
    final weight = extractWeight(rawText);
    final name = _extractProductName(lines);

    return PacketScanResult(
      name: name,
      brand: '',
      weight: weight,
      price: price,
      rawText: rawText,
    );
  }

  static double extractMrp(String text) {
    final mrpPatterns = [
      RegExp(
        r'M\.?\s*R\.?\s*P\.?\s*[:\-]?\s*(?:Rs\.?|₹|INR)?\s*([0-9]{1,5}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)',
        caseSensitive: false,
      ),
      RegExp(
        r'(?:₹|Rs\.?|INR)\s*[:\-]?\s*([0-9]{1,5}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)',
        caseSensitive: false,
      ),
      RegExp(
        r'([0-9]{1,5}(?:\.[0-9]{1,2})?)\s*/\s*-',
        caseSensitive: false,
      ),
    ];

    for (final pattern in mrpPatterns) {
      for (final match in pattern.allMatches(text)) {
        final raw = match.group(1)?.replaceAll(',', '');
        final val = double.tryParse(raw ?? '');
        if (val != null && val > 0 && val <= 100000) {
          return val;
        }
      }
    }
    return 0.0;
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
      if (letters < 3 || letters < line.length * 0.45) continue;
      if (RegExp(r'₹|Rs\.?|INR|/\-', caseSensitive: false).hasMatch(line)) {
        continue;
      }

      var score = 100 - (i * 4);
      if (line.length >= 6 && line.length <= 36) score += 15;
      final words = line.split(' ').where((w) => w.isNotEmpty).length;
      if (words >= 2 && words <= 5) score += 15;

      if (score > bestScore) {
        bestScore = score;
        best = line;
      }
    }

    return best.replaceAll(RegExp(r'[,;|:\-]+$'), '').trim();
  }
}
