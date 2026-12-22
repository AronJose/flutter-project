import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../models/bill_models.dart';
import '../services/product_lookup_service.dart';
import '../services/storage_service.dart';

class BillingController extends ChangeNotifier {
  final ProductLookupService _lookupService;
  final StorageService _storageService;

  ShopSettings _settings = const ShopSettings();
  final List<Invoice> _savedInvoices = [];
  final List<BillItem> _items = [];
  final List<QueueEntry> _queueLog = [];
  final Queue<String> _pendingQueueIds = Queue<String>();

  final Map<String, DateTime> _lastScanAt = {};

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
  List<BillItem> get items => List.unmodifiable(_items);
  List<QueueEntry> get queueLog => List.unmodifiable(_queueLog);
  bool get isProcessingQueue => _isProcessingQueue;
  bool get initialized => _initialized;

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
      '${_settings.currencySymbol}${value.toStringAsFixed(2)}';

  String _nextId(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}';

  Future<void> init() async {
    if (_initialized) return;
    _settings = await _storageService.loadSettings();
    _taxRate = _settings.defaultTaxRate;
    final loaded = await _storageService.loadInvoices();
    _savedInvoices
      ..clear()
      ..addAll(loaded);
    _initialized = true;
    notifyListeners();
  }

  /// Adds a scanned barcode into the AI Bot lookup queue without blocking scanning.
  /// Returns true if accepted, false if ignored as a rapid duplicate scan.
  bool enqueueBarcode(String rawBarcode, {bool bypassCooldown = false}) {
    final barcode = rawBarcode.trim();
    if (barcode.isEmpty) return false;

    final now = DateTime.now();
    if (!bypassCooldown) {
      final last = _lastScanAt[barcode];
      if (last != null && now.difference(last) < const Duration(milliseconds: 1800)) {
        return false;
      }
    }
    _lastScanAt[barcode] = now;

    // If this barcode is already in the cart, bump quantity immediately like a real POS.
    final existingIndex = _items.indexWhere((i) => i.barcode == barcode);
    if (existingIndex != -1) {
      final existing = _items[existingIndex];
      _items[existingIndex] = existing.copyWith(quantity: existing.quantity + 1);
      _queueLog.insert(
        0,
        QueueEntry(
          id: _nextId('q'),
          barcode: barcode,
          status: LookupStatus.found,
          message: 'Added +1 to "${existing.name}" (Qty: ${existing.quantity + 1})',
          source: 'In Cart',
          matchedName: existing.name,
          matchedBrand: existing.brand,
          matchedPrice: existing.price,
          createdAt: now,
          itemId: existing.id,
        ),
      );
      _lastSavedInvoice = null;
      notifyListeners();
      return true;
    }

    final entryId = _nextId('q');
    _queueLog.insert(
      0,
      QueueEntry(
        id: entryId,
        barcode: barcode,
        status: LookupStatus.queued,
        message: 'Queued for AI product lookup...',
        createdAt: now,
      ),
    );
    _pendingQueueIds.add(entryId);
    notifyListeners();
    _drainQueue();
    return true;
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
            ? 'AI Bot searching Google & barcode databases...'
            : 'AI Bot searching barcode databases for name, brand & price...',
      );
      notifyListeners();

      try {
        final result = await _lookupService.lookupBarcode(
          barcode,
          settings: _settings,
        );

        final refreshedIdx = _queueLog.indexWhere((e) => e.id == entryId);
        if (refreshedIdx == -1) continue;

        if (result.found) {
          final existingCartIdx = _items.indexWhere((i) => i.barcode == barcode);
          late String itemId;
          if (existingCartIdx != -1) {
            final current = _items[existingCartIdx];
            itemId = current.id;
            _items[existingCartIdx] =
                current.copyWith(quantity: current.quantity + 1);
          } else {
            itemId = _nextId('item');
            _items.add(
              BillItem(
                id: itemId,
                barcode: barcode,
                name: result.name,
                brand: result.brand,
                price: result.price,
                quantity: 1,
                source: result.source,
                imageUrl: result.imageUrl,
              ),
            );
          }
          _lastSavedInvoice = null;

          final needsPrice = result.price <= 0;
          _queueLog[refreshedIdx] = _queueLog[refreshedIdx].copyWith(
            status: needsPrice ? LookupStatus.needsPrice : LookupStatus.found,
            source: result.source,
            matchedName: result.name,
            matchedBrand: result.brand,
            matchedPrice: result.price,
            itemId: itemId,
            message: needsPrice
                ? 'Found "${result.name}" — tap to enter MRP price.'
                : 'Added "${result.name}" (${formatMoney(result.price)}).',
          );
        } else {
          _queueLog[refreshedIdx] = _queueLog[refreshedIdx].copyWith(
            status: LookupStatus.notFound,
            source: result.source,
            message: result.message,
          );
        }
      } catch (e) {
        final refreshedIdx = _queueLog.indexWhere((e) => e.id == entryId);
        if (refreshedIdx != -1) {
          _queueLog[refreshedIdx] = _queueLog[refreshedIdx].copyWith(
            status: LookupStatus.error,
            source: 'Network',
            message: 'Lookup failed. Tap to enter item manually.',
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
    final idx = _items.indexWhere((i) => i.id == item.id);
    if (idx != -1) {
      _items[idx] = item;
    } else {
      _items.add(item);
    }

    if (queueEntryId != null) {
      final qIdx = _queueLog.indexWhere((e) => e.id == queueEntryId);
      if (qIdx != -1) {
        _queueLog[qIdx] = _queueLog[qIdx].copyWith(
          status: item.price > 0 ? LookupStatus.found : LookupStatus.needsPrice,
          matchedName: item.name,
          matchedBrand: item.brand,
          matchedPrice: item.price,
          itemId: item.id,
          source: 'Manual',
          message: 'Saved "${item.name}" (${formatMoney(item.price)}).',
        );
      }
    } else {
      for (var i = 0; i < _queueLog.length; i++) {
        if (_queueLog[i].itemId == item.id) {
          _queueLog[i] = _queueLog[i].copyWith(
            status: item.price > 0 ? LookupStatus.found : LookupStatus.needsPrice,
            matchedName: item.name,
            matchedBrand: item.brand,
            matchedPrice: item.price,
            message: 'Updated "${item.name}" (${formatMoney(item.price)}).',
          );
        }
      }
    }

    _lastSavedInvoice = null;
    notifyListeners();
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
    final nextQty = _items[idx].quantity + delta;
    if (nextQty <= 0) {
      _items.removeAt(idx);
    } else {
      _items[idx] = _items[idx].copyWith(quantity: nextQty);
    }
    _lastSavedInvoice = null;
    notifyListeners();
  }

  void removeItem(String itemId) {
    _items.removeWhere((i) => i.id == itemId);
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

    final idx = _savedInvoices.indexWhere((e) => e.id == invoice.id);
    if (idx != -1) {
      _savedInvoices[idx] = invoice;
    } else {
      _savedInvoices.insert(0, invoice);
    }
    _lastSavedInvoice = invoice;
    await _storageService.saveInvoices(_savedInvoices);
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
    _lastScanAt.clear();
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
