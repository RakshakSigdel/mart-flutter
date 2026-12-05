import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/core.dart';
import '../../../../core/network/api_exception.dart';
import '../../../../data/models/models_shared/commerce_model.dart';
import '../../../../data/models/models_user/inventory_products_model.dart';
import '../../../../data/models/models_user/purchase_model.dart';
import '../../../../data/models/models_user/vendor_model.dart';
import '../../../../providers/providers_user/inventory_products_provider.dart';
import '../../../../providers/providers_user/vendor_provider.dart';
import '../../../shared/widgets/section_ui.dart';
import '../../inventory_products/widgets/barcode_scanner_screen.dart';
import '../../inventory_products/widgets/inventory_product_vat_history_dialog.dart';
import '../controllers/purchases_controller.dart';
import 'purchase_line_item_row.dart';

/// Records a purchase over any number of products. Calls [Navigator.pop]
/// with the created [PurchaseDetailModel] on success, so the caller
/// (`PurchaseFormScreen`) can show a snackbar and — unlike the simpler
/// forms elsewhere — hand the fresh record straight to the detail screen
/// it pushes next, rather than a bare `true` the caller would need to
/// refetch to act on.
///
/// Supplier, received goods, then payment and review. The save bar stays
/// visible while the form scrolls, including on a phone.
class PurchaseForm extends ConsumerStatefulWidget {
  const PurchaseForm({super.key});

  @override
  ConsumerState<PurchaseForm> createState() => _PurchaseFormState();
}

class _PurchaseFormState extends ConsumerState<PurchaseForm> {
  final _formKey = GlobalKey<FormState>();
  final _billNumberController = TextEditingController();
  final _discountController = TextEditingController();
  final _remarkController = TextEditingController();

  VendorModel? _vendor;
  DateTime? _purchaseDate = DateTime.now();
  PaymentMethod _paymentMethod = PaymentMethod.cash;
  TaxScheme _taxScheme = TaxScheme.vat;

  final List<PurchaseLineItemData> _lines = [];
  final List<Key> _lineKeys = [];

