import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/aplicaciones/presentation/application_form_sheet.dart';
import '../../features/apuntes/presentation/field_notes_inbox_page.dart';
import '../../features/apuntes/presentation/quick_note_sheet.dart';
import '../../features/compras/presentation/purchase_form_sheet.dart';
import '../../features/ocr/data/scan_queue_repository.dart';
import '../../features/ocr/presentation/incoming_share_sheet.dart';
import '../../features/ocr/presentation/quick_expense_scan_flow.dart';
import '../../features/ocr/presentation/scan_queue_sheet.dart';
import '../../features/sincronizacion/presentation/sync_status_banner.dart';
import '../database/database_provider.dart';
import '../platform/field_platform_bridge.dart';

/// Persistent Material 3 bottom-navigation shell for the 5 primary sections.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  StreamSubscription<List<String>>? _sharedImagesSub;
  StreamSubscription<String>? _shortcutSub;
  final List<Future<void> Function()> _pendingPlatformEvents = [];
  bool _handlingPlatformEvent = false;

  @override
  void initState() {
    super.initState();
    final bridge = ref.read(fieldPlatformBridgeProvider);
    _sharedImagesSub = bridge.onSharedImages.listen((paths) {
      _enqueuePlatformEvent(() => _handleSharedImages(paths));
    });
    _shortcutSub = bridge.onShortcutAction.listen((action) {
      _enqueuePlatformEvent(() => _handleShortcut(action));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _enqueuePlatformEvent(() async {
        final initialImages = await bridge.consumeInitialSharedImages();
        if (initialImages.isNotEmpty && mounted) {
          await _handleSharedImages(initialImages);
        }
        final initialShortcut = await bridge.consumeInitialShortcutAction();
        if (initialShortcut != null && initialShortcut.isNotEmpty && mounted) {
          await _handleShortcut(initialShortcut);
        }
      });
    });
  }

  @override
  void dispose() {
    unawaited(_sharedImagesSub?.cancel());
    unawaited(_shortcutSub?.cancel());
    super.dispose();
  }

  void _enqueuePlatformEvent(Future<void> Function() task) {
    _pendingPlatformEvents.add(task);
    unawaited(_drainPlatformEvents());
  }

  Future<void> _drainPlatformEvents() async {
    if (_handlingPlatformEvent) return;
    _handlingPlatformEvent = true;
    try {
      while (mounted && _pendingPlatformEvents.isNotEmpty) {
        final next = _pendingPlatformEvents.removeAt(0);
        await next();
      }
    } finally {
      _handlingPlatformEvent = false;
    }
  }

  Future<void> _handleSharedImages(List<String> paths) async {
    if (!mounted || paths.isEmpty) return;
    await showIncomingShareSheet(context, ref, filePaths: paths);
  }

  Future<void> _handleShortcut(String action) async {
    if (!mounted) return;
    final campaign = await resolveOpenCampaign(ref);
    if (!mounted) return;
    if (campaign == null) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Crea o activa una campaña abierta para usar este acceso directo.',
            ),
          ),
        );
      return;
    }

    switch (action.trim()) {
      case 'scan_purchase':
        await showScanQueueSheet(
          context,
          campaignId: campaign.id,
          kind: 'purchase',
          onReview: (reviewCtx, review) => showPurchaseFormSheet(
            reviewCtx,
            campaign: campaign,
            scanReview: review,
          ),
        );
        break;
      case 'quick_note':
        await showQuickNoteSheet(context, campaignId: campaign.id);
        break;
      case 'new_application':
        await showApplicationForm(context, campaign.id);
        break;
      case 'open_ocr_review':
        await _openOcrReview(campaign.id);
        break;
      case 'open_voice_inbox':
        await showFieldNotesInboxSheet(context, campaignId: campaign.id);
        break;
    }
  }

  Future<void> _openOcrReview(String campaignId) async {
    final db = ref.read(appDatabaseProvider);
    final reviewJobs = await (db.select(db.scanJobs)
          ..where((row) => row.campaignId.equals(campaignId)))
        .get();
    final kinds = reviewJobs
        .where((j) => j.state == ScanJobStates.review)
        .map((j) => j.kind)
        .toSet();
    if (!mounted) return;
    final encoded = Uri.encodeQueryComponent(campaignId);
    final token = DateTime.now().microsecondsSinceEpoch;
    if (kinds.length == 1 && kinds.contains('grain')) {
      context.go('/inicio/ventas?campanaId=$encoded&openScans=$token');
      return;
    }
    if (kinds.length == 1 && kinds.contains('quick_expense')) {
      await showQuickExpenseScanQueue(context, campaignId: campaignId);
      return;
    }
    context.go('/compras?campanaId=$encoded&openScans=$token');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const SyncStatusBanner(onlyAlerts: true),
            Expanded(child: widget.navigationShell),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          ),
        ),
        child: NavigationBar(
          selectedIndex: widget.navigationShell.currentIndex,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
          onDestinationSelected: (index) {
            widget.navigationShell.goBranch(
              index,
              initialLocation: index == widget.navigationShell.currentIndex,
            );
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Inicio',
              tooltip: 'Inicio',
            ),
            NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long),
              label: 'Compras',
              tooltip: 'Compras',
            ),
            NavigationDestination(
              icon: Icon(Icons.agriculture_outlined),
              selectedIcon: Icon(Icons.agriculture),
              label: 'Aplicaciones',
              tooltip: 'Aplicaciones',
            ),
            NavigationDestination(
              icon: Icon(Icons.warehouse_outlined),
              selectedIcon: Icon(Icons.warehouse),
              label: 'Bodega',
              tooltip: 'Bodega',
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: 'Productores',
              tooltip: 'Productores',
            ),
          ],
        ),
      ),
    );
  }
}
