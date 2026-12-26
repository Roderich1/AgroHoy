import 'package:flutter/material.dart';

import 'soft_icon_box.dart';

/// Data model for a single row inside [GroupedMenuCard].
class GroupedMenuItem {
  const GroupedMenuItem({
    required this.icon,
    this.iconColor,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;
}

/// Single clean card grouping N menu rows with tinted leading icons and
/// indented hairline dividers (`minTileHeight: 56`).
class GroupedMenuCard extends StatelessWidget {
  const GroupedMenuCard({
    super.key,
    required this.items,
  });

  final List<GroupedMenuItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            _GroupedMenuTile(
              item: items[i],
              defaultIconColor: colorScheme.primary,
              chevronColor: colorScheme.onSurfaceVariant,
              titleStyle: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              subtitleStyle: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (i < items.length - 1) const Divider(height: 1, indent: 68),
          ],
        ],
      ),
    );
  }
}

class _GroupedMenuTile extends StatelessWidget {
  const _GroupedMenuTile({
    required this.item,
    required this.defaultIconColor,
    required this.chevronColor,
    this.titleStyle,
    this.subtitleStyle,
  });

  final GroupedMenuItem item;
  final Color defaultIconColor;
  final Color chevronColor;
  final TextStyle? titleStyle;
  final TextStyle? subtitleStyle;

  @override
  Widget build(BuildContext context) {
    final isInteractive = item.enabled && item.onTap != null;
    final effectiveColor = isInteractive
        ? (item.iconColor ?? defaultIconColor)
        : Theme.of(context).colorScheme.outline;

    return ListTile(
      enabled: isInteractive,
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading: SoftIconBox(
        icon: item.icon,
        color: effectiveColor,
        size: 40,
        iconSize: 20,
        borderRadius: 12,
      ),
      title: Text(
        item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: titleStyle?.copyWith(
          color: isInteractive
              ? null
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      subtitle: item.subtitle == null
          ? null
          : Text(
              item.subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subtitleStyle,
            ),
      trailing:
          item.trailing ??
          Icon(
            Icons.chevron_right,
            color: isInteractive
                ? chevronColor
                : Theme.of(context).colorScheme.outlineVariant,
          ),
      onTap: isInteractive ? item.onTap : null,
    );
  }
}
