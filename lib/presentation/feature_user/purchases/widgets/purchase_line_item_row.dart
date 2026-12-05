import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/core.dart';
import '../../../../data/models/models_shared/commerce_model.dart';
import '../../../../data/models/models_user/inventory_products_model.dart';

/// One received line: a product, the pack it arrived in, how many, and what
/// each cost.
///
/// The form owns these — a line only exists once a product has been picked,
/// so there is never a half-empty row waiting to be filled in.
class PurchaseLineItemData {
  const PurchaseLineItemData({
    required this.product,
    required this.unitOptions,
    this.unit,
    this.quantity = 1,
    this.rate = 0,
  });

  final ProductModel product;
  final List<ProductPurchaseUnitModel> unitOptions;
  final ProductPurchaseUnitModel? unit;
  final double quantity;
  final double rate;

  double get lineTotal => quantity * rate;

  bool get isComplete =>
      unit != null &&
      quantity.isFinite &&
      quantity > 0 &&
      rate.isFinite &&
      rate >= 0;

  PurchaseLineItemData copyWith({
    ProductPurchaseUnitModel? unit,
    List<ProductPurchaseUnitModel>? unitOptions,
    double? quantity,
    double? rate,
  }) => PurchaseLineItemData(
    product: product,
    unitOptions: unitOptions ?? this.unitOptions,
    unit: unit ?? this.unit,
    quantity: quantity ?? this.quantity,
    rate: rate ?? this.rate,
  );
}

/// A received item with unit selection before quantity and cost, followed
/// by an explicit calculation so the user can check the entry.
class PurchaseLineItemRow extends StatefulWidget {
  const PurchaseLineItemRow({
    super.key,
    required this.line,
    required this.enabled,
    required this.onChanged,
    required this.onRemove,
    required this.showVat,
    required this.onEditVat,
  });

  final PurchaseLineItemData line;
  final bool enabled;
  final ValueChanged<PurchaseLineItemData> onChanged;
  final VoidCallback onRemove;
  final bool showVat;
  final VoidCallback onEditVat;

  @override
  State<PurchaseLineItemRow> createState() => _PurchaseLineItemRowState();
}

class _PurchaseLineItemRowState extends State<PurchaseLineItemRow> {
  late final _quantity = TextEditingController(
    text: _trim(widget.line.quantity),
  );
  late final _rate = TextEditingController(
    text: formatMoneyAmount(widget.line.rate),
  );

  static String _trim(double value) =>
      value % 1 == 0 ? value.toInt().toString() : value.toString();

  @override
  void didUpdateWidget(PurchaseLineItemRow old) {
    super.didUpdateWidget(old);
    // The rate follows the pack when a different one is picked.
    if (old.line.unit?.id != widget.line.unit?.id) {
      _rate.text = formatMoneyAmount(widget.line.rate);
    }
  }

  @override
  void dispose() {
    _quantity.dispose();
    _rate.dispose();
    super.dispose();
  }

  void _push({ProductPurchaseUnitModel? unit}) {
    if (unit != null) {
      _rate.text = formatMoneyAmount(unit.purchasePrice);
    }
    widget.onChanged(
      widget.line.copyWith(
        unit: unit,
        quantity: double.tryParse(_quantity.text.trim()) ?? 0,
        rate: double.tryParse(_rate.text.trim()) ?? 0,
      ),
    );
  }

