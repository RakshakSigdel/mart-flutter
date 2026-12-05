import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/core.dart';
import '../../../../core/network/api_exception.dart';
import '../../../../data/models/models_user/inventory_products_model.dart';
import '../../../../data/models/models_user/sale_model.dart';
import '../../../../providers/providers_user/inventory_products_provider.dart';
import '../../inventory_products/widgets/barcode_scanner_screen.dart';
import '../models/pos_cart_item.dart';
import '../widgets/pos_payment_step.dart';
import '../widgets/pos_print_step.dart';
import '../widgets/pos_product_selection.dart';

/// Top-level POS screen managing the 3-step flow:
///   0 - Product Selection
///   1 - Payment
///   2 - Print Receipt
///
/// Registers a global hardware-keyboard listener that detects USB/Bluetooth
/// barcode scanners (which type characters fast and finish with Enter). When
/// barcode input is detected, the product is fetched and added to the cart
/// regardless of which step is currently active.
///
/// Product selection owns cart keyboard handling before Flutter's default
/// focus traversal: Up/Down selects rows, Left/Right changes quantity, and
/// Tab switches between the cart and browsing controls.
class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

  @override
  ConsumerState<PosScreen> createState() => PosScreenState();
}

class PosScreenState extends ConsumerState<PosScreen> {
  int _step = 0;
  bool _estimateOpen = false;

  // -- Cart state ------------------------------------------------------------
  final List<PosCartItem> _cart = [];

  /// The highlighted cart row — the most recently added/changed item by
  /// default, or one picked with the up/down arrow keys.
  int? _selectedCartIndex;

  // -- Barcode scanner detection ---------------------------------------------
  // USB/BT scanners act as keyboards: they type characters fast (< 80 ms
  // between keystrokes) then press Enter. We accumulate chars while they
  // arrive quickly, then on Enter we treat the buffer as a barcode.
  final StringBuffer _barcodeBuffer = StringBuffer();
  Timer? _barcodeTimer;
  bool _scanningBarcode = false;
  bool _cameraOpen = false;
  static const _barcodeGapMs = 80;

  // -- Created sale (set after step 1 completes) -----------------------------
  SaleDetailModel? _createdSale;

  // -- Handler reference for removal -----------------------------------------
  late final KeyEventCallback _keyHandler;

