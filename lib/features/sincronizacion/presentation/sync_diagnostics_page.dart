import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../domain/sync_models.dart';
import 'cloud_sync_runtime.dart';

/// Cloud sync configuration, explicit campaign binding, and persisted conflict
/// diagnostics (`/inicio/sincronizacion`). All credentials live strictly in
/// memory during the session and are never persisted to disk or SQLite.
class SyncDiagnosticsPage extends ConsumerStatefulWidget {
  const SyncDiagnosticsPage({super.key});

  @override
  ConsumerState<SyncDiagnosticsPage> createState() =>
      _SyncDiagnosticsPageState();
}

class _SyncDiagnosticsPageState extends ConsumerState<SyncDiagnosticsPage> {
  String? _campaignToBind;

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(cloudSyncRuntimeProvider);
    final pending = ref.watch(scopedPendingCountProvider).value ?? 0;
    final bindings = ref.watch(syncScopeBindingsProvider).value ?? const [];
    final conflicts = ref.watch(syncConflictLogProvider).value ?? const [];
    final campaigns =
        ref.watch(campanasStreamProvider('')).value ?? const [];
    final theme = Theme.of(context);
    final semantic = context.semanticColors;

    final session = runtime.session;
    final activeScope = session?.scope;
    final activeBinding = activeScope == null
        ? null
        : bindings
              .where(
                (b) =>
                    b.organizationId == activeScope.organizationId &&
                    b.campaignId == activeScope.campaignId,
              )
              .firstOrNull;

    final statusMeta = _resolveStatus(runtime, pending, semantic);
    final selectedCampaignId =
        (_campaignToBind != null &&
            campaigns.any((c) => c.id == _campaignToBind))
        ? _campaignToBind
        : (activeScope?.campaignId ?? campaigns.firstOrNull?.id);

