import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../models/bill_models.dart';
import '../services/product_lookup_service.dart';
import '../services/storage_service.dart';

enum EnqueueOutcome {
  ignored,
  queuedNew,
  quantityUpdated,
  alreadyQueued,
}

class EnqueueResult {
  final EnqueueOutcome outcome;
  final String barcode;
  final String? entryId;
  final int quantity;
  final String message;

  const EnqueueResult({
    required this.outcome,
    required this.barcode,
    this.entryId,
    this.quantity = 1,
    required this.message,
  });

  bool get accepted => outcome != EnqueueOutcome.ignored;
}

class BillingController extends ChangeNotifier {
  final ProductLookupService _lookupService;
  final StorageService _storageService;

  ShopSettings _settings = const ShopSettings();
  final List<Invoice> _savedInvoices = [];
  final List<CatalogProduct> _catalog = [];
  final List<BillItem> _items = [];
  final List<QueueEntry> _queueLog = [];
  final Queue<String> _pendingQueueIds = Queue<String>();

  bool _isProcessingQueue = false;
  bool _initialized = false;
  int _idCounter = 0;

  String _customerName = '';
  String _customerEmail = '';
  String _customerPhone = '';
  double _discount = 0.0;
  double _taxRate = 0.0;
  Invoice? _lastSavedInvoice;

  BillingController({
    ProductLookupService? lookupService,
    StorageService? storageService,
  })  : _lookupService = lookupService ?? ProductLookupService(),
        _storageService = storageService ?? StorageService();

  ShopSettings get settings => _settings;
  List<Invoice> get savedInvoices => List.unmodifiable(_savedInvoices);
  List<CatalogProduct> get catalog => List.unmodifiable(_catalog);
  List<BillItem> get items => List.unmodifiable(_items);
  List<QueueEntry> get queueLog => List.unmodifiable(_queueLog);
  bool get isProcessingQueue => _isProcessingQueue;
  bool get initialized => _initialized;
  bool get hasRealSalesHistory => _catalog.isNotEmpty;

  int get pendingCount => _queueLog
      .where((e) =>
          e.status == LookupStatus.queued || e.status == LookupStatus.searching)
      .length;

  int get needsAttentionCount => _queueLog
      .where((e) =>
          e.status == LookupStatus.needsPrice ||
          e.status == LookupStatus.notFound ||
          e.status == LookupStatus.error)
      .length;

  String get customerName => _customerName;
  String get customerEmail => _customerEmail;
  String get customerPhone => _customerPhone;
  double get discount => _discount;
  double get taxRate => _taxRate;
  Invoice? get lastSavedInvoice => _lastSavedInvoice;

  int get totalQuantity => _items.fold(0, (sum, i) => sum + i.quantity);
  double get subtotal => _items.fold(0.0, (sum, i) => sum + i.lineTotal);
  double get discountAmount => _discount.clamp(0.0, subtotal);
  double get taxableAmount => (subtotal - discountAmount).clamp(0.0, subtotal);
  double get taxAmount => taxableAmount * (_taxRate / 100.0);
  double get grandTotal => taxableAmount + taxAmount;

  String formatMoney(double value) =>
      formatIndianCurrency(value, symbol: _settings.currencySymbol);

  String _nextId(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}';

  /// Normalizes EAN-13 / UPC-A variants with leading zeros so the same barcode matches.
  String canonicalBarcode(String raw) {
    final trimmed = raw.trim();
    if (RegExp(r'^\d+$').hasMatch(trimmed) && trimmed.length > 8) {
      final stripped = trimmed.replaceFirst(RegExp(r'^0+'), '');
      return stripped.isEmpty ? trimmed : stripped;
    }
    return trimmed;
  }

