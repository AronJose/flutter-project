import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:material_ui/material_ui.dart';

import '../services/packet_ocr_service.dart';

enum _GuidedStep { name, weight, price }

class GuidedPacketScanScreen extends StatefulWidget {
  final String barcode;
  final String? initialName;
  final String? initialWeight;
  final double? initialPrice;
  final String currencySymbol;

  const GuidedPacketScanScreen({
    super.key,
    required this.barcode,
    this.initialName,
    this.initialWeight,
    this.initialPrice,
    this.currencySymbol = '₹',
  });

  @override
  State<GuidedPacketScanScreen> createState() => _GuidedPacketScanScreenState();
}

class _GuidedPacketScanScreenState extends State<GuidedPacketScanScreen> {
  CameraController? _cameraController;
  TextRecognizer? _recognizer;
  Timer? _scanTimer;

  bool _initializing = true;
  bool _isScanningFrame = false;
  bool _torchOn = false;
  String? _cameraError;

  late _GuidedStep _step;
  ProductCategory _category = ProductCategory.general;
  bool _categoryLockedByUser = false;
  String _electronicsType = '';
  String _confirmedName = '';
  String _confirmedWeight = '';
  double _confirmedPrice = 0.0;

  String _liveCandidateName = '';
  String _liveCandidateWeight = '';
  double _liveCandidatePrice = 0.0;

