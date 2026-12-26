import 'package:flutter/material.dart';

/// Virtualized, incrementally paginated [ListView] for long field lists
/// (Kardex movements, purchase notes, and applications).
///
/// Renders [pageSize] items initially and appends a 48dp+ "Mostrar más" footer
/// only when `items.length > visibleCount`.
class PaginatedListView<T> extends StatefulWidget {
  const PaginatedListView({
    super.key,
    required this.items,
    required this.itemBuilder,
    this.pageSize = 30,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 96),
    this.spacing = 12,
  });

  final List<T> items;
  final Widget Function(BuildContext context, T item, int index) itemBuilder;
  final int pageSize;
  final EdgeInsetsGeometry padding;
  final double spacing;

  @override
  State<PaginatedListView<T>> createState() => _PaginatedListViewState<T>();
}

class _PaginatedListViewState<T> extends State<PaginatedListView<T>> {
  late int _limit;

  @override
  void initState() {
    super.initState();
    _limit = widget.pageSize;
  }

  @override
  void didUpdateWidget(covariant PaginatedListView<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pageSize != oldWidget.pageSize && _limit < widget.pageSize) {
      _limit = widget.pageSize;
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.items.length;
    final visibleCount = total < _limit ? total : _limit;
    final remaining = total - visibleCount;
    final hasMore = remaining > 0;

    return ListView.separated(
      padding: widget.padding,
      itemCount: visibleCount + (hasMore ? 1 : 0),
      separatorBuilder: (_, _) => SizedBox(height: widget.spacing),
      itemBuilder: (context, index) {
        if (index < visibleCount) {
          return widget.itemBuilder(context, widget.items[index], index);
        }
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: OutlinedButton.icon(
              onPressed: () {
                setState(() {
                  _limit += widget.pageSize;
                });
              },
              icon: const Icon(Icons.expand_more),
              label: Text('Mostrar más ($remaining restantes)'),
            ),
          ),
        );
      },
    );
  }
}
