import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/core.dart';
import '../../../../core/network/api_exception.dart';
import '../../../../data/models/models_user/inventory_units_model.dart';
import '../../../../data/models/models_user/stock_model.dart';
import '../../../../providers/providers_user/inventory_products_provider.dart';
import '../../../../providers/providers_user/inventory_units_provider.dart';
import '../../../../providers/providers_user/stock_provider.dart';
import '../../../feature_shared/auth/controller/auth_controller.dart';
import '../../inventory_products/widgets/barcode_scanner_screen.dart';

typedef _ProductOption = ({int id, String name, String? code});

/// A dedicated workspace for correcting stock after a physical count. It is
/// intentionally separate from [StockScreen], whose job is inspecting stock
/// levels and reorder thresholds rather than changing quantities.
class StockAdjustmentsScreen extends ConsumerStatefulWidget {
  const StockAdjustmentsScreen({super.key});

  @override
  ConsumerState<StockAdjustmentsScreen> createState() =>
      _StockAdjustmentsScreenState();
}

class _StockAdjustmentsScreenState
    extends ConsumerState<StockAdjustmentsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _quantityController = TextEditingController();
  final _remarkController = TextEditingController();

  _ProductOption? _product;
  AsyncValue<StockLevelModel> _productStock = const AsyncLoading();
  int _stockRequest = 0;
  double? _adjustedBalance;
  InventoryUnitModel? _unit;
  List<InventoryUnitModel> _unitOptions = const [];
  StockMovementType _movementType = StockMovementType.adjustmentIn;
  bool _loadingUnits = false;
  bool _submitting = false;
  bool _lookingUpBarcode = false;
  String? _errorMessage;

  @override
  void dispose() {
    _quantityController.dispose();
    _remarkController.dispose();
    super.dispose();
  }

  Future<List<_ProductOption>> _searchProducts(
    String query,
    int page,
    int size,
  ) async {
    final stock = ref.read(stockRemoteDataSourceProvider);
    try {
      final result = await ref
          .read(inventoryProductsRemoteDataSourceProvider)
          .list(
            search: query.trim(),
            page: page + 1,
            size: size,
            sortBy: 'id',
            sortDirection: 'desc',
          );
      final options = [
        for (final item in result.content)
          (id: item.id, name: item.name, code: item.productCode),
      ];
      if (page == 0 && query.trim().isNotEmpty) {
        try {
          final match = await _lookupBarcode(query);
          if (match != null && !options.any((item) => item.id == match.id)) {
            options.insert(0, match);
          }
        } on ApiException catch (e) {
          if (e.statusCode != 404 && e.statusCode != 403) rethrow;
        }
      }
      return options;
    } on ApiException catch (e) {
      if (e.statusCode != 403) rethrow;
      final result = await stock.list(
        search: query.trim(),
        page: page + 1,
        size: size,
      );
      return [
        for (final item in result.content)
          (id: item.productId, name: item.productName, code: item.productCode),
      ];
    }
  }

  Future<_ProductOption?> _lookupBarcode(String barcode) async {
    final unit = await ref
        .read(inventoryProductsRemoteDataSourceProvider)
        .getByBarcode(barcode.trim());
    final id = unit.productId;
    final name = unit.productName;
    if (id == null || name == null || name.isEmpty) return null;
    return (id: id, name: name, code: null);
  }

  Future<void> _scanBarcode() async {
    final barcode = await showBarcodeScannerSheet(context);
    if (barcode == null || barcode.trim().isEmpty || !mounted) return;
    setState(() => _lookingUpBarcode = true);
    try {
      final product = await _lookupBarcode(barcode);
      if (!mounted) return;
      if (product == null) {
        setState(() => _errorMessage = 'No product found for this barcode.');
      } else {
        await _selectProduct(product);
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.statusCode == 404
            ? 'No product found for this barcode.'
            : e.message);
      }
    } finally {
      if (mounted) setState(() => _lookingUpBarcode = false);
    }
  }

  Future<void> _loadProductStock(int productId, int request) async {
    final result = await AsyncValue.guard(
      () => ref.read(stockRemoteDataSourceProvider).getByProductId(productId),
    );
    if (mounted && request == _stockRequest) {
      setState(() => _productStock = result);
    }
  }

  Future<void> _selectProduct(_ProductOption? product) async {
    final request = ++_stockRequest;
    setState(() {
      _product = product;
      _productStock = const AsyncLoading();
      _adjustedBalance = null;
      _unit = null;
      _errorMessage = null;
    });
    if (product == null) return;
    _loadProductStock(product.id, request);
    if (_loadingUnits || _unitOptions.isNotEmpty) return;

    setState(() => _loadingUnits = true);
    try {
      final units = await ref
          .read(inventoryUnitsRemoteDataSourceProvider)
          .selection();
      if (mounted) setState(() => _unitOptions = units);
    } on ApiException catch (e) {
      // Stock roles can always correct quantities in the product's base unit.
      if (mounted && e.statusCode != 403) {
        setState(() => _errorMessage = e.message);
      }
    } finally {
      if (mounted) setState(() => _loadingUnits = false);
    }
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final product = _product;
    final unit = _unit;
    final quantity = double.tryParse(_quantityController.text.trim());
    if (product == null) {
      setState(() => _errorMessage = 'Select a product.');
      return;
    }
    if (quantity == null || quantity <= 0) {
      setState(() => _errorMessage = 'Enter a positive quantity.');
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });
    try {
      final movement = await ref
          .read(stockRemoteDataSourceProvider)
          .adjust(
            RecordStockMovementRequest.adjustment(
              productId: product.id,
              quantity: quantity,
              unitId: unit?.id,
              movementType: _movementType,
              remark: _remarkController.text.trim().isEmpty
                  ? null
                  : _remarkController.text.trim(),
            ),
          );
      if (!mounted) return;
      setState(() => _adjustedBalance = movement.balanceAfter);
      _quantityController.clear();
      _remarkController.clear();
      AppSnackBar.success(context, 'Stock adjusted for ${product.name}.');
    } on ApiException catch (e) {
      if (e.type == ApiFailureType.unauthorized) {
        await ref.read(authControllerProvider.notifier).logout();
      }
      if (mounted) setState(() => _errorMessage = e.message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = _product;
    final unitSymbol = _productStock.value?.baseUnitSymbol;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Stock adjustments', style: AppTypography.heading),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Correct on-hand quantities after a physical stock count.',
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              AppCard(
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppSearchableDropdownField<_ProductOption>(
                        label: 'Product',
                        selectedItem: product,
                        pagedAsyncItems: _searchProducts,
                        itemLabel: (item) => item.code == null
                            ? item.name
                            : '${item.name} (${item.code})',
                        hint: 'Search by product name, code or barcode',
                        searchHint: 'Type or scan a name, code or barcode',
                        actionIcon: Icons.qr_code_scanner_rounded,
                        actionTooltip: 'Scan barcode',
                        onActionPressed: _submitting || _lookingUpBarcode
                            ? null
                            : _scanBarcode,
                        onChanged: (value) {
                          if (!_submitting) _selectProduct(value);
                        },
                        validator: (value) =>
                            value == null ? 'Product is required.' : null,
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: _submitting || _lookingUpBarcode
                              ? null
                              : _scanBarcode,
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                          label: const Text('Scan barcode'),
                        ),
                      ),
                      if (product != null) ...[
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          _productStock.when(
                            data: (stock) =>
                                'Current on hand: ${formatStockQuantity(_adjustedBalance ?? stock.quantity)}'
                                '${unitSymbol == null ? '' : ' $unitSymbol'}',
                            loading: () => 'Loading current stock balance…',
                            error: (_, _) =>
                                'Could not load the current stock balance.',
                          ),
                          style: AppTypography.bodySmall.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                      const SizedBox(height: AppSpacing.lg),
                      AppDropdownField<StockMovementType>(
                        label: 'Movement type',
                        value: _movementType,
                        items:
                            const [
                                  StockMovementType.adjustmentIn,
                                  StockMovementType.adjustmentOut,
                                  StockMovementType.writeOff,
                                ]
                                .map(
                                  (type) => DropdownMenuItem(
                                    value: type,
                                    child: Text(
                                      formatMovementType(type.apiValue),
                                    ),
                                  ),
                                )
                                .toList(),
                        onChanged: (type) {
                          if (type != null && !_submitting) {
                            setState(() => _movementType = type);
                          }
                        },
                        enabled: !_submitting,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      if (_loadingUnits)
                        const Center(child: AppLoader())
                      else
                        AppSearchableDropdownField<InventoryUnitModel>(
                          label: 'Unit',
                          selectedItem: _unit,
                          items: _unitOptions,
                          itemLabel: (item) => '${item.name} (${item.symbol})',
                          hint: product == null
                              ? 'Select a product first'
                              : unitSymbol == null
                              ? 'Use product base unit'
                              : 'Use product base unit ($unitSymbol)',
                          showClearButton: true,
                          onChanged: (value) {
                            if (!_submitting && _product != null) {
                              setState(() => _unit = value);
                            }
                          },
                        ),
                      const SizedBox(height: AppSpacing.md),
                      AppTextField(
                        controller: _quantityController,
                        label: 'Quantity',
                        hint: 'e.g. 5',
                        enabled: !_submitting,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'^\d*\.?\d*'),
                          ),
                        ],
                        validator: (value) {
                          final parsed = double.tryParse((value ?? '').trim());
                          return parsed == null || parsed <= 0
                              ? 'Enter a positive quantity.'
                              : null;
                        },
                      ),
                      const SizedBox(height: AppSpacing.md),
                      AppTextField.multiline(
                        controller: _remarkController,
                        label: 'Remark',
                        hint: 'e.g. Recount after stocktake',
                        enabled: !_submitting,
                        minLines: 2,
                        maxLines: 3,
                      ),
                      AppFormError(message: _errorMessage),
                      const SizedBox(height: AppSpacing.lg),
                      AppButton.expanded(
                        label: 'Save adjustment',
                        isLoading: _submitting,
                        onPressed:
                            _submitting ||
                                (product != null && !_productStock.hasValue)
                            ? null
                            : _submit,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
