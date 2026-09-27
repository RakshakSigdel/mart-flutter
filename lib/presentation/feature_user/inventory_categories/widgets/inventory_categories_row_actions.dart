import 'package:flutter/material.dart';

import '../../../../core/core.dart';

enum InventoryCategoryRowAction { viewDetails, edit }

/// The per-row action menu shared by the table (desktop) and card (mobile)
/// layouts, so the set of actions and their icons/labels only live once.
class InventoryCategoryRowActionsMenu extends StatelessWidget {
  const InventoryCategoryRowActionsMenu({super.key, required this.onSelected});

  final ValueChanged<InventoryCategoryRowAction> onSelected;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<InventoryCategoryRowAction>(
      onSelected: onSelected,
      icon: const Icon(Icons.more_vert_rounded),
      tooltip: 'Actions',
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: InventoryCategoryRowAction.viewDetails,
          child: _MenuRow(
            icon: Icons.visibility_outlined,
            label: 'View details',
          ),
        ),
        PopupMenuItem(
          value: InventoryCategoryRowAction.edit,
          child: _MenuRow(icon: Icons.edit_outlined, label: 'Edit category'),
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
