import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../data/campanas_providers.dart';

/// Opens a modal bottom sheet to create or edit a campaign plot.
Future<bool> showLoteFormSheet(
  BuildContext context, {
  CampanaLote? existing,
  required List<Campana> campanas,
  required List<Productor> productores,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => LoteFormSheet(
      existing: existing,
      campanas: campanas,
      productores: productores,
    ),
  );
  return result ?? false;
}

class LoteFormSheet extends ConsumerStatefulWidget {
  const LoteFormSheet({
    super.key,
    this.existing,
    required this.campanas,
    required this.productores,
  });

  final CampanaLote? existing;
  final List<Campana> campanas;
  final List<Productor> productores;

  @override
  ConsumerState<LoteFormSheet> createState() => _LoteFormSheetState();
}

class _LoteFormSheetState extends ConsumerState<LoteFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nombreLoteController;
  late final TextEditingController _hectareasController;
  String? _campanaId;
  String? _productorId;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _campanaId =
        existing?.campanaId ??
        (widget.campanas.isNotEmpty ? widget.campanas.first.id : null);
    _productorId =
        existing?.productorId ??
        (widget.productores.isNotEmpty ? widget.productores.first.id : null);
    _nombreLoteController = TextEditingController(
      text: existing?.nombreLote ?? 'Principal',
    );
    _hectareasController = TextEditingController(
      text: existing != null
          ? ScaledDecimal.formatHectares(
              existing.hectareas,
              trimTrailingZeros: true,
            )
          : '',
    );
  }

  @override
  void dispose() {
    _nombreLoteController.dispose();
    _hectareasController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final campanaId = _campanaId;
    final productorId = _productorId;
    if (campanaId == null || productorId == null) {
      setState(() {
        _errorMessage = 'Selecciona una campaña y un productor.';
      });
      return;
    }

    final hectareasScale2 = ScaledDecimal.tryParseHectares(
      _hectareasController.text,
    );
    if (hectareasScale2 == null || hectareasScale2 <= 0) {
      setState(() {
        _errorMessage =
            'Ingresa hectáreas válidas mayores a 0 (máx. 2 decimales).';
      });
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
        await repo.createLote(
          campanaId: campanaId,
          productorId: productorId,
          nombreLote: _nombreLoteController.text,
          hectareasScale2: hectareasScale2,
        );
      } else {
        await repo.updateLote(
          id: existing.id,
          campanaId: campanaId,
          productorId: productorId,
          nombreLote: _nombreLoteController.text,
          hectareasScale2: hectareasScale2,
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
      title: isEditing ? 'Editar lote' : 'Nuevo lote',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _campanaId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Campaña *'),
          items: widget.campanas
              .map(
                (campana) => DropdownMenuItem<String>(
                  value: campana.id,
                  child: Text(campana.nombre, overflow: TextOverflow.ellipsis),
                ),
              )
              .toList(growable: false),
          onChanged: (value) => setState(() => _campanaId = value),
          validator: (value) =>
              value == null ? 'Selecciona una campaña.' : null,
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: _productorId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Productor *'),
          items: widget.productores
              .map(
                (productor) => DropdownMenuItem<String>(
                  value: productor.id,
                  child: Text(
                    productor.nombre,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: (value) => setState(() => _productorId = value),
          validator: (value) =>
              value == null ? 'Selecciona un productor.' : null,
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _nombreLoteController,
          decoration: const InputDecoration(
            labelText: 'Nombre del lote *',
            hintText: 'Ej. Principal, Potrero Norte',
          ),
          maxLength: 100,
          textCapitalization: TextCapitalization.words,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) {
              return 'Ingresa el nombre del lote.';
            }
            if (trimmed.length > 100) {
              return 'Máximo 100 caracteres.';
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _hectareasController,
          decoration: const InputDecoration(
            labelText: 'Hectáreas *',
            hintText: 'Ej. 44.50',
            suffixText: 'ha',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (value) {
            final parsed = ScaledDecimal.tryParseHectares(value ?? '');
            if (parsed == null || parsed <= 0) {
              return 'Ingresa un área válida > 0 (hasta 2 decimales).';
            }
            return null;
          },
        ),
      ],
    );
  }
}
