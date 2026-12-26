import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../data/campanas_providers.dart';

/// Opens a modal bottom sheet to create or edit a grower.
Future<bool> showProductorFormSheet(
  BuildContext context, {
  Productor? existing,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ProductorFormSheet(existing: existing),
  );
  return result ?? false;
}

class ProductorFormSheet extends ConsumerStatefulWidget {
  const ProductorFormSheet({super.key, this.existing});

  final Productor? existing;

  @override
  ConsumerState<ProductorFormSheet> createState() => _ProductorFormSheetState();
}

class _ProductorFormSheetState extends ConsumerState<ProductorFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nombreController;
  late final TextEditingController _telefonoController;
  late bool _activo;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nombreController = TextEditingController(text: existing?.nombre ?? '');
    _telefonoController = TextEditingController(text: existing?.telefono ?? '');
    _activo = existing == null ? true : existing.activo == 1;
  }

  @override
  void dispose() {
    _nombreController.dispose();
    _telefonoController.dispose();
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
      final repo = ref.read(campanasRepositoryProvider);
      final existing = widget.existing;
      if (existing == null) {
        await repo.createProductor(
          nombre: _nombreController.text,
          telefono: _telefonoController.text,
          activo: _activo,
        );
      } else {
        await repo.updateProductor(
          id: existing.id,
          nombre: _nombreController.text,
          telefono: _telefonoController.text,
          activo: _activo,
        );
      }
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = mapDatabaseErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    return FormSheetScaffold(
      title: isEditing ? 'Editar productor' : 'Nuevo productor',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        TextFormField(
          controller: _nombreController,
          decoration: const InputDecoration(
            labelText: 'Nombre del productor *',
            hintText: 'Ej. Carlos Méndez',
          ),
          maxLength: 120,
          textCapitalization: TextCapitalization.words,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) {
              return 'Ingresa el nombre del productor.';
            }
            if (trimmed.length > 120) {
              return 'Máximo 120 caracteres.';
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _telefonoController,
          decoration: const InputDecoration(
            labelText: 'Teléfono (opcional)',
            hintText: 'Ej. 71234567',
          ),
          maxLength: 40,
          keyboardType: TextInputType.phone,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.length > 40) {
              return 'Máximo 40 caracteres.';
            }
            return null;
          },
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Productor activo'),
          subtitle: const Text(
            'Disponible para asignar lotes en nuevas campañas',
          ),
          value: _activo,
          onChanged: (value) => setState(() => _activo = value),
        ),
      ],
    );
  }
}
