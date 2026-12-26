import 'package:flutter/material.dart';

import '../../features/aplicaciones/data/aplicacion_clone_service.dart';
import '../../features/inventario/domain/stock_allocation_plan.dart';

/// Maps SQLite/Drift, domain allocation, and input failures into clear,
/// jargon-free Spanish messages safe to display directly in the UI.
String mapDatabaseErrorMessage(Object error) {
  if (error is InsufficientStockException) {
    return 'Stock insuficiente en bodega para completar la operación.';
  }
  if (error is StockAllocationValidationException) {
    return _translateDomainValidationMessage(error.message);
  }
  if (error is ApplicationCloneValidationException) {
    return _translateDomainValidationMessage(error.message);
  }
  if (error is FormatException) {
    return 'Formato de dato inválido. Revisa los números o fechas ingresados.';
  }
  if (error is RangeError) {
    return 'Uno de los valores ingresados supera el límite permitido.';
  }

  final raw = error.toString();
  final lower = raw.toLowerCase();

  if (lower.contains('foreign key constraint failed')) {
    return 'No se puede completar la operación porque existen registros '
        'relacionados (lotes, compras o aplicaciones).';
  }
  if (lower.contains('unique constraint failed')) {
    if (lower.contains('campanas.nombre')) {
      return 'Ya existe una campaña con ese nombre.';
    }
    if (lower.contains('campana_lotes')) {
      return 'Ese productor ya tiene un lote con ese nombre en la campaña.';
    }
    if (lower.contains('productos.nombre_canonico')) {
      return 'Ya existe un producto con ese nombre canónico.';
    }
    if (lower.contains('producto_alias.alias')) {
      return 'Ese alias ya está registrado para un producto.';
    }
    return 'Ya existe un registro con los mismos datos únicos.';
  }
  if (lower.contains('closed campaign') || lower.contains('campaña cerrada')) {
    return 'La campaña está cerrada y no admite modificaciones.';
  }
  if (lower.contains('check constraint failed')) {
    return 'Uno o más valores no cumplen las reglas permitidas.';
  }

  return 'No se pudo completar la operación. Verifica los datos e intenta nuevamente.';
}

String _translateDomainValidationMessage(String message) {
  final trimmed = message.trim();
  final lower = trimmed.toLowerCase();

  if (lower.contains('closed campaign') ||
      lower.contains('campaign is closed') ||
      lower.contains('campaña cerrada')) {
    return 'La campaña está cerrada y no admite modificaciones.';
  }
  if (lower.contains('application not found')) {
    return 'No se encontró la aplicación seleccionada.';
  }
  if (lower.contains('campaign not found')) {
    return 'No se encontró la campaña seleccionada.';
  }
  if (lower.contains('product not found')) {
    return 'No se encontró el producto seleccionado.';
  }
  if (lower.contains('plot not found') ||
      lower.contains('target plot') && lower.contains('not found')) {
    return 'No se encontró el lote seleccionado.';
  }
  if (lower.contains('quantity must be')) {
    return 'La cantidad debe ser mayor que cero y estar dentro del rango permitido.';
  }
  if (lower.contains('area must be') || lower.contains('hectares must be')) {
    return 'Las hectáreas deben ser mayores que cero y estar dentro del rango permitido.';
  }
  if (lower.contains('at least one')) {
    return 'Debes incluir al menos un elemento válido para continuar.';
  }
  if (lower.contains('duplicate product')) {
    return 'No repitas el mismo producto dentro del mismo registro.';
  }
  if (lower.contains('invalid date') || lower.contains('iso date')) {
    return 'Indica una fecha válida.';
  }
  if (lower.contains('not enough') || lower.contains('insufficient stock')) {
    return 'Stock insuficiente en bodega para completar la operación.';
  }
  if (trimmed.isEmpty) {
    return 'No se pudo completar la operación. Verifica los datos e intenta nuevamente.';
  }
  // If already user-facing Spanish without technical prefixes, return as-is.
  if (!lower.contains('exception:') &&
      !lower.contains('stateerror:') &&
      !lower.contains('argumenterror:') &&
      !RegExp(r'\b(must be|not found|cannot |invalid |required)\b')
          .hasMatch(lower)) {
    return trimmed;
  }
  return 'No se pudo completar la operación. Verifica los datos e intenta nuevamente.';
}

/// Shows a floating error snackbar for database or validation failures.
void showErrorSnackBar(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Theme.of(context).colorScheme.error,
      ),
    );
}
