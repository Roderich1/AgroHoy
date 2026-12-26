import '../../../core/database/app_database.dart';

/// Allowed lifecycle states for agricultural campaigns matching `campanas.estado`.
abstract final class CampanaEstados {
  static const String planificada = 'PLANIFICADA';
  static const String activa = 'ACTIVA';
  static const String cerrada = 'CERRADA';

  static const List<String> values = <String>[planificada, activa, cerrada];

  static String label(String estado) {
    switch (estado) {
      case planificada:
        return 'Planificada';
      case activa:
        return 'Activa';
      case cerrada:
        return 'Cerrada';
      default:
        return estado;
    }
  }
}

/// Combined view model joining a campaign plot with its campaign and grower.
class PlotWithRelations {
  const PlotWithRelations({
    required this.lote,
    required this.campana,
    required this.productor,
  });

  final CampanaLote lote;
  final Campana campana;
  final Productor productor;
}
