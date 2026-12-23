import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

class PacketScanResult {
  final String name;
  final String brand;
  final double price;
  final String rawText;

  const PacketScanResult({
    this.name = '',
    this.brand = '',
    this.price = 0.0,
    this.rawText = '',
  });

  bool get hasAnyData => name.isNotEmpty || price > 0;
}

class PacketOcrService {
  static final ImagePicker _picker = ImagePicker();

  /// Captures a photo of the product packet/MRP label and extracts
  /// product name and Indian MRP using on-device ML Kit OCR (free & offline).
  /// Returns null if the user cancelled the camera.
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

    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFilePath(file.path);
      final recognized = await recognizer.processImage(inputImage);
      return parsePacketText(recognized.text);
    } finally {
      await recognizer.close();
    }
  }

  /// Pure-Dart parser for OCR text from Indian retail product packets.
  /// Extracts Indian MRP (₹) and the cleanest candidate product name.
  static PacketScanResult parsePacketText(String rawText) {
    final lines = rawText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final price = _extractMrp(rawText);
    final name = _extractProductName(lines);

    return PacketScanResult(
      name: name,
      brand: '',
      price: price,
      rawText: rawText,
    );
  }

  static double _extractMrp(String text) {
    // 1. Highest priority: explicit MRP label (e.g., "MRP Rs. 60.00", "M.R.P. ₹ 120", "MRP: 45/-")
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
      // Skip lines that are mostly digits, dates, or symbols.
      final letters = RegExp(r'[A-Za-z]').allMatches(line).length;
      if (letters < 3 || letters < line.length * 0.45) continue;
      if (RegExp(r'₹|Rs\.?|INR|/\-', caseSensitive: false).hasMatch(line)) {
        continue;
      }

      // Favor earlier lines (usually brand/product title) and readable length.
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