  @override
  void initState() {
    super.initState();
    _keyHandler = _handleKeyEvent;
    HardwareKeyboard.instance.addHandler(_keyHandler);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keyHandler);
    _barcodeTimer?.cancel();
    super.dispose();
  }

  // -- Barcode detection logic -----------------------------------------------

  bool _handleKeyEvent(KeyEvent event) {
    if (_estimateOpen || ModalRoute.of(context)?.isCurrent == false) {
      _barcodeBuffer.clear();
      _barcodeTimer?.cancel();
      return false;
    }
    // Only act on key-down events; ignore ups and repeats for barcode.
    if (event is! KeyDownEvent) return false;

    final logical = event.logicalKey;

    // Enter / newline terminates barcode input. The focused step handles
    // ordinary Enter presses itself.
    if (logical == LogicalKeyboardKey.enter ||
        logical == LogicalKeyboardKey.numpadEnter) {
      final code = _barcodeBuffer.toString().trim();
      _barcodeBuffer.clear();
      _barcodeTimer?.cancel();
      _barcodeTimer = null;
      if (code.isNotEmpty) {
        _onBarcodeScanned(code);
        return true; // consumed
      }
      return false;
    }

    // Accumulate printable characters
    final char =
        event.character ??
        (logical == LogicalKeyboardKey.numpadSubtract
            ? '-'
            : logical == LogicalKeyboardKey.numpadAdd
            ? '+'
            : null);
    if (char != null && char.isNotEmpty) {
      _barcodeBuffer.write(char);
      // Reset the gap timer - if no more chars arrive in 80 ms, clear buffer
      _barcodeTimer?.cancel();
      _barcodeTimer = Timer(const Duration(milliseconds: _barcodeGapMs), () {
        // Slow typing - not a scanner, discard
        _barcodeBuffer.clear();
      });
      // Don't consume - let the char reach any focused TextField too
      return false;
    }

    return false;
  }

  Future<void> _onBarcodeScanned(String barcode) async {
    if (_scanningBarcode) return;
    setState(() => _scanningBarcode = true);
    try {
      final unit = await ref
          .read(inventoryProductsRemoteDataSourceProvider)
          .getByBarcode(barcode);
      if (!mounted) return;
      _addUnitToCart(unit);
    } on ApiException catch (e) {
      if (!mounted) return;
      AppSnackBar.error(
        context,
        e.statusCode == 404
            ? 'No product found for barcode "$barcode"'
            : e.message,
      );
    } finally {
      if (mounted) setState(() => _scanningBarcode = false);
    }
  }

  Future<void> _scanWithCamera() async {
    if (_cameraOpen || _scanningBarcode) return;
    _cameraOpen = true;
    try {
      final barcode = await showBarcodeScannerSheet(context);
      if (mounted && barcode != null && barcode.trim().isNotEmpty) {
        await _onBarcodeScanned(barcode.trim());
      }
    } finally {
      _cameraOpen = false;
    }
  }

  // -- Cart helpers ----------------------------------------------------------

  void _addUnitToCart(ProductSellingUnitModel unit) {
    final productId = unit.productId;
    if (productId == null) return;
    setState(() {
      final idx = _cart.indexWhere(
        (i) => i.productId == productId && i.sellingUnitId == unit.id,
      );
      if (idx >= 0) {
        _cart[idx] = _cart[idx].copyWith(quantity: _cart[idx].quantity + 1);
        _selectedCartIndex = idx;
      } else {
        _cart.add(
          PosCartItem(
            productId: productId,
            productName: unit.productName ?? 'Product #$productId',
            sellingUnitId: unit.id,
            sellingUnitLabel: unit.unit.symbol.isNotEmpty
                ? unit.unit.symbol
                : unit.unit.name,
            rate: unit.sellingPrice,
          ),
        );
        _selectedCartIndex = _cart.length - 1;
      }
    });
  }

  void _updateCartItem(int index, PosCartItem updated) {
    if (updated.quantity <= 0) {
      _removeCartItem(index);
      return;
    }
    setState(() {
      final existing = _cart.indexWhere((item) =>
          item.productId == updated.productId &&
          item.sellingUnitId == updated.sellingUnitId);
      if (existing >= 0 && existing != index) {
        _cart[existing] = _cart[existing].copyWith(
          quantity: _cart[existing].quantity + updated.quantity,
          discountAmount: _cart[existing].discountAmount + updated.discountAmount,
        );
        _cart.removeAt(index);
        _selectedCartIndex = existing > index ? existing - 1 : existing;
        return;
      }
      _cart[index] = updated;
      _selectedCartIndex = index;
    });
  }

  void _selectCartRow(int index) {
    setState(() => _selectedCartIndex = index);
  }

  void _removeCartItem(int index) {
    setState(() {
      _cart.removeAt(index);
      final selected = _selectedCartIndex;
      if (_cart.isEmpty) {
        _selectedCartIndex = null;
      } else if (selected != null && selected >= _cart.length) {
        _selectedCartIndex = _cart.length - 1;
      } else if (selected != null && selected > index) {
        _selectedCartIndex = selected - 1;
      }
    });
  }

  void _clearCart() {
    setState(() {
      _cart.clear();
      _createdSale = null;
      _selectedCartIndex = null;
      _step = 0;
    });
  }

  // -- Step navigation -------------------------------------------------------

  Future<void> _openEstimatedBill() async {
    _barcodeBuffer.clear();
    _barcodeTimer?.cancel();
    setState(() => _estimateOpen = true);
    try {
      await context.push(Routes.estimatedBillNew);
    } finally {
      if (mounted) setState(() => _estimateOpen = false);
    }
  }

  void _goToPayment() {
    if (_cart.isEmpty) {
      AppSnackBar.error(context, 'Add at least one product before paying.');
      return;
    }
    setState(() => _step = 1);
  }

  Future<void> _onBillSaved(SaleDetailModel sale) async {
    setState(() {
      _createdSale = sale;
      _step = 2;
    });
  }

  // -- Build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Column(
          children: [
            if (_step == 0)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: AppButton(
                    label: 'Create estimated bill',
                    leading: const Icon(Icons.description_outlined),
                    variant: AppButtonVariant.secondary,
                    onPressed: _openEstimatedBill,
                  ),
                ),
              ),
            Expanded(
              child: IndexedStack(
                index: _step,
                children: [
                  PosProductSelection(
                    active: _step == 0 && !_estimateOpen,
                    hasPendingBarcode: () => _barcodeBuffer.isNotEmpty,
                    cart: _cart,
                    selectedCartIndex: _selectedCartIndex,
                    onCartRowSelected: _selectCartRow,
                    onCartItemUpdated: _updateCartItem,
                    onCartItemRemoved: _removeCartItem,
                    onAddUnitToCart: _addUnitToCart,
                    onScanBarcode: _scanWithCamera,
                    onProceedToPayment: _goToPayment,
                  ),
                  PosPaymentStep(
                    cart: _cart,
                    onBack: () => setState(() => _step = 0),
                    onBillSaved: _onBillSaved,
                    active: _step == 1,
                  ),
                  PosPrintStep(
                    sale: _createdSale,
                    onNewBill: _clearCart,
                    active: _step == 2,
                  ),
                ],
              ),
            ),
          ],
        ),
        if (_scanningBarcode)
          Positioned(
            top: AppSpacing.lg,
            right: AppSpacing.lg,
            child: AppScaleIn(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.smMd,
                ),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: AppBorderRadius.radiusFull,
                  border: Border.all(color: AppColors.primary),
                  boxShadow: AppShadows.floating,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.primaryDeep,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.smMd),
                    Text(
                      'Looking up barcode...',
                      style: AppTypography.bodySmall.copyWith(
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