  /// Dynamic suggestions driven by most-selling products in this app's history
  /// (plus live query filtering by name, brand, or barcode).
  List<CatalogProduct> suggestedProducts({String query = '', int limit = 8}) {
    final pool = _catalog.isNotEmpty
        ? _catalog
        : ProductLookupService.demoCatalog
            .map(
              (d) => CatalogProduct(
                barcode: d.barcode,
                name: d.name,
                brand: d.brand,
                price: d.price,
                soldCount: 0,
                lastUsedAt: DateTime.fromMillisecondsSinceEpoch(0),
                source: 'Popular',
              ),
            )
            .toList();

    final q = query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? pool
        : pool.where((p) {
            return p.name.toLowerCase().contains(q) ||
                p.brand.toLowerCase().contains(q) ||
                p.barcode.toLowerCase().contains(q);
          }).toList();

    filtered.sort((a, b) {
      final bySold = b.soldCount.compareTo(a.soldCount);
      if (bySold != 0) return bySold;
      return b.lastUsedAt.compareTo(a.lastUsedAt);
    });
    return filtered.take(limit).toList();
  }

  CatalogProduct? findCatalogProductByBarcode(String barcode) {
    final key = canonicalBarcode(barcode);
    for (final p in _catalog) {
      if (canonicalBarcode(p.barcode) == key) return p;
    }
    return null;
  }

  int _findItemIndexByBarcode(String barcode) {
    final key = canonicalBarcode(barcode);
    return _items.indexWhere((i) => canonicalBarcode(i.barcode) == key);
  }

  int _findItemIndexByNameBrand(String name, String brand) {
    final normName = name.trim().toLowerCase();
    final normBrand = brand.trim().toLowerCase();
    if (normName.isEmpty) return -1;
    return _items.indexWhere(
      (i) =>
          i.name.trim().toLowerCase() == normName &&
          i.brand.trim().toLowerCase() == normBrand,
    );
  }

  int _findQueueIndexByBarcode(String barcode) {
    final key = canonicalBarcode(barcode);
    return _queueLog.indexWhere((e) => canonicalBarcode(e.barcode) == key);
  }

  QueueEntry? findQueueEntryById(String? entryId) {
    if (entryId == null) return null;
    for (final entry in _queueLog) {
      if (entry.id == entryId) return entry;
    }
    return null;
  }

  QueueEntry? findQueueEntryByBarcode(String barcode) {
    final idx = _findQueueIndexByBarcode(barcode);
    return idx == -1 ? null : _queueLog[idx];
  }

  Future<void> init() async {
    if (_initialized) return;
    _settings = await _storageService.loadSettings();
    _taxRate = _settings.defaultTaxRate;
    final loaded = await _storageService.loadInvoices();
    _savedInvoices
      ..clear()
      ..addAll(loaded);
    final loadedCatalog = await _storageService.loadCatalog();
    _catalog
      ..clear()
      ..addAll(loadedCatalog);
    _initialized = true;
    notifyListeners();
  }

  Future<void> _upsertCatalog({
    required String barcode,
    required String name,
    required String brand,
    required double price,
    required String source,
    int soldDelta = 0,
  }) async {
    final cleanBarcode = barcode.trim();
    final cleanName = ProductLookupService.cleanProductName(name);
    if (cleanName.isEmpty) return;

    final now = DateTime.now();
    final idx = cleanBarcode.isNotEmpty
        ? _catalog.indexWhere(
            (p) => canonicalBarcode(p.barcode) == canonicalBarcode(cleanBarcode),
          )
        : _catalog.indexWhere(
            (p) =>
                p.name.toLowerCase() == cleanName.toLowerCase() &&
                p.brand.toLowerCase() == brand.trim().toLowerCase(),
          );

    if (idx != -1) {
      final current = _catalog[idx];
      _catalog[idx] = current.copyWith(
        name: cleanName,
        brand: brand.trim().isNotEmpty ? brand.trim() : current.brand,
        price: price > 0 ? price : current.price,
        soldCount: current.soldCount + soldDelta,
        lastUsedAt: now,
        source: source,
      );
    } else {
      _catalog.add(
        CatalogProduct(
          barcode: cleanBarcode,
          name: cleanName,
          brand: brand.trim(),
          price: price,
          soldCount: soldDelta > 0 ? soldDelta : 1,
          lastUsedAt: now,
          source: source,
        ),
      );
    }

    _catalog.sort((a, b) {
      final bySold = b.soldCount.compareTo(a.soldCount);
      if (bySold != 0) return bySold;
      return b.lastUsedAt.compareTo(a.lastUsedAt);
    });
    await _storageService.saveCatalog(_catalog);
  }

