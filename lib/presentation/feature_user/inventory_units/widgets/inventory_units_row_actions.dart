import 'package:flutter/material.dart';

import '../../../../core/core.dart';

enum InventoryUnitRowAction { edit }

/// The per-row action menu shared by the table (desktop) and card (mobile)
/// layouts, so the set of actions and their icons/labels only live once.
///
/// System-defined units can't be edited (see
/// [InventoryUnitModel.isEditable]) — those rows show a lock icon instead
/// of the action menu.
class InventoryUnitRowActionsMenu extends StatelessWidget {
  const InventoryUnitRowActionsMenu({
    super.key,
    required this.isEditable,
    required this.onSelected,
  });

  final bool isEditable;
  final ValueChanged<InventoryUnitRowAction> onSelected;

  @override
  Widget build(BuildContext context) {
    if (!isEditable) {
      return const Tooltip(
        message: 'System-defined — read only',
        child: Icon(
          Icons.lock_outline_rounded,
          size: 20,
          color: AppColors.iconInactive,
        ),
      );
    }

    return PopupMenuButton<InventoryUnitRowAction>(
      onSelected: onSelected,
      icon: const Icon(Icons.more_vert_rounded),
      tooltip: 'Actions',
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: InventoryUnitRowAction.edit,
          child: _MenuRow(icon: Icons.edit_outlined, label: 'Edit unit'),
        ),
      ],
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    const color = AppColors.textPrimary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: AppSpacing.smMd),
        Text(label, style: AppTypography.body.copyWith(color: color)),
      ],
    );
  }
}
