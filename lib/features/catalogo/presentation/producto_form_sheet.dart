import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../data/catalogo_providers.dart';
import '../domain/catalogo_models.dart';

/// Opens a modal bottom sheet to create or edit a canonical product.
Future<bool> showProductoFormSheet(
  BuildContext context, {
  Producto? existing,
  String? initialName,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) =>
        ProductoFormSheet(existing: existing, initialName: initialName),
  );
  return result ?? false;
}

/// Opens [ProductoFormSheet] in creation mode and returns the newly created
/// [Producto] row, or `null` if cancelled.
Future<Producto?> showCreateProductoAndReturn(
  BuildContext context, {
  String? initialName,
}) {
  return showModalBottomSheet<Producto>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ProductoFormSheet(
      initialName: initialName,
      returnCreatedProduct: true,
    ),
  );
}

class ProductoFormSheet extends ConsumerStatefulWidget {
  const ProductoFormSheet({
    super.key,
    this.existing,
    this.initialName,
    this.returnCreatedProduct = false,
  });

  final Producto? existing;
  final String? initialName;
  final bool returnCreatedProduct;

  @override
  ConsumerState<ProductoFormSheet> createState() => _ProductoFormSheetState();
}

class _ProductoFormSheetState extends ConsumerState<ProductoFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nombreController;
  late String _unidad;
  late String _categoria;
  late bool _activo;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nombreController = TextEditingController(
      text: existing?.nombreCanonico ?? widget.initialName?.trim() ?? '',
    );
    _unidad = existing?.unidad ?? ProductoUnidades.values.first;
    _categoria = existing?.categoria ?? ProductoCategorias.values.first;
    _activo = existing == null ? true : existing.activo == 1;
  }

  @override
  void dispose() {
    _nombreController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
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
        final id = await repo.createProducto(
          nombreCanonico: _nombreController.text,
          unidad: _unidad,
          categoria: _categoria,
          activo: _activo,
        );
        if (mounted) {
          if (widget.returnCreatedProduct) {
            final created = await repo.getProductoById(id);
            if (mounted) {
              Navigator.of(context).pop(created);
            }
          } else {
            Navigator.of(context).pop(true);
          }
        }
      } else {
        await repo.updateProducto(
          id: existing.id,
          nombreCanonico: _nombreController.text,
          unidad: _unidad,
          categoria: _categoria,
          activo: _activo,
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
              ? 'Ya existe un producto con ese nombre en el catálogo. Selecciónalo directamente o guárdalo como alias.'
              : mapDatabaseErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    return FormSheetScaffold(
      title: isEditing ? 'Editar producto' : 'Nuevo producto',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        TextFormField(
          controller: _nombreController,
          decoration: const InputDecoration(
            labelText: 'Nombre canónico *',
            hintText: 'Ej. Glifosato 480 SL',
          ),
          maxLength: 150,
          textCapitalization: TextCapitalization.sentences,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) {
              return 'Ingresa el nombre canónico del producto.';
            }
            if (trimmed.length > 150) {
              return 'Máximo 150 caracteres.';
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _unidad,
          decoration: const InputDecoration(labelText: 'Unidad base *'),
          items: ProductoUnidades.values
              .map(
                (unit) =>
                    DropdownMenuItem<String>(value: unit, child: Text(unit)),
              )
              .toList(growable: false),
          onChanged: (value) {
            if (value != null) {
              setState(() => _unidad = value);
            }
          },
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: _categoria,
          decoration: const InputDecoration(labelText: 'Categoría *'),
          items: ProductoCategorias.values
              .map(
                (cat) => DropdownMenuItem<String>(
                  value: cat,
                  child: Text(ProductoCategorias.label(cat)),
                ),
              )
              .toList(growable: false),
          onChanged: (value) {
            if (value != null) {
              setState(() => _categoria = value);
            }
          },
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Producto activo'),
          subtitle: const Text(
            'Disponible para compras, aplicaciones y conteos',
          ),
          value: _activo,
          onChanged: (value) => setState(() => _activo = value),
        ),
      ],
    );
  }
}