  /// Adds a scanned barcode into the AI Bot lookup queue without duplicating rows.
  EnqueueResult enqueueBarcode(
    String rawBarcode, {
    bool incrementIfPending = true,
  }) {
    final barcode = rawBarcode.trim();
    if (barcode.isEmpty) {
      return const EnqueueResult(
        outcome: EnqueueOutcome.ignored,
        barcode: '',
        message: 'Empty barcode ignored.',
      );
    }

    final now = DateTime.now();

    // 1. Already in cart -> update ONLY quantity, never add a duplicate row.
    final existingCartIdx = _findItemIndexByBarcode(barcode);
    if (existingCartIdx != -1) {
      final existing = _items[existingCartIdx];
      final newQty = existing.quantity + 1;
      _items[existingCartIdx] = existing.copyWith(quantity: newQty);

      final qIdx = _findQueueIndexByBarcode(barcode);
      final updatedEntry = qIdx != -1
          ? _queueLog.removeAt(qIdx).copyWith(
                status: existing.needsPrice
                    ? LookupStatus.needsPrice
                    : LookupStatus.found,
                source: existing.source,
                matchedName: existing.name,
                matchedBrand: existing.brand,
                matchedPrice: existing.price,
                quantity: newQty,
                isQuantityUpdate: true,
                createdAt: now,
                itemId: existing.id,
                message: 'Quantity updated to $newQty',
              )
          : QueueEntry(
              id: _nextId('q'),
              barcode: barcode,
              status: existing.needsPrice
                  ? LookupStatus.needsPrice
                  : LookupStatus.found,
              source: existing.source,
              matchedName: existing.name,
              matchedBrand: existing.brand,
              matchedPrice: existing.price,
              quantity: newQty,
              isQuantityUpdate: true,
              createdAt: now,
              itemId: existing.id,
              message: 'Quantity updated to $newQty',
            );

      _queueLog.insert(0, updatedEntry);
      _lastSavedInvoice = null;
      notifyListeners();
      return EnqueueResult(
        outcome: EnqueueOutcome.quantityUpdated,
        barcode: barcode,
        entryId: updatedEntry.id,
        quantity: newQty,
        message: '${existing.name} • Qty $newQty',
      );
    }

    // 2. Already in queue log -> reuse the single row instead of creating duplicates.
    final existingQueueIdx = _findQueueIndexByBarcode(barcode);
    if (existingQueueIdx != -1) {
      final current = _queueLog[existingQueueIdx];
      if (current.status == LookupStatus.queued ||
          current.status == LookupStatus.searching) {
        final nextRepeat =
            incrementIfPending ? current.pendingRepeat + 1 : current.pendingRepeat;
        final plannedQty = 1 + nextRepeat;
        if (incrementIfPending) {
          _queueLog[existingQueueIdx] = current.copyWith(
            pendingRepeat: nextRepeat,
            quantity: plannedQty,
            message: 'Already searching — will add Qty $plannedQty',
          );
          notifyListeners();
        }
        return EnqueueResult(
          outcome: EnqueueOutcome.alreadyQueued,
          barcode: barcode,
          entryId: current.id,
          quantity: plannedQty,
          message: 'Already searching $barcode (Qty $plannedQty)',
        );
      }

      // Previously not found / error -> retry using the SAME row.
      final retried = _queueLog.removeAt(existingQueueIdx).copyWith(
            status: LookupStatus.queued,
            message: 'Retrying lookup...',
            isQuantityUpdate: false,
            createdAt: now,
          );
      _queueLog.insert(0, retried);
      _pendingQueueIds.add(retried.id);
      notifyListeners();
      _drainQueue();
      return EnqueueResult(
        outcome: EnqueueOutcome.queuedNew,
        barcode: barcode,
        entryId: retried.id,
        quantity: retried.quantity,
        message: 'Retrying lookup for $barcode',
      );
    }

    // 3. Brand new barcode -> add one queue entry and process sequentially.
    final entryId = _nextId('q');
    _queueLog.insert(
      0,
      QueueEntry(
        id: entryId,
        barcode: barcode,
        status: LookupStatus.queued,
        message: 'Queued for lookup...',
        quantity: 1,
        pendingRepeat: 0,
        isQuantityUpdate: false,
        createdAt: now,
      ),
    );
    _pendingQueueIds.add(entryId);
    notifyListeners();
    _drainQueue();
    return EnqueueResult(
      outcome: EnqueueOutcome.queuedNew,
      barcode: barcode,
      entryId: entryId,
      quantity: 1,
      message: 'Queued barcode $barcode',
    );
  }

