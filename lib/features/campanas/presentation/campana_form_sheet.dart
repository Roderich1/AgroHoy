import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../data/campanas_providers.dart';
import '../domain/campana_models.dart';

/// Opens a modal bottom sheet to create or edit a campaign.
Future<bool> showCampanaFormSheet(
  BuildContext context, {
  Campana? existing,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => CampanaFormSheet(existing: existing),
  );
  return result ?? false;
}

class CampanaFormSheet extends ConsumerStatefulWidget {
  const CampanaFormSheet({super.key, this.existing});

  final Campana? existing;

  @override
  ConsumerState<CampanaFormSheet> createState() => _CampanaFormSheetState();
}

class _CampanaFormSheetState extends ConsumerState<CampanaFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nombreController;
  late final TextEditingController _fechaInicioController;
  late final TextEditingController _fechaFinController;
  late String _estado;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nombreController = TextEditingController(text: existing?.nombre ?? '');
    _fechaInicioController = TextEditingController(
      text: existing?.fechaInicio ?? _formatIsoDate(DateTime.now()),
    );
    _fechaFinController = TextEditingController(text: existing?.fechaFin ?? '');
    _estado = existing?.estado ?? CampanaEstados.activa;
  }

  @override
  void dispose() {
    _nombreController.dispose();
    _fechaInicioController.dispose();
    _fechaFinController.dispose();
    super.dispose();
  }

  static String _formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String? _validateIsoDate(String? value, {required bool requiredField}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return requiredField ? 'Ingresa la fecha (AAAA-MM-DD).' : null;
    }
    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)) {
      return 'Usa el formato AAAA-MM-DD.';
    }
    return null;
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final startText = _fechaInicioController.text.trim();
    final endText = _fechaFinController.text.trim();
    if (endText.isNotEmpty) {
      final start = DateTime.parse(startText);
      final end = DateTime.parse(endText);
      if (end.isBefore(start)) {
        setState(() {
          _errorMessage =
              'La fecha de fin no puede ser anterior a la fecha de inicio.';
        });
        return;
      }
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final repo = ref.read(campanasRepositoryProvider);
      final existing = widget.existing;
      if (existing == null) {
        await repo.createCampana(
          nombre: _nombreController.text,
          estado: _estado,
          fechaInicio: startText,
          fechaFin: endText.isEmpty ? null : endText,
        );
      } else {
        await repo.updateCampana(
          id: existing.id,
          nombre: _nombreController.text,
          estado: _estado,
          fechaInicio: startText,
          fechaFin: endText.isEmpty ? null : endText,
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
      title: isEditing ? 'Editar campaña' : 'Nueva campaña',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        TextFormField(
          controller: _nombreController,
          decoration: const InputDecoration(
            labelText: 'Nombre de campaña *',
            hintText: 'Ej. Invierno 2026',
          ),
          maxLength: 120,
          textCapitalization: TextCapitalization.words,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) {
              return 'Ingresa el nombre de la campaña.';
            }
            if (trimmed.length > 120) {
              return 'Máximo 120 caracteres.';
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _estado,
          decoration: const InputDecoration(labelText: 'Estado'),
          items: CampanaEstados.values
              .map(
                (estado) => DropdownMenuItem<String>(
                  value: estado,
                  child: Text(CampanaEstados.label(estado)),
                ),
              )
              .toList(growable: false),
          onChanged: (value) {
            if (value != null) {
              setState(() => _estado = value);
            }
          },
        ),
        const SizedBox(height: 16),
        FieldDateChips(
          controller: _fechaInicioController,
          label: 'Fecha de inicio *',
          enabled: !_isSaving,
          validator: (value) => _validateIsoDate(value, requiredField: true),
        ),
        const SizedBox(height: 16),
        FieldDateChips(
          controller: _fechaFinController,
          label: 'Fecha de fin (opcional)',
          enabled: !_isSaving,
          required: false,
          allowClear: true,
          onChanged: () => setState(() {}),
          validator: (value) => _validateIsoDate(value, requiredField: false),
        ),
      ],
    );
  }
}
