import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/bill_models.dart';

class StorageService {
  static const String _settingsKey = 'scanbill_settings_v1';
  static const String _invoicesKey = 'scanbill_invoices_v1';
  static const String _catalogKey = 'scanbill_catalog_v1';

  Future<ShopSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_settingsKey);
    if (raw == null || raw.isEmpty) return const ShopSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return ShopSettings.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return const ShopSettings();
  }

  Future<void> saveSettings(ShopSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
  }

  Future<List<Invoice>> loadInvoices() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_invoicesKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => Invoice.fromJson(Map<String, dynamic>.from(e)))
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      }
    } catch (_) {}
    return [];
  }

  Future<void> saveInvoices(List<Invoice> invoices) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = invoices.map((e) => e.toJson()).toList();
    await prefs.setString(_invoicesKey, jsonEncode(payload));
  }

  Future<List<CatalogProduct>> loadCatalog() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_catalogKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => CatalogProduct.fromJson(Map<String, dynamic>.from(e)))
            .toList()
          ..sort((a, b) {
            final bySold = b.soldCount.compareTo(a.soldCount);
            if (bySold != 0) return bySold;
            return b.lastUsedAt.compareTo(a.lastUsedAt);
          });
      }
    } catch (_) {}
    return [];
  }

  Future<void> saveCatalog(List<CatalogProduct> products) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = products.map((e) => e.toJson()).toList();
    await prefs.setString(_catalogKey, jsonEncode(payload));
  }
}
