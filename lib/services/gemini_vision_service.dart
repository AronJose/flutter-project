import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'packet_ocr_service.dart';

class GeminiVisionService {
  static final ImagePicker _picker = ImagePicker();

  static const String _prompt = '''
Analyze this retail product photo carefully (Indian market).
Return ONLY valid JSON with these exact keys and no extra text:
{
  "name": "exact product name without weight or marketing fluff",
  "brand": "brand name",
  "category": "grocery" or "electronics" or "general",
  "spec": "exact printed weight/size for grocery (e.g. 700 g, 170 g, 500 ml) or specs for electronics (e.g. 65W, 8GB/128GB, 240V, model)",
  "price": numeric Indian MRP in INR as a number (e.g. 489 or 260), or 0 if not clearly visible. Ignore per-unit rates like Rs 0.70/g or Rs 1.53 per g.
}
''';

  /// Captures a photo with the camera and analyzes it via Gemini Vision API.
  /// Returns null if the user cancelled the camera.
  static Future<PacketScanResult?> captureAndAnalyze({
    required String apiKey,
    ImageSource source = ImageSource.camera,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError('Use Android/iOS app for camera AI photo scan.');
    }
    final file = await _picker.pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 1280,
    );
    if (file == null) return null;
    return analyzeImageFile(file.path, apiKey: apiKey);
  }

  /// Sends an image file to Gemini 2.5 Flash Vision API and returns structured product details.
  static Future<PacketScanResult> analyzeImageFile(
    String path, {
    required String apiKey,
    http.Client? client,
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw ArgumentError('Gemini API key is empty.');
    }

    final bytes = await File(path).readAsBytes();
    final base64Image = base64Encode(bytes);
    final lower = path.toLowerCase();
    final mimeType = lower.endsWith('.png') ? 'image/png' : 'image/jpeg';

    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/models/gemini-2.5-flash:generateContent',
      {'key': cleanKey},
    );

    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': _prompt},
            {
              'inline_data': {
                'mime_type': mimeType,
                'data': base64Image,
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.1,
        'responseMimeType': 'application/json',
      },
    });

    final httpClient = client ?? http.Client();
    final shouldClose = client == null;
    try {
      final response = await httpClient
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: body,
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        throw Exception('Gemini API error (${response.statusCode})');
      }

      final data = jsonDecode(response.body);
      final candidates = data is Map ? data['candidates'] : null;
      if (candidates is! List || candidates.isEmpty) {
        return const PacketScanResult();
      }
      final content = (candidates.first as Map)['content'];
      final parts = content is Map ? content['parts'] : null;
      if (parts is! List || parts.isEmpty) {
        return const PacketScanResult();
      }
      final text = (parts.first as Map)['text']?.toString() ?? '';
      return parseGeminiJson(text);
    } finally {
      if (shouldClose) httpClient.close();
    }
  }

  /// Pure-Dart parser for Gemini JSON responses (strips optional markdown fences).
  static PacketScanResult parseGeminiJson(String rawText) {
    var cleaned = rawText.trim();
    cleaned = cleaned.replaceAll(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '');
    cleaned = cleaned.replaceAll(RegExp(r'\s*```$'), '');
    cleaned = cleaned.trim();

    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start != -1 && end > start) {
      cleaned = cleaned.substring(start, end + 1);
    }

    final decoded = jsonDecode(cleaned);
    if (decoded is! Map) return const PacketScanResult();

    final map = Map<String, dynamic>.from(decoded);
    final rawCategory = map['category']?.toString().toLowerCase().trim() ?? '';
    final category = switch (rawCategory) {
      'grocery' => ProductCategory.grocery,
      'electronics' => ProductCategory.electronics,
      _ => ProductCategory.general,
    };

    final rawPrice = map['price'];
    double price = 0.0;
    if (rawPrice is num) {
      price = rawPrice.toDouble();
    } else if (rawPrice is String) {
      price = double.tryParse(rawPrice.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
    }

    return PacketScanResult(
      name: map['name']?.toString().trim() ?? '',
      brand: map['brand']?.toString().trim() ?? '',
      weight: map['spec']?.toString().trim() ?? '',
      category: category,
      price: price > 0 ? price : 0.0,
      rawText: rawText,
    );
  }
}