  Future<void> _drainQueue() async {
    if (_isProcessingQueue) return;
    _isProcessingQueue = true;
    notifyListeners();

    while (_pendingQueueIds.isNotEmpty) {
      final entryId = _pendingQueueIds.removeFirst();
      final idx = _queueLog.indexWhere((e) => e.id == entryId);
      if (idx == -1) continue;

      final barcode = _queueLog[idx].barcode;
      _queueLog[idx] = _queueLog[idx].copyWith(
        status: LookupStatus.searching,
        message: _settings.hasGoogleSearchConfig
            ? 'Searching Google & price databases...'
            : 'Searching exact name & INR price...',
      );
      notifyListeners();

      try {
        final cached = findCatalogProductByBarcode(barcode);
        final result = await _lookupService.lookupBarcode(
          barcode,
          settings: _settings,
          cachedProduct: cached,
        );

        final refreshedIdx = _queueLog.indexWhere((e) => e.id == entryId);
        if (refreshedIdx == -1) continue;
        final currentEntry = _queueLog[refreshedIdx];
        final addQty = 1 + currentEntry.pendingRepeat;

        if (result.found) {
          var existingCartIdx = _findItemIndexByBarcode(barcode);
          if (existingCartIdx == -1) {
            existingCartIdx =
                _findItemIndexByNameBrand(result.name, result.brand);
          }

          late String itemId;
          late int finalQty;
          late bool wasDuplicate;
          late double finalPrice;
          late String finalName;
          late String finalBrand;

          if (existingCartIdx != -1) {
            final current = _items[existingCartIdx];
            itemId = current.id;
            finalQty = current.quantity + addQty;
            wasDuplicate = true;
            finalPrice = current.price > 0 ? current.price : result.price;
            finalName = current.name;
            finalBrand = current.brand;
            _items[existingCartIdx] = current.copyWith(
              quantity: finalQty,
              price: finalPrice,
            );
          } else {
            itemId = _nextId('item');
            finalQty = addQty;
            wasDuplicate = addQty > 1;
            finalPrice = result.price;
            finalName = result.name;
            finalBrand = result.brand;
            _items.add(
              BillItem(
                id: itemId,
                barcode: barcode,
                name: finalName,
                brand: finalBrand,
                price: finalPrice,
                quantity: finalQty,
                source: result.source,
                imageUrl: result.imageUrl,
              ),
            );
          }
          _lastSavedInvoice = null;

          // Remember found product in local catalog (without inflating soldCount until billed).
          unawaited(
            _upsertCatalog(
              barcode: barcode,
              name: finalName,
              brand: finalBrand,
              price: finalPrice,
              source: result.source,
              soldDelta: 0,
            ),
          );

          final needsPrice = finalPrice <= 0;
          final msg = needsPrice
              ? 'Tap Edit or Google Price to set MRP'
              : wasDuplicate
                  ? 'Same product — Qty $finalQty'
                  : result.source;

          _queueLog[refreshedIdx] = currentEntry.copyWith(
            status: needsPrice ? LookupStatus.needsPrice : LookupStatus.found,
            source: result.source,
            matchedName: finalName,
            matchedBrand: finalBrand,
            matchedPrice: finalPrice,
            quantity: finalQty,
            pendingRepeat: 0,
            isQuantityUpdate: wasDuplicate,
            itemId: itemId,
            message: msg,
          );
        } else {
          _queueLog[refreshedIdx] = currentEntry.copyWith(
            status: LookupStatus.notFound,
            source: result.source,
            pendingRepeat: 0,
            message: result.message,
          );
        }
      } catch (_) {
        final refreshedIdx = _queueLog.indexWhere((e) => e.id == entryId);
        if (refreshedIdx != -1) {
          _queueLog[refreshedIdx] = _queueLog[refreshedIdx].copyWith(
            status: LookupStatus.error,
            source: 'Network',
            pendingRepeat: 0,
            message: 'Lookup failed — tap Edit or Google Price.',
          );
        }
      }
      notifyListeners();
    }

    _isProcessingQueue = false;
    notifyListeners();
  }

