import 'package:flutter/material.dart';

import '../../../../core/core.dart';
import '../../../../data/models/models_user/inventory_units_model.dart';

/// One side of a category's unit policy (purchase or selling) — its
/// currently permitted units as chips, plus an "Add" action.
class InventoryCategoryUnitSection extends StatelessWidget {
  const InventoryCategoryUnitSection({
    super.key,
    required this.title,
    required this.units,
    required this.onAdd,
  });

  final String title;
  final List<InventoryUnitModel> units;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: AppTypography.subtitle)),
              AppButton(
                label: 'Add',
                size: AppButtonSize.sm,
                variant: AppButtonVariant.secondary,
                leading: const Icon(Icons.add, size: 16),
                onPressed: onAdd,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.smMd),
          if (units.isEmpty)
            Text(
              'No units permitted yet.',
              style: AppTypography.bodySmall.copyWith(
                color: AppColors.textMuted,
              ),
            )
          else
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [for (final unit in units) _UnitChip(unit: unit)],
            ),
        ],
      ),
    );
  }
}

class _UnitChip extends StatelessWidget {
  const _UnitChip({required this.unit});

  final InventoryUnitModel unit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(
        left: AppSpacing.smMd,
        right: AppSpacing.xs,
        top: AppSpacing.xs,
        bottom: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppBorderRadius.radiusFull,
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${unit.name} (${unit.symbol})', style: AppTypography.bodySmall),
        ],
      ),
    );
  }
}