  void _changeQuantity(double change) {
    final current = double.tryParse(_quantity.text) ?? 0;
    final next = current + change;
    if (next <= 0) return;
    _quantity.text = _trim(next);
    _push();
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final needsUnit = line.unit == null;
    final quantity = _NumberField(
      controller: _quantity,
      label: 'Quantity / परिमाण',
      enabled: widget.enabled,
      onChanged: (_) => _push(),
      validator: (value) {
        final quantity = double.tryParse(value?.trim() ?? '');
        return quantity == null || !quantity.isFinite || quantity <= 0
            ? 'Enter a quantity above zero'
            : null;
      },
    );
    final cost = _NumberField(
      controller: _rate,
      label: 'Cost per ${line.unit?.unit.symbol ?? 'pack'} (Rs.)',
      enabled: widget.enabled,
      onChanged: (_) => _push(),
      validator: (value) {
        final rate = double.tryParse(value?.trim() ?? '');
        return rate == null || !rate.isFinite || rate < 0
            ? 'Enter a valid buying cost'
            : null;
      },
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: needsUnit ? AppColors.warning : AppColors.borderStrong,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.inventory_2_outlined, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(line.product.name, style: AppTypography.subtitle),
                    if (line.product.productCode?.isNotEmpty == true)
                      Text(
                        line.product.productCode!,
                        style: AppTypography.bodySmall,
                      ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, size: 22),
                tooltip: 'Remove ${line.product.name}',
                onPressed: widget.enabled ? widget.onRemove : null,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _UnitField(
            line: line,
            enabled: widget.enabled,
            onChanged: (unit) => _push(unit: unit),
          ),
          if (widget.showVat && line.unit != null)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  line.unit!.currentVatRate == null
                      ? 'Purchase VAT: not configured (0%)'
                      : 'Purchase VAT: ${formatMoneyAmount(line.unit!.currentVatRate!)}%',
                  style: AppTypography.bodySmall,
                ),
                TextButton(
                  onPressed: widget.enabled ? widget.onEditVat : null,
                  child: const Text('Change VAT rate'),
                ),
              ],
            ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 440) {
                return Column(
                  children: [quantity, const SizedBox(height: 14), cost],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: quantity),
                  const SizedBox(width: 16),
                  Expanded(child: cost),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton(
                onPressed: widget.enabled && line.quantity > 1
                    ? () => _changeQuantity(-1)
                    : null,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: EdgeInsets.zero,
                ),
                child: Semantics(
                  label: 'Decrease quantity',
                  child: const Icon(Icons.remove, size: 20),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: widget.enabled ? () => _changeQuantity(1) : null,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: EdgeInsets.zero,
                ),
                child: Semantics(
                  label: 'Increase quantity',
                  child: const Icon(Icons.add, size: 20),
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Or type the quantity above',
                  style: AppTypography.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              runSpacing: 8,
              children: [
                Text(
                  '${_trim(line.quantity)} ${line.unit?.unit.symbol ?? 'packs'} × Rs. ${formatMoneyAmount(line.rate)}',
                  style: AppTypography.bodySmall,
                ),
                Text(
                  'Rs. ${formatMoneyAmount(line.lineTotal)}',
                  style: AppTypography.subtitle,
                ),
              ],
            ),
          ),
          if (needsUnit)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                line.unitOptions.isEmpty
                    ? 'No receiving pack is set up. Open this product in Products and add a purchase unit, then add it here again.'
                    : 'Choose the pack shown on your supplier’s bill.',
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.primaryDeep,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.label,
    required this.enabled,
    required this.onChanged,
    required this.validator,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final FormFieldValidator<String> validator;

  @override
  Widget build(BuildContext context) {
    return AppTextField(
      controller: controller,
      label: label,
      enabled: enabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*$')),
      ],
      onChanged: onChanged,
      validator: validator,
      textInputAction: TextInputAction.next,
    );
  }
}

class _UnitField extends StatelessWidget {
  const _UnitField({
    required this.line,
    required this.enabled,
    required this.onChanged,
  });

  final PurchaseLineItemData line;
  final bool enabled;
  final ValueChanged<ProductPurchaseUnitModel?> onChanged;

  @override
  Widget build(BuildContext context) {
    return AppDropdownField<ProductPurchaseUnitModel>(
      label: 'Received as / प्याक',
      value: line.unit,
      enabled: enabled && line.unitOptions.isNotEmpty,
      hint: line.unitOptions.isEmpty ? 'None set up' : 'Choose a pack',
      items: [
        for (final unit in line.unitOptions)
          DropdownMenuItem(
            value: unit,
            child: Text('${unit.unit.name} (${unit.unit.symbol})'),
          ),
      ],
      onChanged: onChanged,
    );
  }
}