  @override
  void initState() {
    super.initState();
    _confirmedName = (widget.initialName ?? '').trim();
    _confirmedWeight = (widget.initialWeight ?? '').trim();
    _confirmedPrice = widget.initialPrice ?? 0.0;
    if (_confirmedName.isNotEmpty) {
      _category = PacketOcrService.detectCategory(_confirmedName);
    }
    _step = _confirmedName.isEmpty
        ? _GuidedStep.name
        : _confirmedWeight.isEmpty
            ? _GuidedStep.weight
            : _GuidedStep.price;

    if (!kIsWeb) {
      _recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      _initCamera();
    } else {
      _initializing = false;
      _cameraError =
          'Live guided OCR uses on-device ML Kit and runs on the Android/iOS app.';
    }
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _cameraError = 'No camera found on this device.';
        });
        return;
      }

      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final ctrl = CameraController(
        back,
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await ctrl.initialize();
      await ctrl.setFlashMode(FlashMode.off);

      if (!mounted) {
        await ctrl.dispose();
        return;
      }

      setState(() {
        _cameraController = ctrl;
        _initializing = false;
      });

      _startAutoScanLoop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _cameraError = 'Could not start camera: $e';
      });
    }
  }

  void _startAutoScanLoop() {
    _scanTimer?.cancel();
    _scanTimer = Timer.periodic(
      const Duration(milliseconds: 1400),
      (_) => _scanCurrentFrame(),
    );
  }

  Future<void> _scanCurrentFrame({bool manual = false}) async {
    final ctrl = _cameraController;
    final recognizer = _recognizer;
    if (ctrl == null ||
        recognizer == null ||
        !ctrl.value.isInitialized ||
        _isScanningFrame) {
      return;
    }

    _isScanningFrame = true;
    XFile? photo;
    try {
      photo = await ctrl.takePicture();
      final input = InputImage.fromFilePath(photo.path);
      final recognized = await recognizer.processImage(input);
      final parsed = PacketOcrService.parsePacketText(
        recognized.text,
        categoryOverride: _categoryLockedByUser ? _category : null,
      );

      if (!mounted) return;

      var updated = false;
      if (!_categoryLockedByUser &&
          parsed.category != ProductCategory.general &&
          parsed.category != _category) {
        _category = parsed.category;
        updated = true;
      }
      if (parsed.name.isNotEmpty && parsed.name != _liveCandidateName) {
        _liveCandidateName = parsed.name;
        updated = true;
      }
      if (parsed.weight.isNotEmpty && parsed.weight != _liveCandidateWeight) {
        _liveCandidateWeight = parsed.weight;
        updated = true;
      }
      if (parsed.price > 0 && parsed.price != _liveCandidatePrice) {
        _liveCandidatePrice = parsed.price;
        updated = true;
      }

      if (updated || manual) {
        if (updated) HapticFeedback.selectionClick();
        setState(() {});
      }
    } catch (_) {
      // Ignore transient frame errors during live auto-scan.
    } finally {
      if (photo != null) {
        try {
          await File(photo.path).delete();
        } catch (_) {}
      }
      _isScanningFrame = false;
    }
  }

  Future<void> _toggleTorch() async {
    final ctrl = _cameraController;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    try {
      final next = !_torchOn;
      await ctrl.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      setState(() => _torchOn = next);
    } catch (_) {}
  }

  void _acceptCurrentStep() {
    HapticFeedback.mediumImpact();
    setState(() {
      switch (_step) {
        case _GuidedStep.name:
          if (_liveCandidateName.isNotEmpty) {
            _confirmedName = _liveCandidateName;
          }
          _step = _GuidedStep.weight;
        case _GuidedStep.weight:
          if (_liveCandidateWeight.isNotEmpty) {
            _confirmedWeight = _liveCandidateWeight;
          }
          _step = _GuidedStep.price;
        case _GuidedStep.price:
          if (_liveCandidatePrice > 0) {
            _confirmedPrice = _liveCandidatePrice;
          }
          _finish();
      }
    });
  }

  void _skipCurrentStep() {
    setState(() {
      switch (_step) {
        case _GuidedStep.name:
          _step = _GuidedStep.weight;
        case _GuidedStep.weight:
          _step = _GuidedStep.price;
        case _GuidedStep.price:
          _finish();
      }
    });
  }

  void _finish() {
    _scanTimer?.cancel();
    Navigator.of(context).pop(
      PacketScanResult(
        name: _confirmedName,
        weight: _confirmedWeight,
        price: _confirmedPrice,
      ),
    );
  }

  @override
  void dispose() {
    _scanTimer?.cancel();
    _cameraController?.dispose();
    _recognizer?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stepNumber = switch (_step) {
      _GuidedStep.name => 1,
      _GuidedStep.weight => 2,
      _GuidedStep.price => 3,
    };

    final instructionTitle = switch (_step) {
      _GuidedStep.name => 'Point camera at Product Name',
      _GuidedStep.weight => 'Point camera at Weight / Size',
      _GuidedStep.price => 'Point camera at Price / MRP (${widget.currencySymbol})',
    };

    final instructionSub = switch (_step) {
      _GuidedStep.name => 'Hold steady over the product name on the front of the packet',
      _GuidedStep.weight => 'Example: 100g, 500ml, 1kg (or tap Skip if not needed)',
      _GuidedStep.price => 'Hold steady over the MRP / ₹ label on the packet',
    };

    final liveText = switch (_step) {
      _GuidedStep.name => _liveCandidateName,
      _GuidedStep.weight => _liveCandidateWeight,
      _GuidedStep.price => _liveCandidatePrice > 0
          ? '${widget.currencySymbol}${_liveCandidatePrice.toStringAsFixed(2)}'
          : '',
    };

    final hasCandidate = liveText.isNotEmpty;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: SafeArea(
        child: Column(
          children: [
            // Top bar
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Guided Packet Scan • Step $stepNumber/3',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          widget.barcode.trim().isEmpty
                              ? 'No barcode — scanning product directly'
                              : 'Barcode ${widget.barcode} not found online — saving locally',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_cameraController != null)
                    IconButton(
                      onPressed: _toggleTorch,
                      icon: Icon(
                        _torchOn ? Icons.flash_on : Icons.flash_off,
                        color: _torchOn
                            ? const Color(0xFFFBBF24)
                            : Colors.white,
                      ),
                    ),
                ],
              ),
            ),
            // Step progress bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _stepChip('1. Name', _step == _GuidedStep.name, _confirmedName.isNotEmpty),
                  const SizedBox(width: 6),
                  _stepChip('2. ${_category.specChipLabel}', _step == _GuidedStep.weight, _confirmedWeight.isNotEmpty),
                  const SizedBox(width: 6),
                  _stepChip('3. MRP', _step == _GuidedStep.price, _confirmedPrice > 0),
                ],
              ),
            ),
            const SizedBox(height: 8),
            // Product category chips (auto-detected or manual override)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final cat in ProductCategory.values) ...[
                    ChoiceChip(
                      label: Text(
                        cat.label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _category == cat
                              ? Colors.white
                              : Colors.white70,
                        ),
                      ),
                      selected: _category == cat,
                      selectedColor: const Color(0xFF4F46E5),
                      backgroundColor: Colors.white10,
                      side: BorderSide.none,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) {
                        setState(() {
                          _category = cat;
                          _categoryLockedByUser = true;
                        });
                      },
                    ),
                    if (cat != ProductCategory.values.last)
                      const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            if (_category == ProductCategory.electronics) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final type in const [
                      'Laptop',
                      'Phone',
                      'AC',
                      'TV',
                      'Charger',
                      'Other',
                    ]) ...[
                      ChoiceChip(
                        label: Text(
                          type,
                          style: TextStyle(
                            fontSize: 11,
                            color: _electronicsType == type
                                ? Colors.white
                                : Colors.white70,
                          ),
                        ),
                        selected: _electronicsType == type,
                        selectedColor: const Color(0xFF0F766E),
                        backgroundColor: Colors.white10,
                        side: BorderSide.none,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) {
                          setState(() => _electronicsType = type);
                        },
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            // Live camera area
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_initializing)
                        const Center(
                          child: CircularProgressIndicator(
                            color: Color(0xFF2DD4BF),
                          ),
                        )
                      else if (_cameraError != null)
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _cameraError!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        )
                      else if (_cameraController != null &&
                          _cameraController!.value.isInitialized)
                        CameraPreview(_cameraController!),
                      // Focus guide box
                      Center(
                        child: Container(
                          width: 280,
                          height: 115,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: hasCandidate
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFF2DD4BF),
                              width: 3,
                            ),
                          ),
                        ),
                      ),
                      // Instruction pill at top of camera
                      Positioned(
                        top: 14,
                        left: 14,
                        right: 14,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            children: [
                              Text(
                                instructionTitle,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xFF5EEAD4),
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                instructionSub,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Bottom live-read panel
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        hasCandidate
                            ? Icons.check_circle_rounded
                            : Icons.radar_rounded,
                        color: hasCandidate
                            ? const Color(0xFF10B981)
                            : const Color(0xFF818CF8),
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          hasCandidate
                              ? 'Detected: $liveText'
                              : 'Auto-reading text from camera...',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: hasCandidate ? Colors.white : Colors.white70,
                            fontWeight: hasCandidate
                                ? FontWeight.w800
                                : FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_confirmedName.isNotEmpty ||
                      _confirmedWeight.isNotEmpty ||
                      _confirmedPrice > 0) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (_confirmedName.isNotEmpty)
                          _savedTag('Name: $_confirmedName'),
                        if (_confirmedWeight.isNotEmpty)
                          _savedTag('Size: $_confirmedWeight'),
                        if (_confirmedPrice > 0)
                          _savedTag(
                            'MRP: ${widget.currencySymbol}${_confirmedPrice.toStringAsFixed(2)}',
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      OutlinedButton(
                        onPressed: _skipCurrentStep,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white70,
                          side: const BorderSide(color: Colors.white30),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                        child: Text(
                          _step == _GuidedStep.price ? 'Manual' : 'Skip',
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (_cameraController != null)
                        IconButton.outlined(
                          tooltip: 'Read now',
                          onPressed: () => _scanCurrentFrame(manual: true),
                          style: IconButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white30),
                          ),
                          icon: const Icon(Icons.camera_alt_outlined),
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: hasCandidate ? _acceptCurrentStep : null,
                          icon: Icon(
                            _step == _GuidedStep.price
                                ? Icons.save_rounded
                                : Icons.arrow_forward_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _step == _GuidedStep.price
                                ? 'Use & Save'
                                : 'Use & Next',
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0F766E),
                            disabledBackgroundColor: Colors.white12,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepChip(String label, bool active, bool done) {
    final bg = active
        ? const Color(0xFF0F766E)
        : done
            ? const Color(0xFF065F46)
            : Colors.white12;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          done && !active ? '✓ $label' : label,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: active || done ? Colors.white : Colors.white60,
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _savedTag(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Color(0xFF5EEAD4), fontSize: 11),
      ),
    );
  }
}
