import 'package:flutter/material.dart';

/// Descriptor for a removable active filter chip shown below [AppSearchFilterBar].
class ActiveFilterChipData {
  const ActiveFilterChipData({
    required this.label,
    required this.onDeleted,
  });

  final String label;
  final VoidCallback onDeleted;
}

/// Compact single-row search bar with optional `Filtros` button (with count
/// badge) and optional removable active filter chips strip.
class AppSearchFilterBar extends StatelessWidget {
  const AppSearchFilterBar({
    super.key,
    required this.controller,
    required this.onChanged,
    this.hintText = 'Buscar...',
    this.onClearSearch,
    this.onOpenFilters,
    this.activeFilterCount = 0,
    this.activeFilterChips = const <ActiveFilterChipData>[],
    this.onClearAllFilters,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String hintText;
  final VoidCallback? onClearSearch;
  final VoidCallback? onOpenFilters;
  final int activeFilterCount;
  final List<ActiveFilterChipData> activeFilterChips;
  final VoidCallback? onClearAllFilters;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasQuery = controller.text.isNotEmpty;
    final rounded = BorderRadius.circular(14);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: hintText,
                  filled: true,
                  fillColor: colorScheme.surfaceContainerHigh,
                  prefixIcon: Icon(
                    Icons.search,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  suffixIcon: hasQuery
                      ? IconButton(
                          tooltip: 'Limpiar búsqueda',
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: () {
                            controller.clear();
                            if (onClearSearch != null) {
                              onClearSearch!();
                            } else {
                              onChanged('');
                            }
                          },
                          icon: const Icon(Icons.close),
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: rounded,
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: rounded,
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: rounded,
                    borderSide: BorderSide(
                      color: colorScheme.primary,
                      width: 1.5,
                    ),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
              ),
            ),
            if (onOpenFilters != null) ...[
              const SizedBox(width: 8),
              _FilterActionButton(
                activeCount: activeFilterCount,
                onPressed: onOpenFilters!,
              ),
            ],
          ],
        ),
        if (activeFilterChips.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final chip in activeFilterChips) ...[
                  InputChip(
                    label: Text(chip.label),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onDeleted: chip.onDeleted,
                  ),
                  const SizedBox(width: 6),
                ],
                if (onClearAllFilters != null)
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: onClearAllFilters,
                    child: const Text('Limpiar'),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _FilterActionButton extends StatelessWidget {
  const _FilterActionButton({
    required this.activeCount,
    required this.onPressed,
  });

  final int activeCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasActive = activeCount > 0;

    return Tooltip(
      message: hasActive ? 'Filtros ($activeCount activos)' : 'Filtros',
      child: Material(
        color: hasActive
            ? colorScheme.primaryContainer
            : colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPressed,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  Icons.tune_rounded,
                  color: hasActive
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurfaceVariant,
                ),
                if (hasActive)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colorScheme.primary,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$activeCount',
                        style: TextStyle(
                          color: colorScheme.onPrimary,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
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
