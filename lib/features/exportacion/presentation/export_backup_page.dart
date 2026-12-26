import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../costos_operativos/data/operating_costs_repository.dart';
import '../../ventas/data/ventas_repository.dart';
import '../data/integral_report_builder.dart';
import '../domain/export_models.dart';
import 'exportacion_providers.dart';

/// Export center for producer Excel/PDF settlements, campaign-wide Excel
/// workbooks, and integrity-checked local `.zip` SQLite + photos backups.
class ExportBackupPage extends ConsumerStatefulWidget {
  const ExportBackupPage({super.key, this.initialCampaignId});

  final String? initialCampaignId;

  @override
  ConsumerState<ExportBackupPage> createState() => _ExportBackupPageState();
}

class _ExportBackupPageState extends ConsumerState<ExportBackupPage> {
  String? _pendingInitialCampaignId;
  String? _selectedProducerId;
  bool _isBusy = false;
  String? _statusMessage;
  bool _statusIsError = false;
  String? _lastExportedPath;
  String? _lastExportedSubject;
  List<File> _localBackups = const <File>[];

  void _scheduleSyncInitialCampaign(String? campaignId) {
    final trimmed = campaignId?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    _pendingInitialCampaignId = trimmed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingInitialCampaignId != trimmed) return;
      if (ref.read(selectedCampaignIdProvider) != trimmed) {
        ref.read(selectedCampaignIdProvider.notifier).select(trimmed);
      }
      _pendingInitialCampaignId = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _scheduleSyncInitialCampaign(widget.initialCampaignId);
    _refreshBackups();
  }

  @override
  void didUpdateWidget(covariant ExportBackupPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCampaignId != null &&
        widget.initialCampaignId != oldWidget.initialCampaignId) {
      _scheduleSyncInitialCampaign(widget.initialCampaignId);
    }
  }

  Future<void> _refreshBackups() async {
    try {
      final backups = await ref
          .read(localBackupServiceProvider)
          .listLocalBackups();
      if (mounted) {
        setState(() => _localBackups = backups);
      }
    } catch (_) {
      // Ignore directory listing issues until user creates a backup.
    }
  }

  List<Campana> _sortCampaigns(List<Campana> campaigns) {
    final sorted = campaigns.toList(growable: true);
    int priority(String estado) {
      switch (estado) {
        case CampanaEstados.activa:
          return 0;
        case CampanaEstados.planificada:
          return 1;
        case CampanaEstados.cerrada:
          return 2;
        default:
          return 3;
      }
    }

    sorted.sort((a, b) {
      final prioCmp = priority(a.estado).compareTo(priority(b.estado));
      if (prioCmp != 0) {
        return prioCmp;
      }
      final dateCmp = b.fechaInicio.compareTo(a.fechaInicio);
      if (dateCmp != 0) {
        return dateCmp;
      }
      return a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
    });
    return List<Campana>.unmodifiable(sorted);
  }

  List<Productor> _campaignProducers(
    String campaignId,
    List<PlotWithRelations> allPlots,
    List<Productor> allProducers,
  ) {
    final map = <String, Productor>{};
    for (final plot in allPlots) {
      if (plot.lote.campanaId == campaignId) {
        map[plot.productor.id] = plot.productor;
      }
    }
    if (map.isEmpty) {
      for (final p in allProducers) {
        map[p.id] = p;
      }
    }
    final list = map.values.toList(growable: true)
      ..sort((a, b) => a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase()));
    return List<Productor>.unmodifiable(list);
  }

  String? _resolveProducerId(List<Productor> producers) {
    if (producers.isEmpty) {
      return null;
    }
    final selected = _selectedProducerId;
    if (selected != null && producers.any((p) => p.id == selected)) {
      return selected;
    }
    return producers.first.id;
  }

  Future<void> _exportProducerExcel(
    Campana campaign,
    Productor producer,
  ) async {
    await _runBusy(() async {
      final snapshot = await ref
          .read(exportDataRepositoryProvider)
          .loadProducerSnapshot(
            campaignId: campaign.id,
            producerId: producer.id,
          );
      final file = await ref
          .read(excelExportServiceProvider)
          .exportProducerWorkbookFile(snapshot);
      _setSuccess(
        'Excel de ${producer.nombre} generado: ${_baseName(file.path)}',
        filePath: file.path,
        subject: 'Liquidación ${producer.nombre} - ${campaign.nombre}',
      );
    });
  }

  Future<void> _exportProducerPdf(
    Campana campaign,
    Productor producer,
  ) async {
    await _runBusy(() async {
      final snapshot = await ref
          .read(exportDataRepositoryProvider)
          .loadProducerSnapshot(
            campaignId: campaign.id,
            producerId: producer.id,
          );
      final file = await ref
          .read(pdfExportServiceProvider)
          .exportProducerSettlementPdfFile(snapshot);
      _setSuccess(
        'PDF de ${producer.nombre} generado: ${_baseName(file.path)}',
        filePath: file.path,
        subject: 'Comprobante ${producer.nombre} - ${campaign.nombre}',
      );
    });
  }

  Future<void> _exportCampaignExcel(Campana campaign) async {
    await _runBusy(() async {
      final snapshot = await ref
          .read(exportDataRepositoryProvider)
          .loadCampaignSnapshot(campaignId: campaign.id);
      final file = await ref
          .read(excelExportServiceProvider)
          .exportCampaignWorkbookFile(snapshot);
      _setSuccess(
        'Libro general de ${campaign.nombre} generado: ${_baseName(file.path)}',
        filePath: file.path,
        subject: 'Libro de campaña - ${campaign.nombre}',
      );
    });
  }

  Future<void> _exportProducerIntegral(
    Campana campaign,
    Productor producer, {
    required bool asPdf,
  }) async {
    await _runBusy(() async {
      final db = ref.read(appDatabaseProvider);
      final profitability = await VentasRepository(
        db,
      ).getCampaignProfitability(campaign.id);
      final row = profitability.rows.firstWhere(
        (r) => r.producerId == producer.id,
        orElse: () => throw StateError(
          'No se encontraron datos de rentabilidad para ${producer.nombre}.',
        ),
      );
      final operatingEntries = await OperatingCostsRepository(
        db,
      ).watchEntries(campaign.id).first;
      final cashSnapshot = await CashLedgerRepository(db).getSnapshot(
        campaign.id,
      );
      CashPartnerBalance? partnerBalance;
      for (final partner in cashSnapshot.partnerBalances) {
        if (partner.producerId == producer.id) {
          partnerBalance = partner;
          break;
        }
      }
      final report = buildProducerIntegralSettlement(
        campaignName: campaign.nombre,
        producerName: producer.nombre,
        producerId: producer.id,
        profitability: row,
        operatingEntries: operatingEntries,
        partnerBalance: partnerBalance,
      );
      final exporter = ref.read(integralReportExportServiceProvider);
      final file = asPdf
          ? await exporter.writePdf(report)
          : await exporter.writeExcel(report);
      final formatLabel = asPdf ? 'PDF' : 'Excel';
      _setSuccess(
        'Liquidación integral $formatLabel de ${producer.nombre} generada: ${_baseName(file.path)}',
        filePath: file.path,
        subject: 'Liquidación integral ${producer.nombre} - ${campaign.nombre}',
      );
    });
  }

  Future<void> _exportCashClosing(
    Campana campaign, {
    required bool asPdf,
  }) async {
    await _runBusy(() async {
      final db = ref.read(appDatabaseProvider);
      final snapshot = await CashLedgerRepository(db).getSnapshot(campaign.id);
      final report = buildCommonCashClosingReport(snapshot: snapshot);
      final exporter = ref.read(integralReportExportServiceProvider);
      final file = asPdf
          ? await exporter.writePdf(report)
          : await exporter.writeExcel(report);
      final formatLabel = asPdf ? 'PDF' : 'Excel';
      _setSuccess(
        'Cierre de caja $formatLabel de ${campaign.nombre} generado: ${_baseName(file.path)}',
        filePath: file.path,
        subject: 'Cierre de caja común - ${campaign.nombre}',
      );
    });
  }

  Future<void> _createBackup() async {
    await _runBusy(() async {
      final db = ref.read(appDatabaseProvider);
      final result = await ref
          .read(localBackupServiceProvider)
          .createBackupZip(db: db);
      await _refreshBackups();
      _setSuccess(
        'Respaldo creado (${_baseName(result.zipPath)}, ${result.photoCount} fotos).',
        filePath: result.zipPath,
        subject: 'Respaldo AgroHoy v${result.schemaVersion}',
      );
    });
  }

  Future<void> _validateBackup(File zipFile) async {
    await _runBusy(() async {
      final validation = await ref
          .read(localBackupServiceProvider)
          .validateBackupZip(zipFile);
      if (!validation.isValid) {
        throw BackupValidationException(
          validation.errorMessage ?? 'El respaldo no superó la validación.',
        );
      }
      _setSuccess(
        'Respaldo válido: esquema v${validation.schemaVersion}, '
        'integridad ${validation.integrityStatus}, ${validation.photoCount} foto(s).',
      );
    });
  }

  Future<void> _restoreBackup(File zipFile) async {
    final confirmed = await _confirmRestoreDialog(
      fileName: _baseName(zipFile.path),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    await _runBusy(() async {
      final activeDb = ref.read(appDatabaseProvider);
      final result = await ref
          .read(localBackupServiceProvider)
          .restoreFromBackupZip(
            zipFile: zipFile,
            closeActiveDatabase: () => activeDb.close(),
            onRestored: () async {
              ref.invalidate(appDatabaseProvider);
            },
          );
      await _refreshBackups();
      _setSuccess(
        'Respaldo restaurado (esquema v${result.schemaVersion}, '
        '${result.restoredPhotoCount} foto(s)).',
      );
    });
  }

  Future<void> _importExternalBackup() async {
    if (_isBusy) {
      return;
    }

    String? pickedPath;
    try {
      pickedPath = await ref
          .read(backupFilePickerServiceProvider)
          .pickBackupZipPath();
    } catch (error) {
      if (!mounted) {
        return;
      }
      final message = error is BackupValidationException
          ? error.message
          : 'No se pudo abrir el selector de archivos. Intenta nuevamente.';
      _setError(message);
      return;
    }

    if (pickedPath == null || !mounted) {
      if (mounted) {
        _showSnackBar('Selección cancelada. No se modificó la base local.');
      }
      return;
    }

    final externalFile = File(pickedPath);
    BackupValidationResult? validation;
    await _runBusy(() async {
      final check = await ref
          .read(localBackupServiceProvider)
          .validateBackupZip(externalFile);
      if (!check.isValid) {
        throw BackupValidationException(
          check.errorMessage ??
              'El archivo seleccionado no es un respaldo válido de AgroHoy.',
        );
      }
      validation = check;
    });

    if (validation == null || !mounted) {
      return;
    }

    final confirmed = await _confirmRestoreDialog(
      fileName: _baseName(externalFile.path),
      validation: validation,
    );
    if (confirmed != true || !mounted) {
      _showSnackBar('Restauración cancelada. Tus datos actuales siguen intactos.');
      return;
    }

    await _runBusy(() async {
      final activeDb = ref.read(appDatabaseProvider);
      final result = await ref
          .read(localBackupServiceProvider)
          .restoreFromBackupZip(
            zipFile: externalFile,
            closeActiveDatabase: () => activeDb.close(),
            onRestored: () async {
              ref.invalidate(appDatabaseProvider);
            },
          );
      await _refreshBackups();
      _setSuccess(
        'Respaldo externo restaurado (${_baseName(externalFile.path)}, '
        'esquema v${result.schemaVersion}, ${result.restoredPhotoCount} foto(s)).',
      );
    });
  }

  Future<bool?> _confirmRestoreDialog({
    required String fileName,
    BackupValidationResult? validation,
  }) {
    final details = validation == null
        ? 'Se validará la integridad de "$fileName"'
        : 'Archivo "$fileName" verificado (esquema v${validation.schemaVersion}, '
              'integridad ${validation.integrityStatus}, '
              '${validation.photoCount} foto(s)). Se';
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restaurar respaldo local'),
        content: Text(
          '$details reemplazará la base local actual y las fotos de comprobantes. '
          'Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              validation == null ? 'Validar y restaurar' : 'Restaurar ahora',
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _shareFile(String path, {String? subject}) async {
    await _runBusy(() async {
      await ref
          .read(fileShareServiceProvider)
          .shareFile(path, subject: subject);
      if (mounted) {
        _showSnackBar('Archivo listo para compartir (${_baseName(path)}).');
      }
    });
  }

  Future<void> _runBusy(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        final message = error is BackupValidationException
            ? error.message
            : mapDatabaseErrorMessage(error);
        _setError(message);
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  void _setError(String message) {
    if (!mounted) {
      return;
    }
    setState(() {
      _statusIsError = true;
      _statusMessage = message;
    });
    _showSnackBar(message, isError: true);
  }

  void _setSuccess(String message, {String? filePath, String? subject}) {
    if (!mounted) {
      return;
    }
    setState(() {
      _statusIsError = false;
      _statusMessage = message;
      if (filePath != null) {
        _lastExportedPath = filePath;
        _lastExportedSubject = subject;
      }
    });
    _showSnackBar(message);
  }

  void _showSnackBar(String message, {bool isError = false}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    final colorScheme = Theme.of(context).colorScheme;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isError ? colorScheme.error : null,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final campanasAsync = ref.watch(campanasStreamProvider(''));
    final plotsAsync = ref.watch(lotesStreamProvider(''));
    final producersAsync = ref.watch(productoresStreamProvider(''));

    final orderedCampaigns = _sortCampaigns(
      campanasAsync.value ?? const <Campana>[],
    );
    final globalCampaignId = ref.watch(selectedCampaignIdProvider);
    final preferredId = _pendingInitialCampaignId ?? globalCampaignId;
    final selectedCampaign = resolveSelectedCampaign(
      orderedCampaigns,
      preferredId,
    );
    final campaignProducers = selectedCampaign == null
        ? const <Productor>[]
        : _campaignProducers(
            selectedCampaign.id,
            plotsAsync.value ?? const <PlotWithRelations>[],
            producersAsync.value ?? const <Productor>[],
          );
    final selectedProducerId = _resolveProducerId(campaignProducers);
    final selectedProducer = selectedProducerId == null
        ? null
        : campaignProducers.firstWhere((p) => p.id == selectedProducerId);

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: CampaignAppBarTitle(
          title: 'Exportar y respaldo',
          campaigns: orderedCampaigns,
          selectedCampaign: selectedCampaign,
          onSelected: (value) {
            _pendingInitialCampaignId = null;
            ref.read(selectedCampaignIdProvider.notifier).select(value);
            setState(() => _selectedProducerId = null);
          },
        ),
      ),
      body: Column(
        children: [
          if (_isBusy) const LinearProgressIndicator(minHeight: 3),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
          if (_statusMessage != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _statusIsError
                    ? colorScheme.errorContainer
                    : colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _statusMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: _statusIsError
                          ? colorScheme.onErrorContainer
                          : colorScheme.onPrimaryContainer,
                    ),
                  ),
                  if (!_statusIsError && _lastExportedPath != null) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _isBusy
                          ? null
                          : () => _shareFile(
                              _lastExportedPath!,
                              subject: _lastExportedSubject,
                            ),
                      icon: const Icon(Icons.share_outlined, size: 18),
                      label: const Text('Compartir último archivo'),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (selectedCampaign == null)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: EmptyStateView(
                  icon: Icons.agriculture_outlined,
                  title: 'Sin campañas registradas',
                  message:
                      'Crea una campaña para exportar liquidaciones en Excel o PDF.',
                ),
              ),
            )
          else ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SoftIconBox(
                          icon: Icons.person_outline,
                          color: colorScheme.primary,
                          size: 38,
                          iconSize: 19,
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: SectionHeader(
                            title: 'Liquidación por productor',
                            subtitle:
                                'Genera Excel con Planilla Detallada, Resumen y Anexo de Notas, o comprobante PDF listo para compartir.',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (campaignProducers.isEmpty)
                      Text(
                        'Sin productores registrados en esta campaña.',
                        style: theme.textTheme.bodySmall,
                      )
                    else ...[
                      DropdownButtonFormField<String>(
                        key: ValueKey<String?>(
                          'exp-prod-$selectedProducerId',
                        ),
                        initialValue: selectedProducerId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Productor',
                        ),
                        items: campaignProducers
                            .map(
                              (p) => DropdownMenuItem<String>(
                                value: p.id,
                                child: Text(
                                  p.nombre,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: (value) =>
                            setState(() => _selectedProducerId = value),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: _isBusy || selectedProducer == null
                                ? null
                                : () => _exportProducerExcel(
                                    selectedCampaign,
                                    selectedProducer,
                                  ),
                            icon: const Icon(Icons.table_chart_outlined),
                            label: const Text('Exportar Excel (.xlsx)'),
                          ),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: _isBusy || selectedProducer == null
                                ? null
                                : () => _exportProducerPdf(
                                    selectedCampaign,
                                    selectedProducer,
                                  ),
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('Exportar PDF (.pdf)'),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: _isBusy || selectedProducer == null
                                ? null
                                : () => _exportProducerIntegral(
                                    selectedCampaign,
                                    selectedProducer,
                                    asPdf: false,
                                  ),
                            icon: const Icon(Icons.summarize_outlined),
                            label: const Text('Integral Excel (.xlsx)'),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: _isBusy || selectedProducer == null
                                ? null
                                : () => _exportProducerIntegral(
                                    selectedCampaign,
                                    selectedProducer,
                                    asPdf: true,
                                  ),
                            icon: const Icon(Icons.description_outlined),
                            label: const Text('Integral PDF (.pdf)'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SoftIconBox(
                          icon: Icons.analytics_outlined,
                          color: colorScheme.tertiary,
                          size: 38,
                          iconSize: 19,
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: SectionHeader(
                            title: 'Libro general de campaña',
                            subtitle:
                                'Incluye hojas Cuadre Físico, Puente Financiero, Cuentas por Cobrar y Ventas de Soya y Márgenes.',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _isBusy
                              ? null
                              : () => _exportCampaignExcel(selectedCampaign),
                          icon: const Icon(Icons.analytics_outlined),
                          label: const Text('Exportar libro general (.xlsx)'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _isBusy
                              ? null
                              : () => _exportCashClosing(
                                  selectedCampaign,
                                  asPdf: false,
                                ),
                          icon: const Icon(Icons.account_balance_wallet_outlined),
                          label: const Text('Cierre de caja Excel (.xlsx)'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _isBusy
                              ? null
                              : () => _exportCashClosing(
                                  selectedCampaign,
                                  asPdf: true,
                                ),
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                          label: const Text('Cierre de caja PDF (.pdf)'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SoftIconBox(
                        icon: Icons.backup_outlined,
                        color: colorScheme.primary,
                        size: 38,
                        iconSize: 19,
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: SectionHeader(
                          title: 'Respaldo y restauración local (Offline)',
                          subtitle:
                              'Empaqueta la base SQLite y todas las fotos de boletas/notas en un archivo .zip verificado con PRAGMA integrity_check.',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _isBusy ? null : _createBackup,
                        icon: const Icon(Icons.backup_outlined),
                        label: const Text('Crear respaldo (.zip)'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _isBusy ? null : _importExternalBackup,
                        icon: const Icon(Icons.folder_open_outlined),
                        label: const Text('Importar respaldo (.zip)'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_localBackups.isEmpty)
                    Text(
                      'Aún no hay respaldos guardados en la carpeta local.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    )
                  else
                    for (final file in _localBackups) ...[
                      Divider(height: 20, color: colorScheme.outlineVariant),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _baseName(file.path),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: _isBusy
                                    ? null
                                    : () => _validateBackup(file),
                                child: const Text('Validar'),
                              ),
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: _isBusy
                                    ? null
                                    : () => _shareFile(
                                        file.path,
                                        subject: _baseName(file.path),
                                      ),
                                child: const Text('Compartir'),
                              ),
                              FilledButton.tonal(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: _isBusy
                                    ? null
                                    : () => _restoreBackup(file),
                                child: const Text('Restaurar'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  ],
),
    );
  }

  static String _baseName(String path) {
    final parts = path.split(RegExp(r'[/\\]'));
    return parts.isEmpty ? path : parts.last;
  }
}
