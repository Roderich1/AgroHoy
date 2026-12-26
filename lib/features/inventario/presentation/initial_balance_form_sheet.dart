import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../../catalogo/domain/catalogo_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../../compras/presentation/product_picker_sheet.dart';
import 'bodega_providers.dart';

/// Opens the modal bottom sheet to record an initial warehouse stock balance.
Future<bool> showInitialBalanceFormSheet(
  BuildContext context, {
  required String campaignId,
  List<ProductoWithAliases> catalogItems = const <ProductoWithAliases>[],
  List<Productor> producers = const <Productor>[],
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => InitialBalanceFormSheet(
      campaignId: campaignId,
      catalogItems: catalogItems,
      producers: producers,
    ),
  );
  return result ?? false;
}

/// Modal form sheet wired to `InventarioRepository.createInitialBalance`.
class InitialBalanceFormSheet extends ConsumerStatefulWidget {
  const InitialBalanceFormSheet({
    super.key,
    required this.campaignId,
    this.catalogItems = const <ProductoWithAliases>[],
    this.producers = const <Productor>[],
  });

  final String campaignId;
  final List<ProductoWithAliases> catalogItems;
  final List<Productor> producers;

  @override
  ConsumerState<InitialBalanceFormSheet> createState() =>
      _InitialBalanceFormSheetState();
}

class _InitialBalanceFormSheetState
    extends ConsumerState<InitialBalanceFormSheet> {
  final _formKey = GlobalKey<FormState>();
  final _quantityController = TextEditingController();
  final _unitCostController = TextEditingController();
  late final TextEditingController _dateController;
  final _notesController = TextEditingController();

  Producto? _selectedProduct;
  String? _ownerProducerId;
  bool _isSaving = false;
  String? _errorMessage;

  List<Productor> get _activeProducers {
    final active = widget.producers
        .where((p) => p.activo == 1)
        .toList(growable: false);
    return active.isNotEmpty ? active : widget.producers;
  }

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(
      text: _formatIsoDate(DateTime.now()),
    );
    final activeItems = widget.catalogItems
        .where((item) => item.producto.activo == 1)
        .toList(growable: false);
    if (activeItems.isNotEmpty) {
      _selectedProduct = activeItems.first.producto;
    } else if (widget.catalogItems.isNotEmpty) {
      _selectedProduct = widget.catalogItems.first.producto;
    }
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _unitCostController.dispose();
    _dateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  static String _formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _pickProduct() async {
    final picked = await showProductPickerSheet(
      context,
      selectedProductId: _selectedProduct?.id,
      campaignId: widget.campaignId,
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedProduct = picked;
        _errorMessage = null;
      });
    }
  }

  int? _parseQuantity(String? value) {
    return ScaledDecimal.tryParseLocale(
      value ?? '',
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  int? _parseUnitCost(String? value) {
    return ScaledDecimal.tryParseLocale(
      value ?? '',
      scale: ScaledDecimal.priceScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxPriceScale4,
    );
  }

  String? _validateIsoDate(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'Ingresa la fecha (AAAA-MM-DD).';
    }
    try {
      normalizeCanonicalIsoDate(trimmed);
      return null;
    } on ArgumentError {
      return 'Usa una fecha válida en formato AAAA-MM-DD.';
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final productId = _selectedProduct?.id;
    if (productId == null) {
      setState(() {
        _errorMessage = 'Selecciona un producto del catálogo.';
      });
      return;
    }
    final quantityScale4 = _parseQuantity(_quantityController.text);
    if (quantityScale4 == null) {
      setState(() {
        _errorMessage =
            'Ingresa una cantidad válida mayor a 0 (máx. 4 decimales).';
      });
      return;
    }
    final unitCostScale4 = _parseUnitCost(_unitCostController.text);
    if (unitCostScale4 == null) {
      setState(() {
        _errorMessage =
            'Ingresa un costo unitario válido >= 0 (máx. 4 decimales).';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final normalizedDate = normalizeCanonicalIsoDate(_dateController.text);
      await ref
          .read(inventarioRepositoryProvider)
          .createInitialBalance(
            campaignId: widget.campaignId,
            productId: productId,
            quantity: quantityScale4,
            unitCost: unitCostScale4,
            date: normalizedDate,
            ownerProducerId: _ownerProducerId,
            notes: _notesController.text,
          );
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
    final producers = _activeProducers;
    final selectedProduct = _selectedProduct;

    return FormSheetScaffold(
      title: 'Saldo inicial',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        Text(
          'Producto *',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          onPressed: _isSaving ? null : _pickProduct,
          icon: const Icon(Icons.search),
          label: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              selectedProduct == null
                  ? 'Buscar producto (nombre o alias) *'
                  : '${selectedProduct.nombreCanonico} (${selectedProduct.unidad})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String?>(
          key: ValueKey<String?>('owner:$_ownerProducerId'),
          initialValue: _ownerProducerId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Propietario (opcional)',
          ),
          items: [
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('Bodega común (sin propietario)'),
            ),
            ...producers.map(
              (producer) => DropdownMenuItem<String?>(
                value: producer.id,
                child: Text(producer.nombre, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
          onChanged: (value) => setState(() => _ownerProducerId = value),
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _quantityController,
          decoration: InputDecoration(
            labelText: 'Cantidad *',
            hintText: 'Ej. 25.5000',
            suffixText: selectedProduct?.unidad,
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (value) {
            if ((value?.trim() ?? '').isEmpty) {
              return 'Ingresa la cantidad inicial.';
            }
            if (_parseQuantity(value) == null) {
              return 'Cantidad inválida (> 0, máx. 4 decimales).';
            }
            return null;
          },
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _unitCostController,
          decoration: const InputDecoration(
            labelText: 'Costo unitario (Bs) *',
            hintText: 'Ej. 85.0000',
            prefixText: 'Bs ',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (value) {
            if ((value?.trim() ?? '').isEmpty) {
              return 'Ingresa el costo unitario.';
            }
            if (_parseUnitCost(value) == null) {
              return 'Costo inválido (>= 0, máx. 4 decimales).';
            }
            return null;
          },
        ),
        const SizedBox(height: 16),
        FieldDateChips(
          controller: _dateController,
          label: 'Fecha de ingreso *',
          enabled: !_isSaving,
          validator: _validateIsoDate,
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _notesController,
          decoration: const InputDecoration(
            labelText: 'Observaciones (opcional)',
            hintText: 'Ej. Sobrante de campaña anterior',
          ),
          maxLines: 2,
        ),
      ],
    );
  }
}
