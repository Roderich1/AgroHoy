import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/platform/field_platform_bridge.dart';
import '../../../core/widgets/confirm_delete_dialog.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import 'compras_providers.dart';

/// Opens a modal bottom sheet to list, create, update, and delete suppliers.
Future<void> showSupplierManagementSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const SupplierManagementSheet(),
  );
}

/// Opens a modal bottom sheet to create or edit a single supplier.
/// Returns the created/updated supplier ID, or `null` if cancelled.
Future<String?> showSupplierFormSheet(
  BuildContext context, {
  Proveedor? existing,
}) async {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _SupplierFormSheet(existing: existing),
  );
}

class SupplierManagementSheet extends ConsumerWidget {
  const SupplierManagementSheet({super.key});

  Future<void> _deleteSupplier(
    BuildContext context,
    WidgetRef ref,
    Proveedor supplier,
  ) async {
    final confirmed = await showConfirmDeleteDialog(
      context,
      title: 'Eliminar proveedor',
      message: '¿Seguro que deseas eliminar a "${supplier.nombre}"?',
    );
    if (!confirmed || !context.mounted) {
      return;
    }

    try {
      await ref.read(comprasRepositoryProvider).deleteSupplier(supplier.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('Proveedor eliminado.')));
      }
    } catch (error) {
      if (context.mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final suppliersAsync = ref.watch(suppliersStreamProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Proveedores',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: () => showSupplierFormSheet(context),
                    icon: const Icon(Icons.add),
                    label: const Text('Nuevo proveedor'),
                  ),
                  IconButton(
                    tooltip: 'Cerrar',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: suppliersAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (error, _) => Padding(
                  padding: const EdgeInsets.all(20),
                  child: EmptyStateView(
                    icon: Icons.error_outline,
                    title: 'Error al cargar proveedores',
                    message: mapDatabaseErrorMessage(error),
                  ),
                ),
                data: (suppliers) {
                  if (suppliers.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(20),
                      child: EmptyStateView(
                        icon: Icons.storefront_outlined,
                        title: 'Sin proveedores',
                        message:
                            'Registra los comercios o casas agrícolas donde se '
                            'emiten notas de compra.',
                        action: FilledButton.icon(
                          onPressed: () => showSupplierFormSheet(context),
                          icon: const Icon(Icons.add),
                          label: const Text('Nuevo proveedor'),
                        ),
                      ),
                    );
                  }

                  return ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    itemCount: suppliers.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final supplier = suppliers[index];
                      final phone = supplier.telefono?.trim() ?? '';
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ListTile(
                              onTap: () => showSupplierFormSheet(
                                context,
                                existing: supplier,
                              ),
                              leading: CircleAvatar(
                                backgroundColor: colorScheme.secondaryContainer,
                                foregroundColor:
                                    colorScheme.onSecondaryContainer,
                                child: const Icon(Icons.storefront_outlined),
                              ),
                              title: Text(
                                supplier.nombre,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: phone.isNotEmpty
                                  ? Text('Tel: $phone')
                                  : const Text('Sin teléfono'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Editar proveedor',
                                    constraints: const BoxConstraints(
                                      minWidth: 48,
                                      minHeight: 48,
                                    ),
                                    onPressed: () => showSupplierFormSheet(
                                      context,
                                      existing: supplier,
                                    ),
                                    icon: const Icon(Icons.edit_outlined),
                                  ),
                                  IconButton(
                                    tooltip: 'Eliminar proveedor',
                                    constraints: const BoxConstraints(
                                      minWidth: 48,
                                      minHeight: 48,
                                    ),
                                    onPressed: () =>
                                        _deleteSupplier(context, ref, supplier),
                                    icon: Icon(
                                      Icons.delete_outline,
                                      color: colorScheme.error,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (phone.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  0,
                                  14,
                                  10,
                                ),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: () async {
                                        final ok = await ref
                                            .read(fieldPlatformBridgeProvider)
                                            .dialPhone(phone);
                                        if (!ok && context.mounted) {
                                          ScaffoldMessenger.of(context)
                                            ..hideCurrentSnackBar()
                                            ..showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'No se pudo abrir la aplicación en este teléfono.',
                                                ),
                                              ),
                                            );
                                        }
                                      },
                                      icon: const Icon(
                                        Icons.phone_outlined,
                                        size: 18,
                                      ),
                                      label: const Text('Llamar'),
                                    ),
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: () async {
                                        final ok = await ref
                                            .read(fieldPlatformBridgeProvider)
                                            .openWhatsApp(phone);
                                        if (!ok && context.mounted) {
                                          ScaffoldMessenger.of(context)
                                            ..hideCurrentSnackBar()
                                            ..showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'No se pudo abrir la aplicación en este teléfono.',
                                                ),
                                              ),
                                            );
                                        }
                                      },
                                      icon: const Icon(
                                        Icons.chat_outlined,
                                        size: 18,
                                      ),
                                      label: const Text('Abrir WhatsApp'),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SupplierFormSheet extends ConsumerStatefulWidget {
  const _SupplierFormSheet({this.existing});

  final Proveedor? existing;

  @override
  ConsumerState<_SupplierFormSheet> createState() => _SupplierFormSheetState();
}

class _SupplierFormSheetState extends ConsumerState<_SupplierFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.existing?.nombre ?? '',
    );
    _phoneController = TextEditingController(
      text: widget.existing?.telefono ?? '',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final repo = ref.read(comprasRepositoryProvider);
      final existing = widget.existing;
      final String supplierId;
      if (existing == null) {
        supplierId = await repo.createSupplier(
          name: _nameController.text,
          phone: _phoneController.text,
        );
      } else {
        await repo.updateSupplier(
          existing.id,
          name: _nameController.text,
          phone: _phoneController.text,
        );
        supplierId = existing.id;
      }
      if (mounted) {
        Navigator.of(context).pop(supplierId);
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
      title: isEditing ? 'Editar proveedor' : 'Nuevo proveedor',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        TextFormField(
          controller: _nameController,
          decoration: const InputDecoration(
            labelText: 'Nombre del proveedor *',
            hintText: 'Ej. Agropecuaria Salinas',
          ),
          maxLength: 150,
          textCapitalization: TextCapitalization.words,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) {
              return 'Ingresa el nombre del proveedor.';
            }
            if (trimmed.length > 150) {
              return 'Máximo 150 caracteres.';
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _phoneController,
          decoration: const InputDecoration(
            labelText: 'Teléfono',
            hintText: 'Opcional',
          ),
          keyboardType: TextInputType.phone,
          maxLength: 40,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.length > 40) {
              return 'Máximo 40 caracteres.';
            }
            return null;
          },
        ),
      ],
    );
  }
}