  void clearQueueHistory() {
    _queueLog.removeWhere(
      (e) =>
          e.status != LookupStatus.queued && e.status != LookupStatus.searching,
    );
    notifyListeners();
  }

  void addOrUpdateItem(BillItem item, {String? queueEntryId}) {
    final cleanItem = item.copyWith(
      name: ProductLookupService.cleanProductName(item.name),
      brand: ProductLookupService.cleanBrandName(item.brand),
    );

    final idx = _items.indexWhere((i) => i.id == cleanItem.id);
    if (idx != -1) {
      _items[idx] = cleanItem;
      _syncQueueForItem(cleanItem, queueEntryId: queueEntryId);
    } else {
      final dupIdx = cleanItem.barcode.trim().isNotEmpty
          ? _findItemIndexByBarcode(cleanItem.barcode)
          : _findItemIndexByNameBrand(cleanItem.name, cleanItem.brand);
      if (dupIdx != -1) {
        final existing = _items[dupIdx];
        final merged = existing.copyWith(
          name: cleanItem.name,
          brand: cleanItem.brand,
          price: cleanItem.price,
          quantity: existing.quantity + cleanItem.quantity,
        );
        _items[dupIdx] = merged;
        _syncQueueForItem(merged, queueEntryId: queueEntryId);
      } else {
        _items.add(cleanItem);
        _syncQueueForItem(cleanItem, queueEntryId: queueEntryId);
      }
    }

    // Save edited exact name, brand, and price into local store catalog.
    unawaited(
      _upsertCatalog(
        barcode: cleanItem.barcode,
        name: cleanItem.name,
        brand: cleanItem.brand,
        price: cleanItem.price,
        source: 'Store Price',
        soldDelta: 0,
      ),
    );

    _lastSavedInvoice = null;
    notifyListeners();
  }

  void _syncQueueForItem(BillItem item, {String? queueEntryId}) {
    if (queueEntryId != null) {
      final qIdx = _queueLog.indexWhere((e) => e.id == queueEntryId);
      if (qIdx != -1) {
        _queueLog[qIdx] = _queueLog[qIdx].copyWith(
          status: item.price > 0 ? LookupStatus.found : LookupStatus.needsPrice,
          matchedName: item.name,
          matchedBrand: item.brand,
          matchedPrice: item.price,
          quantity: item.quantity,
          isQuantityUpdate: false,
          itemId: item.id,
          source: 'Edited',
          message: 'Saved • Qty ${item.quantity}',
        );
        return;
      }
    }
    for (var i = 0; i < _queueLog.length; i++) {
      if (_queueLog[i].itemId == item.id ||
          (item.barcode.isNotEmpty &&
              canonicalBarcode(_queueLog[i].barcode) ==
                  canonicalBarcode(item.barcode))) {
        _queueLog[i] = _queueLog[i].copyWith(
          status: item.price > 0 ? LookupStatus.found : LookupStatus.needsPrice,
          matchedName: item.name,
          matchedBrand: item.brand,
          matchedPrice: item.price,
          quantity: item.quantity,
          itemId: item.id,
          message: 'Qty ${item.quantity} • ${formatMoney(item.price)}',
        );
      }
    }
  }

  BillItem? findItemById(String? itemId) {
    if (itemId == null) return null;
    for (final item in _items) {
      if (item.id == itemId) return item;
    }
    return null;
  }

  void updateQuantity(String itemId, int delta) {
    final idx = _items.indexWhere((i) => i.id == itemId);
    if (idx == -1) return;
    final current = _items[idx];
    final nextQty = current.quantity + delta;
    if (nextQty <= 0) {
      _items.removeAt(idx);
      _queueLog.removeWhere((q) => q.itemId == itemId);
    } else {
      final updated = current.copyWith(quantity: nextQty);
      _items[idx] = updated;
      _syncQueueForItem(updated);
    }
    _lastSavedInvoice = null;
    notifyListeners();
  }

  void removeItem(String itemId) {
    _items.removeWhere((i) => i.id == itemId);
    _queueLog.removeWhere((q) => q.itemId == itemId);
    _lastSavedInvoice = null;
    notifyListeners();
  }

