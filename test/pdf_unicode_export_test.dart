import 'dart:convert';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/exportacion/data/pdf_export_service.dart';
import 'package:agrohoy/features/exportacion/domain/export_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pdf_text_extraction.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'settlement embeds regular and bold fonts without changing glyphs',
    () async {
      final bytes = await PdfExportService().buildProducerSettlementPdfBytes(
        const ProducerExportSnapshot(
          campaign: Campana(
            id: 'campaign',
            syncStatus: 'PENDING',
            nombre: 'Caña 2026 — producción ≥ 90 %',
            estado: 'ACTIVA',
            fechaInicio: '2026-05-01',
            createdAt: 0,
            updatedAt: 0,
          ),
          producer: Productor(
            id: 'producer',
            syncStatus: 'PENDING',
            nombre: 'Iñaki Áñez “Peña”',
            activo: 1,
            createdAt: 0,
            updatedAt: 0,
          ),
          plotNames: ['Río • Ñandú'],
          totalHectareasScale2: 4000,
          generatedDateIso: '2026-12-21',
          foliarLines: [
            ProducerExportLine(
              date: '2026-06-01',
              stageOrder: 1,
              stageName: 'Fumigación',
              plotName: 'Río • Ñandú',
              productName: 'Sulfato × 2',
              unit: 'kg',
              appliedQtyScale4: 220000,
              prepaidQtyScale4: 0,
              chargeableQtyScale4: 220000,
              effectiveUnitCostScale4: 60000,
              grossCents: 13200,
              netCents: 13200,
              lotBreakdownLabel: 'Precio € • ≤ 22 kg',
              isSeedTreatment: false,
            ),
          ],
          inoculantLines: [],
          noteAnnexLines: [],
          foliarGrossCents: 13200,
          foliarNetCents: 13200,
          inoculantGrossCents: 0,
          inoculantNetCents: 0,
          totalGrossCents: 13200,
          prepaidDiscountCents: 0,
          totalNetCents: 13200,
          netCostPerHaCents: 330,
        ),
        compress: false,
      );

      final pdf = latin1.decode(bytes);
      final embeddedFontIds = RegExp(r'/FontFile2\s+(\d+) 0 R\b')
          .allMatches(pdf)
          .map((match) => match[1])
          .toSet();
      expect(embeddedFontIds, hasLength(2));
      final text = readEmbeddedFontTextRuns(pdf).join(' ');
      for (final expected in [
        'LIQUIDACIÓN',
        'Página',
        'Caña 2026 — producción ≥ 90 %',
        'Iñaki Áñez “Peña”',
        'Río • Ñandú',
        'Fumigación',
        'Sulfato × 2',
        '€ • ≤ 22 kg',
        '132.00',
      ]) {
        expect(text, contains(expected));
      }
    },
  );
}
