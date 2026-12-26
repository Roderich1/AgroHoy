import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../data/catalogo_providers.dart';

/// Opens a modal bottom sheet to create or edit a product alias.
Future<bool> showAliasFormSheet(
  BuildContext context, {
  ProductoAlias? existing,
  String? initialProductoId,
  String? initialAlias,
  required List<Producto> productos,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => AliasFormSheet(
      existing: existing,
      initialProductoId: initialProductoId,
      initialAlias: initialAlias,
      productos: productos,
    ),
  );
  return result ?? false;
}

/// Opens [AliasFormSheet] in creation mode and returns the canonical
/// [Producto] associated with the newly created alias, or `null` if cancelled.
Future<Producto?> showCreateAliasAndReturnProduct(
  BuildContext context, {
  required List<Producto> productos,
  String? initialProductoId,
  String? initialAlias,
}) {
  return showModalBottomSheet<Producto>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => AliasFormSheet(
      initialProductoId: initialProductoId,
      initialAlias: initialAlias,
      productos: productos,
      returnCanonicalProduct: true,
    ),
  );
}

class AliasFormSheet extends ConsumerStatefulWidget {
  const AliasFormSheet({
    super.key,
    this.existing,
    this.initialProductoId,
    this.initialAlias,
    this.returnCanonicalProduct = false,
    required this.productos,
  });

  final ProductoAlias? existing;
  final String? initialProductoId;
  final String? initialAlias;
  final bool returnCanonicalProduct;
  final List<Producto> productos;

  @override
  ConsumerState<AliasFormSheet> createState() => _AliasFormSheetState();
}

class _AliasFormSheetState extends ConsumerState<AliasFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _aliasController;
  String? _productoId;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _aliasController = TextEditingController(
      text: existing?.alias ?? widget.initialAlias?.trim() ?? '',
    );
    _productoId =
        existing?.productoId ??
        widget.initialProductoId ??
        (widget.productos.isNotEmpty ? widget.productos.first.id : null);
  }

  @override
  void dispose() {
    _aliasController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final productoId = _productoId;
    if (productoId == null) {
      setState(() {
        _errorMessage = 'Selecciona un producto canónico.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final repo = ref.read(catalogoRepositoryProvider);
      final existing = widget.existing;
      if (existing == null) {
        await repo.createAlias(
          productoId: productoId,
          alias: _aliasController.text,
        );
        if (mounted) {
          if (widget.returnCanonicalProduct) {
            Producto? canonical;
            for (final producto in widget.productos) {
              if (producto.id == productoId) {
                canonical = producto;
                break;
              }
            }
            canonical ??= await repo.getProductoById(productoId);
            if (mounted) {
              Navigator.of(context).pop(canonical);
            }
          } else {
            Navigator.of(context).pop(true);
          }
        }
      } else {
        await repo.updateAlias(
          id: existing.id,
          productoId: productoId,
          alias: _aliasController.text,
        );
        if (mounted) {
          Navigator.of(context).pop(true);
        }
      }
    } catch (error) {
      if (mounted) {
        final text = error.toString().toLowerCase();
        setState(() {
          _isSaving = false;
          _errorMessage = text.contains('unique')
              ? 'Ese alias ya está registrado en el catálogo.'
              : mapDatabaseErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    return FormSheetScaffold(
      title: isEditing ? 'Editar alias' : 'Nuevo alias',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _productoId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Producto canónico *'),
          items: widget.productos
              .map(
                (producto) => DropdownMenuItem<String>(
                  value: producto.id,
                  child: Text(
                    '${producto.nombreCanonico} (${producto.unidad})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: (value) => setState(() => _productoId = value),
          validator: (value) =>
              value == null ? 'Selecciona un producto.' : null,
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _aliasController,
          decoration: const InputDecoration(
            labelText: 'Nombre comercial / alias *',
            hintText: 'Ej. Roundup Full',
          ),
          maxLength: 150,
          textCapitalization: TextCapitalization.words,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) {
              return 'Ingresa el alias comercial.';
            }
            if (trimmed.length > 150) {
              return 'Máximo 150 caracteres.';
            }
            return null;
          },
        ),
      ],
    );
  }
}