  void setCustomer({String? name, String? email, String? phone}) {
    if (name != null) _customerName = name;
    if (email != null) _customerEmail = email;
    if (phone != null) _customerPhone = phone;
    _lastSavedInvoice = null;
    notifyListeners();
  }

  void setDiscount(double value) {
    _discount = value < 0 ? 0.0 : value;
    _lastSavedInvoice = null;
    notifyListeners();
  }

  void setTaxRate(double value) {
    _taxRate = value < 0 ? 0.0 : value;
    _lastSavedInvoice = null;
    notifyListeners();
  }

  Invoice buildPreviewInvoice() {
    final now = DateTime.now();
    return _lastSavedInvoice ??
        Invoice(
          id: _nextId('draft'),
          invoiceNumber: _generateInvoiceNumber(now),
          createdAt: now,
          shopName: _settings.shopName,
          shopAddress: _settings.shopAddress,
          shopPhone: _settings.shopPhone,
          customerName: _customerName.trim(),
          customerEmail: _customerEmail.trim(),
          customerPhone: _customerPhone.trim(),
          taxRate: _taxRate,
          discount: _discount,
          currencySymbol: _settings.currencySymbol,
          items: List.unmodifiable(_items),
        );
  }

  String _generateInvoiceNumber(DateTime now) {
    final day = DateFormat('yyyyMMdd').format(now);
    final seq = (_savedInvoices.length + 1).toString().padLeft(3, '0');
    return 'INV-$day-$seq';
  }

  Future<Invoice> saveCurrentInvoice() async {
    final now = DateTime.now();
    final existing = _lastSavedInvoice;
    final invoice = Invoice(
      id: existing?.id ?? _nextId('inv'),
      invoiceNumber: existing?.invoiceNumber ?? _generateInvoiceNumber(now),
      createdAt: existing?.createdAt ?? now,
      shopName: _settings.shopName,
      shopAddress: _settings.shopAddress,
      shopPhone: _settings.shopPhone,
      customerName: _customerName.trim(),
      customerEmail: _customerEmail.trim(),
      customerPhone: _customerPhone.trim(),
      taxRate: _taxRate,
      discount: _discount,
      currencySymbol: _settings.currencySymbol,
      items: List.from(_items),
    );

    final isNewSave = existing == null;
    final idx = _savedInvoices.indexWhere((e) => e.id == invoice.id);
    if (idx != -1) {
      _savedInvoices[idx] = invoice;
    } else {
      _savedInvoices.insert(0, invoice);
    }
    _lastSavedInvoice = invoice;
    await _storageService.saveInvoices(_savedInvoices);

    // Record sold quantities into catalog so Most-Selling suggestions update automatically.
    if (isNewSave) {
      for (final item in invoice.items) {
        await _upsertCatalog(
          barcode: item.barcode,
          name: item.name,
          brand: item.brand,
          price: item.price,
          source: item.source,
          soldDelta: item.quantity,
        );
      }
    }

    notifyListeners();
    return invoice;
  }

  Future<void> deleteInvoice(String invoiceId) async {
    _savedInvoices.removeWhere((e) => e.id == invoiceId);
    if (_lastSavedInvoice?.id == invoiceId) {
      _lastSavedInvoice = null;
    }
    await _storageService.saveInvoices(_savedInvoices);
    notifyListeners();
  }

  void loadInvoiceIntoCart(Invoice invoice) {
    _items
      ..clear()
      ..addAll(invoice.items);
    _customerName = invoice.customerName;
    _customerEmail = invoice.customerEmail;
    _customerPhone = invoice.customerPhone;
    _discount = invoice.discount;
    _taxRate = invoice.taxRate;
    _lastSavedInvoice = invoice;
    notifyListeners();
  }

  void startNewBill() {
    _items.clear();
    _queueLog.clear();
    _pendingQueueIds.clear();
    _customerName = '';
    _customerEmail = '';
    _customerPhone = '';
    _discount = 0.0;
    _taxRate = _settings.defaultTaxRate;
    _lastSavedInvoice = null;
    notifyListeners();
  }

  Future<void> updateSettings(ShopSettings updated) async {
    _settings = updated;
    if (_items.isEmpty) {
      _taxRate = updated.defaultTaxRate;
    }
    await _storageService.saveSettings(updated);
    notifyListeners();
  }
}
