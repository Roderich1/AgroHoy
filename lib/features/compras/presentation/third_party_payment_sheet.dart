import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../../exportacion/presentation/exportacion_providers.dart';
import '../data/third_party_payments_repository.dart';
import '../domain/purchase_draft.dart';
import 'compras_providers.dart';

final thirdPartyPaymentsRepositoryProvider =
    Provider<ThirdPartyPaymentsRepository>((ref) {
      return ThirdPartyPaymentsRepository(ref.watch(appDatabaseProvider));
    });

final thirdPartyAccountsStreamProvider = StreamProvider.autoDispose
    .family<List<ThirdPartyAccount>, String>((ref, campaignId) {
      return ref
          .watch(thirdPartyPaymentsRepositoryProvider)
          .watchAccounts(campaignId);
    });

/// Maps third-party payment validation and database errors to neutral Spanish.
String mapThirdPartyPaymentErrorMessage(Object error) {
  if (error is StateError) {
    final msg = error.message.toLowerCase();
    if (msg.contains('closed campaign')) {
      return 'La campaña está cerrada y no permite registrar abonos.';
    }
    if (msg.contains('exceeds remaining') ||
        msg.contains('no remaining balance')) {
      return 'El abono supera el saldo pendiente por cobrar.';
    }
    if (msg.contains('not tercero_por_cobrar')) {
      return 'El ítem seleccionado no corresponde a Tercero por cobrar.';
    }
    if (msg.contains('not found')) {
      return 'No se encontró el ítem de compra seleccionado.';
    }
  }
  if (error is ArgumentError) {
    final name = error.name ?? '';
    if (name == 'date') {
      return 'Ingresa una fecha válida en formato AAAA-MM-DD.';
    }
    if (name == 'itemId') {
      return 'Selecciona un ítem de tercero válido.';
    }
  }
  if (error is RangeError) {
    final name = error.name ?? '';
    if (name == 'amountCents') {
      return 'Ingresa un monto en Bs mayor a 0 (máx. 2 decimales).';
    }
  }
  return mapDatabaseErrorMessage(error);
}

/// Opens a modal bottom sheet to record a partial or full BOB payment for
/// [account].
Future<bool> showThirdPartyPaymentSheet(
  BuildContext context, {
  required ThirdPartyAccount account,
  bool isCampaignClosed = false,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ThirdPartyPaymentSheet(
      account: account,
      isCampaignClosed: isCampaignClosed,
    ),
  );
  return result ?? false;
}

/// Modal form sheet for registering an actual BOB payment row on a
/// `TERCERO_POR_COBRAR` purchase line item.
class ThirdPartyPaymentSheet extends ConsumerStatefulWidget {
  const ThirdPartyPaymentSheet({
    super.key,
    required this.account,
    this.isCampaignClosed = false,
  });

  final ThirdPartyAccount account;
  final bool isCampaignClosed;

  @override
  ConsumerState<ThirdPartyPaymentSheet> createState() =>
      _ThirdPartyPaymentSheetState();
}