  List<VendorModel> _vendorOptions = const [];
  bool _submitting = false;
  bool _addingLine = false;
  bool _loadingVendors = true;
  bool _vendorLoadFailed = false;
  final _scrollController = ScrollController();
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    // Vendors were already loaded for the list screen's own filter — this
    // form doesn't watch that provider (it may outlive the list screen,
    // e.g. reached directly), so it fetches its own copy once instead.
    Future.microtask(_loadVendors);
  }

  Future<void> _loadVendors() async {
    setState(() {
      _loadingVendors = true;
      _vendorLoadFailed = false;
    });
    try {
      final vendors = await ref
          .read(vendorRemoteDataSourceProvider)
          .selection();
      if (mounted) setState(() => _vendorOptions = vendors);
    } on ApiException {
      if (mounted) setState(() => _vendorLoadFailed = true);
    } finally {
      if (mounted) setState(() => _loadingVendors = false);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _billNumberController.dispose();
    _discountController.dispose();
    _remarkController.dispose();
    super.dispose();
  }

  // ── Lines ─────────────────────────────────────────────────────────────────

  Future<List<ProductModel>> _searchProducts(String query) async {
    try {
      final result = await ref
          .read(inventoryProductsRemoteDataSourceProvider)
          .list(
            search: query.trim().isEmpty ? null : query.trim(),
            active: true,
            size: 20,
          );
      return result.content;
    } on ApiException {
      if (mounted) {
        AppSnackBar.error(
          context,
          'Could not load products. Please try again.',
        );
      }
      return const [];
    }
  }

  /// Adds a line for [product], pre-filled with its default pack and that
  /// pack's usual cost — the values are right most of the time, so the
  /// cashier only corrects the exceptions.
  Future<void> _addLine(ProductModel product) async {
    if (_addingLine || _submitting) return;
    setState(() => _addingLine = true);
    List<ProductPurchaseUnitModel> units = const [];
    try {
      units = await ref
          .read(inventoryProductsRemoteDataSourceProvider)
          .purchaseUnits(product.id);
    } on ApiException {
      if (mounted) {
        setState(() => _addingLine = false);
        AppSnackBar.error(
          context,
          'Could not load packs. Please add this product again.',
        );
      }
      return;
    }
    if (!mounted) return;

    ProductPurchaseUnitModel? preferred;
    for (final unit in units) {
      if (unit.isDefault) {
        preferred = unit;
        break;
      }
    }
    preferred ??= units.isEmpty ? null : units.first;

    setState(() {
      _addingLine = false;
      _errorMessage = null;
      _lineKeys.add(UniqueKey());
      _lines.add(
        PurchaseLineItemData(
          product: product,
          unitOptions: units,
          unit: preferred,
          rate: preferred?.purchasePrice ?? 0,
        ),
      );
    });
  }

  Future<void> _scanToAdd() async {
    final barcode = await showBarcodeScannerSheet(context);
    if (barcode == null || !mounted) return;
    final matches = await _searchProducts(barcode);
    if (!mounted) return;
    if (matches.isEmpty) {
      AppSnackBar.error(context, 'No product found for this barcode.');
      return;
    }
    await _addLine(matches.first);
  }

  double get _goodsTotal => _lines.fold(0, (sum, line) => sum + line.lineTotal);

  double get _discount => double.tryParse(_discountController.text.trim()) ?? 0;

  double get _netEstimate {
    final net = _goodsTotal - _discount;
    return net < 0 ? 0 : net;
  }

  double get _vatEstimate {
    if (_taxScheme != TaxScheme.vat || _goodsTotal <= 0) return 0;
    final ratio = _netEstimate / _goodsTotal;
    return _lines.fold<double>(0, (sum, line) {
      final roundedLine = (line.lineTotal * 100).round() / 100;
      return sum + roundedLine * ratio * (line.unit?.currentVatRate ?? 0) / 100;
    });
  }

  Future<void> _editVat(PurchaseLineItemData line) async {
    final selected = line.unit;
    if (selected == null) return;
    await showInventoryProductVatHistoryDialog(
      context,
      productId: line.product.id,
      purchaseUnitId: selected.id,
      unitLabel: '${line.product.name} (${selected.unit.symbol})',
    );
    try {
      final units = await ref
          .read(inventoryProductsRemoteDataSourceProvider)
          .purchaseUnits(line.product.id);
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _lines.length; i++) {
          final current = _lines[i];
          if (current.product.id != line.product.id) continue;
          final matches = units.where((unit) => unit.id == current.unit?.id);
          if (matches.isNotEmpty) {
            _lines[i] = current.copyWith(unitOptions: units, unit: matches.first);
          }
        }
      });
    } on ApiException {
      if (mounted) {
        AppSnackBar.error(context, 'Could not refresh VAT rates. Add the product again before saving.');
      }
    }
  }

  // ── Submit ────────────────────────────────────────────────────────────────

  Future<void> _submit() async {
    if (_submitting || _addingLine) return;
    final invalidFields = _formKey.currentState?.validateGranularly() ?? {};
    if (invalidFields.isNotEmpty) {
      Scrollable.ensureVisible(
        invalidFields.first.context,
        duration: const Duration(milliseconds: 300),
        alignment: 0.15,
      );
      setState(
        () => _errorMessage = 'Check the highlighted fields before saving.',
      );
      return;
    }

    final vendor = _vendor;
    if (vendor == null) {
      setState(
        () => _errorMessage = 'Choose which supplier this bill is from.',
      );
      return;
    }
    final purchaseDate = _purchaseDate;
    if (purchaseDate == null) {
      setState(() => _errorMessage = 'Set the date the goods arrived.');
      return;
    }
    final completeLines = _lines.where((line) => line.isComplete).toList();
    if (completeLines.isEmpty || completeLines.length != _lines.length) {
      setState(
        () => _errorMessage = _lines.isEmpty
            ? 'Scan or search to add what you received.'
            : 'Check every item: choose a purchase unit, enter a quantity above zero, and a valid cost. No items have been saved.',
      );
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    final request = CreatePurchaseRequest(
      vendorId: vendor.id,
      billNumber: _billNumberController.text.trim(),
      purchaseDate: purchaseDate,
      paymentMethod: _paymentMethod,
      taxScheme: _taxScheme,
      discountAmount: _discount > 0 ? _discount : null,
      remark: _remarkController.text.trim().isEmpty
          ? null
          : _remarkController.text.trim(),
      items: [
        for (final line in completeLines)
          CreatePurchaseItemRequest(
            productId: line.product.id,
            purchaseUnitId: line.unit!.id,
            quantity: line.quantity,
            rate: line.rate,
          ),
      ],
    );

    try {
      final purchase = await ref
          .read(purchasesControllerProvider.notifier)
          .createPurchase(request);
      if (mounted) Navigator.of(context).pop(purchase);
    } on ApiException catch (e) {
      if (mounted) setState(() => _errorMessage = e.message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String? _requiredValidator(String? value, String label) =>
      (value == null || value.trim().isEmpty) ? '$label is required' : null;

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1240),
                  child: AbsorbPointer(
                    absorbing: _submitting,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildIntro(),
                        const SizedBox(height: 24),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final main = Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildBillPanel(),
                                const SizedBox(height: 20),
                                _buildItemsPanel(),
                              ],
                            );
                            if (constraints.maxWidth < 1000) {
                              return Column(
                                children: [
                                  main,
                                  const SizedBox(height: 20),
                                  _buildTotalsPanel(),
                                ],
                              );
                            }
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: main),
                                const SizedBox(width: 24),
                                SizedBox(
                                  width: 350,
                                  child: _buildTotalsPanel(),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          _buildSaveBar(),
        ],
      ),
    );
  }

  Widget _buildIntro() => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: AppColors.primarySoft,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: AppColors.primary.withValues(alpha: .3)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const CircleAvatar(
          radius: 26,
          backgroundColor: AppColors.primary,
          foregroundColor: AppColors.textOnPrimary,
          child: Icon(Icons.inventory_2_outlined, size: 28),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('New goods for your shop', style: AppTypography.heading),
              const SizedBox(height: 6),
              Text('सामान भित्र्याउनुहोस्', style: AppTypography.body),
              const SizedBox(height: 8),
              Text(
                'Keep the supplier’s bill beside you. Add what arrived, check the cost, then save.',
                style: AppTypography.bodySmall,
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildBillPanel() => _ReceiveSection(
    number: '1',
    title: 'Supplier & bill',
    subtitle: 'कसबाट सामान आयो? • Copy these details from the bill.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loadingVendors) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          const Text('Loading suppliers…', style: AppTypography.bodySmall),
          const SizedBox(height: 12),
        ],
        AppSearchableDropdownField<VendorModel>(
          label: 'Supplier / सप्लायर',
          selectedItem: _vendor,
          items: _vendorOptions,
          itemLabel: (v) => v.name,
          hint: 'Choose a supplier',
          searchHint: 'Type the supplier’s name',
          onChanged: (v) => setState(() => _vendor = v),
          validator: (v) =>
              v == null ? 'Choose the supplier on your bill' : null,
        ),
        if (_vendorLoadFailed)
          TextButton.icon(
            onPressed: _loadVendors,
            icon: const Icon(Icons.refresh),
            label: const Text('Could not load suppliers. Try again'),
          )
        else if (!_loadingVendors && _vendorOptions.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Add your supplier in Suppliers first, then return here.',
              style: AppTypography.bodySmall,
            ),
          ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, constraints) {
            final bill = AppTextField(
              controller: _billNumberController,
              label: 'Bill number / बिल नं.',
              hint: 'e.g. 1254',
              prefixIcon: Icons.receipt_long_outlined,
              validator: (v) => _requiredValidator(v, 'Bill number'),
              textInputAction: TextInputAction.next,
            );
            final date = AppDateField(
              label: 'Received date (AD)',
              value: _purchaseDate,
              onChanged: (date) => setState(() => _purchaseDate = date),
            );
            if (constraints.maxWidth < 500) {
              return Column(children: [bill, const SizedBox(height: 18), date]);
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: bill),
                const SizedBox(width: 16),
                Expanded(child: date),
              ],
            );
          },
        ),
      ],
    ),
  );

  Widget _buildItemsPanel() => _ReceiveSection(
    number: '2',
    title: 'What arrived?',
    subtitle: 'आएको सामान • Add each product from the bill.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_lines.isEmpty) ...[
          _buildProductPicker(),
          const SizedBox(height: 16),
        ],
        if (_lines.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                const Icon(
                  Icons.add_box_outlined,
                  size: 40,
                  color: AppColors.primaryDeep,
                ),
                const SizedBox(height: 14),
                Text(
                  'Start with your first product',
                  style: AppTypography.subtitle,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Choose a product above or scan its barcode.\nIts usual pack and cost will be filled in for you.',
                  textAlign: TextAlign.center,
                  style: AppTypography.bodySmall,
                ),
              ],
            ),
          )
        else ...[
          Text(
            '${_lines.length} item${_lines.length == 1 ? '' : 's'} added • Check quantities and buying costs',
            style: AppTypography.bodySmall,
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < _lines.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            PurchaseLineItemRow(
              key: _lineKeys[i],
              line: _lines[i],
              enabled: !_submitting,
              onChanged: (updated) => setState(() => _lines[i] = updated),
              onRemove: () => _removeLine(i),
              showVat: _taxScheme == TaxScheme.vat,
              onEditVat: () => _editVat(_lines[i]),
            ),
          ],
          const SizedBox(height: 16),
          _buildProductPicker(),
        ],
      ],
    ),
  );

  Widget _buildProductPicker() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AppSearchableDropdownField<ProductModel>(
        key: ValueKey(_lineKeys.length),
        label: _lines.isEmpty
            ? 'Find a product / सामान खोज्नुहोस्'
            : 'Add another product / अर्को सामान थप्नुहोस्',
        selectedItem: null,
        asyncItems: _searchProducts,
        itemLabel: (p) =>
            p.productCode == null ? p.name : '${p.name} (${p.productCode})',
        hint: 'Choose or search for a product',
        searchHint: 'Type a name or barcode',
        onChanged: (p) {
          if (p != null) _addLine(p);
        },
      ),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: _addingLine ? null : _scanToAdd,
          icon: const Icon(Icons.qr_code_scanner_rounded),
          label: const Text('Scan barcode'),
        ),
      ),
      if (_addingLine)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: LinearProgressIndicator(),
        ),
    ],
  );

  void _removeLine(int index) {
    final line = _lines[index];
    final key = _lineKeys[index];
    setState(() {
      _lines.removeAt(index);
      _lineKeys.removeAt(index);
    });
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${line.product.name} removed'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (!mounted || _submitting) return;
            setState(() {
              final position = index.clamp(0, _lines.length);
              _lines.insert(position, line);
              _lineKeys.insert(position, key);
            });
          },
        ),
      ),
    );
  }

  Widget _buildTotalsPanel() => _ReceiveSection(
    number: '3',
    title: 'Check your bill',
    subtitle: 'बिल जाँच्नुहोस् • Payment & total',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('How are you paying?', style: AppTypography.subtitle),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) => Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final method in PaymentMethod.values)
                SizedBox(
                  width: constraints.maxWidth < 260
                      ? constraints.maxWidth
                      : (constraints.maxWidth - 10) / 2,
                  child: _PaymentChoice(
                    method: method,
                    selected: _paymentMethod == method,
                    onTap: () => setState(() => _paymentMethod = method),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        AppDropdownField<TaxScheme>(
          label: 'Tax shown on the bill',
          value: _taxScheme,
          items: const [
            DropdownMenuItem(value: TaxScheme.vat, child: Text('VAT bill')),
            DropdownMenuItem(
              value: TaxScheme.nonVat,
              child: Text('Non-VAT bill'),
            ),
          ],
          onChanged: (v) {
            if (v != null) setState(() => _taxScheme = v);
          },
        ),
        const SizedBox(height: 18),
        AppTextField(
          controller: _discountController,
          label: 'Bill discount (Rs.) • optional',
          hint: '0.00',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}$')),
          ],
          onChanged: (_) => setState(() {}),
          validator: (v) {
            if (v == null || v.trim().isEmpty) return null;
            final discount = double.tryParse(v);
            if (discount == null || !discount.isFinite || discount < 0)
              return 'Enter a valid discount';
            if (discount > _goodsTotal)
              return 'Discount cannot exceed the goods total';
            return null;
          },
        ),
        const SizedBox(height: 8),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          title: const Text(
            'Add a note (optional)',
            style: AppTypography.bodySmall,
          ),
          leading: const Icon(Icons.notes_rounded, size: 20),
          children: [
            AppTextField.multiline(
              controller: _remarkController,
              label: 'Note',
              hint: 'Anything to remember about this delivery',
            ),
            const SizedBox(height: 12),
          ],
        ),
        const Divider(height: 28),
        _TotalRow(
          label: 'Goods total',
          value: 'Rs. ${formatMoneyAmount(_goodsTotal)}',
        ),
        const SizedBox(height: 12),
        _TotalRow(
          label: 'Discount',
          value: '− Rs. ${formatMoneyAmount(_discount)}',
        ),
        const SizedBox(height: 12),
        _TotalRow(
          label: 'Estimated VAT',
          value: 'Rs. ${formatMoneyAmount(_vatEstimate)}',
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Estimated total including VAT', style: AppTypography.bodySmall),
              const SizedBox(height: 8),
              Text(
                'Rs. ${formatMoneyAmount(_netEstimate + _vatEstimate)}',
                style: AppTypography.metric,
              ),
              const SizedBox(height: 10),
              const Text(
                'VAT uses each selected purchase unit’s rate. Check the saved receipt for the final total.',
                style: AppTypography.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline_rounded,
              size: 18,
              color: AppColors.textSecondary,
            ),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Check carefully. Saved receipts cannot be edited here.',
                style: AppTypography.bodySmall,
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _buildSaveBar() => Container(
    decoration: const BoxDecoration(
      color: AppColors.card,
      border: Border(top: BorderSide(color: AppColors.border)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    child: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_errorMessage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: AppFormError(
                      message: _errorMessage,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final summary = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_lines.length} item${_lines.length == 1 ? '' : 's'} • Rs. ${formatMoneyAmount(_netEstimate)}',
                        style: AppTypography.subtitle,
                      ),
                      const Text(
                        'Before tax • Saving adds these goods to stock',
                        style: AppTypography.bodySmall,
                      ),
                    ],
                  );
                  final save = BrandActionButton(
                    label: 'Save received stock',
                    icon: Icons.check_rounded,
                    loading: _submitting || _addingLine,
                    onPressed: _submit,
                  );
                  if (constraints.maxWidth < 650) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [summary, const SizedBox(height: 10), save],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: summary),
                      const SizedBox(width: 24),
                      SizedBox(width: 260, child: save),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ReceiveSection extends StatelessWidget {
  const _ReceiveSection({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.child,
  });
  final String number;
  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => SectionPanel(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  number,
                  style: AppTypography.subtitle.copyWith(
                    color: AppColors.textInverse,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppTypography.title),
                    const SizedBox(height: 4),
                    Text(subtitle, style: AppTypography.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          child,
        ],
      ),
    ),
  );
}

class _PaymentChoice extends StatelessWidget {
  const _PaymentChoice({
    required this.method,
    required this.selected,
    required this.onTap,
  });
  final PaymentMethod method;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, label) = switch (method) {
      PaymentMethod.cash => (Icons.payments_outlined, 'Cash / नगद'),
      PaymentMethod.card => (Icons.qr_code_rounded, 'Card / QR'),
      PaymentMethod.bankTransfer => (
        Icons.account_balance_outlined,
        'Bank / wallet',
      ),
      PaymentMethod.credit => (Icons.schedule_rounded, 'Credit / उधारो'),
    };
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? AppColors.primarySoft : AppColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? AppColors.primaryDeep : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 22),
                    const Spacer(),
                    if (selected)
                      const Icon(
                        Icons.check_circle,
                        size: 18,
                        color: AppColors.primaryDeep,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  label,
                  style: AppTypography.bodySmall.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label, style: AppTypography.bodySmall)),
      Flexible(
        child: Text(
          value,
          style: AppTypography.priceSmall,
          textAlign: TextAlign.end,
        ),
      ),
    ],
  );
}
