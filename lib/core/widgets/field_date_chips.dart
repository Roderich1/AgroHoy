import 'package:flutter/material.dart';

/// Zero-friction date selector pairing 48dp+ tactile chips (`Hoy`, `Ayer`,
/// `Elegir fecha`) with a synchronized `YYYY-MM-DD` field for validation and
/// direct entry compatibility.
class FieldDateChips extends StatelessWidget {
  const FieldDateChips({
    super.key,
    required this.controller,
    this.label = 'Fecha',
    this.enabled = true,
    this.required = true,
    this.allowClear = false,
    this.validator,
    this.errorText,
    this.onChanged,
    this.clock,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final bool required;
  final bool allowClear;
  final FormFieldValidator<String>? validator;
  final String? errorText;
  final VoidCallback? onChanged;
  final DateTime Function()? clock;

  static String formatIso(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  DateTime _now() => (clock ?? DateTime.now)();

  void _applyDate(DateTime date) {
    final iso = formatIso(date);
    controller.value = TextEditingValue(
      text: iso,
      selection: TextSelection.collapsed(offset: iso.length),
    );
    onChanged?.call();
  }

  Future<void> _pickDate(BuildContext context) async {
    final initial = DateTime.tryParse(controller.text.trim()) ?? _now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      _applyDate(picked);
    }
  }

  void _clearDate() {
    controller.clear();
    onChanged?.call();
  }

  String? _defaultValidator(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return required ? 'Ingresa la fecha (AAAA-MM-DD).' : null;
    }
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(trimmed);
    if (match == null) {
      return 'Usa el formato AAAA-MM-DD.';
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return 'Usa el formato AAAA-MM-DD.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final today = _now();
    final todayIso = formatIso(today);
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final yesterdayIso = formatIso(yesterday);

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final current = value.text.trim();
        final isToday = current == todayIso;
        final isYesterday = current == yesterdayIso;
        final isCustom = current.isNotEmpty && !isToday && !isYesterday;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: controller,
              enabled: enabled,
              decoration: InputDecoration(
                labelText: label,
                hintText: 'AAAA-MM-DD',
                errorText: errorText,
                suffixIcon: allowClear && current.isNotEmpty
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Limpiar fecha',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: enabled ? _clearDate : null,
                            icon: const Icon(Icons.clear, size: 18),
                          ),
                          const Padding(
                            padding: EdgeInsets.only(right: 12),
                            child: Icon(
                              Icons.calendar_today_outlined,
                              size: 18,
                            ),
                          ),
                        ],
                      )
                    : const Icon(Icons.calendar_today_outlined, size: 18),
              ),
              validator: validator ?? _defaultValidator,
              onChanged: (_) => onChanged?.call(),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: ChoiceChip(
                    label: const Text('Hoy'),
                    selected: isToday,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onSelected: enabled ? (_) => _applyDate(today) : null,
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: ChoiceChip(
                    label: const Text('Ayer'),
                    selected: isYesterday,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onSelected: enabled ? (_) => _applyDate(yesterday) : null,
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: ActionChip(
                    avatar: const Icon(Icons.edit_calendar_outlined, size: 18),
                    label: Text(
                      isCustom ? current : 'Elegir fecha',
                      overflow: TextOverflow.ellipsis,
                    ),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onPressed: enabled ? () => _pickDate(context) : null,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
