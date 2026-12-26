import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import 'field_notes_providers.dart';

/// Opens the 5-second quick field note capture sheet for [campaignId].
Future<bool?> showQuickNoteSheet(
  BuildContext context, {
  required String campaignId,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => QuickNoteSheet(campaignId: campaignId),
  );
}

/// Minimal field-note capture form (note, optional amount, optional photo).
class QuickNoteSheet extends ConsumerStatefulWidget {
  const QuickNoteSheet({super.key, required this.campaignId});

  final String campaignId;

  @override
  ConsumerState<QuickNoteSheet> createState() => _QuickNoteSheetState();
}

class _QuickNoteSheetState extends ConsumerState<QuickNoteSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _dateController;
  final _noteController = TextEditingController();
  final _amountController = TextEditingController();
  final _picker = ImagePicker();

  String? _photoPath;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(
      text: FieldDateChips.formatIso(DateTime.now()),
    );
  }

  @override
  void dispose() {
    _dateController.dispose();
    _noteController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(source: source);
      if (picked == null || !mounted) return;
      final saved = await ref
          .read(fieldNotePhotoStoreProvider)
          .saveCompressed(picked.path);
      if (mounted) {
        setState(() => _photoPath = saved);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    int? estimatedCents;
    final rawAmount = _amountController.text.trim();
    if (rawAmount.isNotEmpty) {
      estimatedCents = ScaledDecimal.tryParseLocale(
        rawAmount,
        scale: ScaledDecimal.centsScale,
        minValue: 1,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      if (estimatedCents == null) {
        setState(
          () => _errorMessage = 'El monto estimado no es válido (mayor a 0).',
        );
        return;
      }
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(fieldNotesRepositoryProvider)
          .createNote(
            campaignId: widget.campaignId,
            date: _dateController.text.trim(),
            note: _noteController.text.trim(),
            estimatedAmountCents: estimatedCents,
            photoPath: _photoPath,
          );
      if (mounted) {
        triggerSuccessHaptic();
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
    return FormSheetScaffold(
      title: 'Apunte rápido (5 seg)',
      formKey: _formKey,
      saveLabel: 'Guardar apunte',
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        TextFormField(
          controller: _noteController,
          enabled: !_isSaving,
          autofocus: true,
          maxLength: 300,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: '¿Qué pasó?',
            hintText: 'Ej. Le pagué Bs 350 al chofer del flete...',
          ),
          validator: (value) => value == null || value.trim().isEmpty
              ? 'Escribe una nota corta.'
              : null,
        ),
        const SizedBox(height: 12),
        FieldDecimalInput(
          controller: _amountController,
          enabled: !_isSaving,
          showDecimalKey: true,
          decoration: const InputDecoration(
            labelText: 'Monto estimado en Bs (opcional)',
            prefixText: 'Bs ',
          ),
          validator: (value) {
            final text = value?.trim() ?? '';
            if (text.isEmpty) return null;
            final parsed = ScaledDecimal.tryParseLocale(
              text,
              scale: ScaledDecimal.centsScale,
              minValue: 1,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
            return parsed == null ? 'Monto inválido.' : null;
          },
        ),
        const SizedBox(height: 12),
        FieldDateChips(
          controller: _dateController,
          label: 'Fecha',
          enabled: !_isSaving,
          validator: (value) {
            final text = value?.trim() ?? '';
            if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
              return 'Usa el formato AAAA-MM-DD.';
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _isSaving
                  ? null
                  : () => _pickPhoto(ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(_photoPath == null ? 'Tomar foto' : 'Cambiar foto'),
            ),
            OutlinedButton.icon(
              onPressed: _isSaving
                  ? null
                  : () => _pickPhoto(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Galería'),
            ),
            if (_photoPath != null)
              TextButton.icon(
                onPressed: _isSaving
                    ? null
                    : () => setState(() => _photoPath = null),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Quitar foto'),
              ),
          ],
        ),
      ],
    );
  }
}