    return Scaffold(
      appBar: AppBar(title: const Text('Sincronización en nube')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SoftIconBox(
                    icon: statusMeta.icon,
                    color: statusMeta.fg,
                    size: 40,
                    iconSize: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            StatusBadge(
                              icon: statusMeta.icon,
                              label: statusMeta.label,
                              backgroundColor: statusMeta.bg,
                              foregroundColor: statusMeta.fg,
                            ),
                            if (activeBinding != null)
                              Text(
                                'Rev. ${activeBinding.lastRevision} · ${activeBinding.state}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          statusMeta.description,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (runtime.lastError != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            runtime.lastError!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: semantic.dangerFg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      SoftIconBox(
                        icon: Icons.cloud_outlined,
                        color: theme.colorScheme.primary,
                        size: 36,
                        iconSize: 18,
                        borderRadius: 10,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: SectionHeader(title: 'Sesión en la nube'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (session == null) ...[
                    Text(
                      'La app funciona 100% sin conexión. Configura una sesión '
                      'en memoria para sincronizar campañas autorizadas.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: () => _openSessionSheet(context),
                      icon: const Icon(Icons.cloud_outlined),
                      label: const Text('Configurar sincronización en nube'),
                    ),
                  ] else ...[
                    Text(
                      'Organización: ${session.organizationId}',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Rol: ${session.roleLabel} · Solo en memoria',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () => _openSessionSheet(context),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('Actualizar sesión'),
                        ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: semantic.dangerFg,
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () => ref
                              .read(cloudSyncRuntimeProvider.notifier)
                              .signOut(),
                          icon: const Icon(Icons.logout_outlined),
                          label: const Text('Cerrar sesión nube'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (session != null) ...[
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        SoftIconBox(
                          icon: Icons.link_outlined,
                          color: theme.colorScheme.tertiary,
                          size: 36,
                          iconSize: 18,
                          borderRadius: 10,
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: SectionHeader(title: 'Campaña vinculada'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (campaigns.isEmpty)
                      Text(
                        'No hay campañas locales para vincular todavía.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    else ...[
                      DropdownButtonFormField<String>(
                        key: ValueKey<String?>('sync-camp-$selectedCampaignId'),
                        initialValue: selectedCampaignId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Elegir campaña explícitamente',
                        ),
                        items: campaigns
                            .map(
                              (c) => DropdownMenuItem<String>(
                                value: c.id,
                                child: Text(
                                  '${c.nombre} (${CampanaEstados.label(c.estado)})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: (value) =>
                            setState(() => _campaignToBind = value),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: selectedCampaignId == null
                            ? null
                            : () => ref
                                  .read(cloudSyncRuntimeProvider.notifier)
                                  .bindCampaign(selectedCampaignId),
                        icon: const Icon(Icons.link_outlined),
                        label: const Text('Vincular campaña'),
                      ),
                    ],
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: (!runtime.hasBoundCampaign || runtime.isSyncing)
                          ? null
                          : () => ref
                                .read(cloudSyncRuntimeProvider.notifier)
                                .syncNow(),
                      icon: runtime.isSyncing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync),
                      label: Text(
                        runtime.isSyncing
                            ? 'Sincronizando…'
                            : 'Sincronizar ahora',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          SectionHeader(
            title: 'Conflictos registrados (${conflicts.length})',
          ),
          const SizedBox(height: 8),
          if (conflicts.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'No hay conflictos pendientes de revisión.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            for (final conflict in conflicts)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SoftIconBox(
                              icon: Icons.warning_amber_rounded,
                              color: semantic.warningFg,
                              size: 36,
                              iconSize: 18,
                              borderRadius: 10,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      StatusBadge(
                                        label: _conflictLabel(conflict.kind),
                                        backgroundColor: semantic.warningBg,
                                        foregroundColor: semantic.warningFg,
                                      ),
                                      Text(
                                        conflict.table,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _conflictExplanation(conflict),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'ID: ${conflict.recordId}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => ref
                                .read(syncScopeStoreProvider)
                                .resolveConflict(conflict.id),
                            icon: const Icon(Icons.check_outlined, size: 18),
                            label: const Text('Marcar como revisado'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  ({
    String label,
    String description,
    IconData icon,
    Color bg,
    Color fg,
  })
  _resolveStatus(
    CloudSyncRuntimeState runtime,
    int pending,
    AppSemanticColors semantic,
  ) {
    if (runtime.session == null) {
      return (
        label: 'Solo en este teléfono',
        description:
            'Todos tus registros se guardan localmente en SQLite sin intentar '
            'conexiones externas.',
        icon: Icons.smartphone_outlined,
        bg: semantic.neutralBg,
        fg: semantic.neutralFg,
      );
    }
    if (runtime.isSyncing) {
      return (
        label: 'Sincronizando…',
        description: 'Intercambiando revisiones y verificando adjuntos.',
        icon: Icons.sync,
        bg: Theme.of(context).colorScheme.primaryContainer,
        fg: Theme.of(context).colorScheme.onPrimaryContainer,
      );
    }
    if (runtime.lastError != null ||
        runtime.lastReport?.outcome == SyncOutcome.partialFailure) {
      return (
        label: 'Error de conexión/permiso',
        description: 'Tus datos locales siguen seguros en este teléfono.',
        icon: Icons.sync_problem_outlined,
        bg: semantic.dangerBg,
        fg: semantic.dangerFg,
      );
    }
    if (!runtime.hasBoundCampaign) {
      return (
        label: 'Sin campaña vinculada',
        description:
            'Elige y vincula explícitamente una campaña antes de sincronizar.',
        icon: Icons.link_off_outlined,
        bg: semantic.warningBg,
        fg: semantic.warningFg,
      );
    }
    if (pending > 0) {
      return (
        label: 'Conectado · $pending pendientes',
        description: 'Hay cambios locales listos para enviar al servidor.',
        icon: Icons.cloud_upload_outlined,
        bg: semantic.warningBg,
        fg: semantic.warningFg,
      );
    }
    return (
      label: 'Sincronizado',
      description: 'Esta campaña está al día con el alcance remoto.',
      icon: Icons.cloud_done_outlined,
      bg: semantic.successBg,
      fg: semantic.successFg,
    );
  }

  String _conflictLabel(String kind) => switch (kind) {
    'oversoldLot' => 'Stock excedido',
    'ledgerRecalculated' => 'Saldo recalculado',
    'remoteWins' => 'Cambio remoto',
    'deleteBlocked' => 'Borrado bloqueado',
    _ => kind,
  };

  String _conflictExplanation(dynamic conflict) {
    final detail = conflict.detail as String?;
    if (detail != null && detail.isNotEmpty) return detail;
    return switch (conflict.kind as String) {
      'oversoldLot' =>
        'Dos teléfonos consumieron más del stock inicial; se ajustó a cero para revisión.',
      'ledgerRecalculated' =>
        'El disponible del lote se recalculó a partir del Kardex inmutable.',
      'remoteWins' =>
        'El servidor contenía una revisión más reciente; revisa los datos actualizados.',
      'deleteBlocked' =>
        'La eliminación fue rechazada para proteger la integridad contable.',
      _ => 'Requiere revisión manual.',
    };
  }

  Future<void> _openSessionSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const _CloudSyncSessionSheet(),
    );
  }
}

class _CloudSyncSessionSheet extends ConsumerStatefulWidget {
  const _CloudSyncSessionSheet();

  @override
  ConsumerState<_CloudSyncSessionSheet> createState() =>
      _CloudSyncSessionSheetState();
}

class _CloudSyncSessionSheetState
    extends ConsumerState<_CloudSyncSessionSheet> {
  late final TextEditingController _originCtrl;
  late final TextEditingController _keyCtrl;
  late final TextEditingController _orgCtrl;
  late final TextEditingController _tokenCtrl;
  late String _role;
  String? _error;

  @override
  void initState() {
    super.initState();
    final current = ref.read(cloudSyncRuntimeProvider).session;
    _originCtrl = TextEditingController(
      text: current?.origin.toString() ?? kDefaultSupabaseOrigin,
    );
    _keyCtrl = TextEditingController(
      text: current?.publishableKey ?? kDefaultSupabasePublishableKey,
    );
    _orgCtrl = TextEditingController(text: current?.organizationId ?? '');
    _tokenCtrl = TextEditingController(text: current?.accessToken ?? '');
    _role = current?.roleLabel ?? 'operador';
  }

  @override
  void dispose() {
    _originCtrl.dispose();
    _keyCtrl.dispose();
    _orgCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Configurar sincronización en nube',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'El token se mantiene solo en memoria durante esta sesión y '
            'nunca se guarda en el teléfono.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _originCtrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Origen HTTPS de Supabase',
              hintText: 'https://proyecto.supabase.co',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _keyCtrl,
            decoration: const InputDecoration(
              labelText: 'Publishable Key',
              hintText: 'sb_publishable_...',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _orgCtrl,
            decoration: const InputDecoration(
              labelText: 'ID de organización (UUID)',
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _role,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Rol'),
            items: const [
              DropdownMenuItem(value: 'admin', child: Text('Admin')),
              DropdownMenuItem(value: 'operador', child: Text('Operador')),
              DropdownMenuItem(
                value: 'productor_lectura',
                child: Text(
                  'Productor (solo lectura)',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _role = value);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _tokenCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Token JWT de sesión',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.semanticColors.dangerFg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: () {
              final validation = validateCloudSyncSessionInput(
                origin: _originCtrl.text,
                publishableKey: _keyCtrl.text,
                accessToken: _tokenCtrl.text,
                organizationId: _orgCtrl.text,
              );
              if (validation != null) {
                setState(() => _error = validation);
                return;
              }
              final token = _tokenCtrl.text.trim();
              ref.read(cloudSyncRuntimeProvider.notifier).configureSession(
                CloudSyncSessionConfig(
                  origin: Uri.parse(_originCtrl.text.trim()),
                  publishableKey: _keyCtrl.text.trim(),
                  accessToken: token,
                  accountId: extractAccountIdFromJwt(token),
                  organizationId: _orgCtrl.text.trim().toLowerCase(),
                  roleLabel: _role,
                ),
              );
              Navigator.of(context).pop();
            },
            child: const Text('Guardar en memoria'),
          ),
        ],
      ),
    );
  }
}