class _ThirdPartyPaymentSheetState
    extends ConsumerState<ThirdPartyPaymentSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  late final TextEditingController _dateController;
  final _notesController = TextEditingController();

  bool _isSaving = false;
  bool _registerInCashLedger = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: todayCanonicalIsoDate());
  }

  @override
  void dispose() {
    _amountController.dispose();
    _dateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  ThirdPartyAccount _resolveLiveAccount() {
    final accounts = ref
        .watch(thirdPartyAccountsStreamProvider(widget.account.campaignId))
        .value;
    if (accounts == null) {
      return widget.account;
    }
    for (final entry in accounts) {
      if (entry.itemId == widget.account.itemId) {
        return entry;
      }
    }
    return widget.account;
  }

  int? _parseAmountCents(String? raw, {required int maxCents}) {
    final parsed = ScaledDecimal.tryParseLocale(
      raw ?? '',
      scale: ScaledDecimal.centsScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    if (parsed == null || parsed > maxCents) {
      return null;
    }
    return parsed;
  }

  Future<void> _save(ThirdPartyAccount liveAccount) async {
    if (widget.isCampaignClosed) {
      setState(() {
        _errorMessage =
            'La campaña está cerrada y no permite registrar abonos.';
      });
      return;
    }
    if (!liveAccount.canRegisterPayment) {
      setState(() {
        _errorMessage = 'Esta cuenta no tiene saldo pendiente por cobrar.';
      });
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final amountCents = _parseAmountCents(
      _amountController.text,
      maxCents: liveAccount.outstandingCents,
    );
    if (amountCents == null) {
      setState(() {
        _errorMessage =
            'Ingresa un monto válido mayor a 0 y hasta Bs ${formatMoneyBs(liveAccount.outstandingCents)}.';
      });
      return;
    }

    late final String canonicalDate;
    try {
      canonicalDate = normalizeCanonicalIsoDate(
        _dateController.text,
        fieldName: 'date',
      );
    } on ArgumentError {
      setState(() {
        _errorMessage = 'Usa una fecha válida en formato AAAA-MM-DD.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(thirdPartyPaymentsRepositoryProvider)
          .registerPayment(
            itemId: liveAccount.itemId,
            date: canonicalDate,
            amountCents: amountCents,
            notes: _notesController.text,
            registerInCashLedger: _registerInCashLedger,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = mapThirdPartyPaymentErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveAccount = _resolveLiveAccount();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final thirdPartyLabel = liveAccount.thirdPartyName.isEmpty
        ? 'Tercero'
        : liveAccount.thirdPartyName;
    final outstandingLabel = formatMoneyBs(liveAccount.outstandingCents);
    final canMutate =
        !widget.isCampaignClosed && liveAccount.canRegisterPayment;

    return FormSheetScaffold(
      title: 'Registrar abono',
      saveLabel: 'Guardar abono',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: () => _save(liveAccount),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                thirdPartyLabel,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${liveAccount.product.nombreCanonico} • Nota ${liveAccount.note.nroNota}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  Text('Adeudado: Bs ${formatMoneyBs(liveAccount.owedCents)}'),
                  Text(
                    'Cobrado: Bs ${formatMoneyBs(liveAccount.collectedCents)}',
                  ),
                  if (liveAccount.hasCredit)
                    Text(
                      'Crédito: Bs ${formatMoneyBs(liveAccount.creditCents)}',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.tertiary,
                      ),
                    )
                  else
                    Text(
                      'Saldo pendiente: Bs $outstandingLabel',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.primary,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _amountController,
          enabled: !_isSaving && canMutate,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Monto del abono (Bs) *',
            hintText: 'Ej. 150,00',
            prefixText: 'Bs ',
          ),
          validator: (value) {
            final raw = value?.trim() ?? '';
            if (raw.isEmpty) {
              return 'Ingresa el monto del abono.';
            }
            final parsed = ScaledDecimal.tryParseLocale(
              raw,
              scale: ScaledDecimal.centsScale,
              minValue: 1,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
            if (parsed == null) {
              return 'Monto inválido (mayor a 0, máx. 2 decimales).';
            }
            if (parsed > liveAccount.outstandingCents) {
              return 'Supera el saldo pendiente (Bs $outstandingLabel).';
            }
            return null;
          },
        ),
        if (canMutate) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
              label: Text('Total pendiente (Bs $outstandingLabel)'),
              onPressed: _isSaving
                  ? null
                  : () {
                      _amountController.text = outstandingLabel;
                    },
            ),
          ),
        ],
        const SizedBox(height: 16),
        FieldDateChips(
          controller: _dateController,
          label: 'Fecha del abono *',
          enabled: !_isSaving && canMutate,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) {
              return 'Ingresa la fecha del abono.';
            }
            try {
              normalizeCanonicalIsoDate(trimmed);
              return null;
            } on ArgumentError {
              return 'Formato válido: AAAA-MM-DD.';
            }
          },
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _notesController,
          enabled: !_isSaving && canMutate,
          decoration: const InputDecoration(
            labelText: 'Observaciones (opcional)',
            hintText: 'Ej. Transferencia o efectivo',
          ),
          maxLines: 2,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Registrar también en Caja Común'),
          subtitle: const Text('Actívalo si el abono ingresó a la caja común.'),
          value: _registerInCashLedger,
          onChanged: _isSaving || !canMutate
              ? null
              : (value) => setState(() => _registerInCashLedger = value),
        ),
        if (liveAccount.payments.isNotEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              onPressed: () async {
                try {
                  final latestPayment = liveAccount.payments.last;
                  final file = await ref
                      .read(pdfExportServiceProvider)
                      .exportThirdPartyPaymentReceiptPdfFile(
                        account: liveAccount,
                        payment: latestPayment,
                      );
                  await ref
                      .read(fileShareServiceProvider)
                      .shareFile(
                        file.path,
                        subject:
                            'Recibo de abono · ${liveAccount.thirdPartyName}',
                      );
                } catch (error) {
                  if (mounted) {
                    setState(
                      () => _errorMessage = mapDatabaseErrorMessage(error),
                    );
                  }
                }
              },
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: const Text('Comprobante PDF'),
            ),
          ),
        ],
      ],
    );
  }
}
