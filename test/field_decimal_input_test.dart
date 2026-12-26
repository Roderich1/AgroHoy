import 'package:agrohoy/core/utils/scaled_decimal.dart';
import 'package:agrohoy/core/widgets/field_decimal_input.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'decimal key adds a comma without changing typed or pasted format',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FieldDecimalInput(
              controller: controller,
              decoration: const InputDecoration(labelText: 'Precio'),
              showDecimalKey: true,
            ),
          ),
        ),
      );
      final input = find.byType(TextField);
      expect(
        tester.widget<TextField>(input).keyboardType,
        const TextInputType.numberWithOptions(decimal: true),
      );
      await tester.enterText(input, '12');
      await tester.tap(find.byTooltip('Insertar separador decimal'));
      expect(controller.text, '12,');
      expect(controller.selection.baseOffset, 3);
      for (final candidate in ['12.50', '12,50', '1.484,82', '1,484.82']) {
        await tester.enterText(input, candidate);
        await tester.tap(find.byTooltip('Insertar separador decimal'));
        expect(controller.text, candidate);
        expect(
          ScaledDecimal.tryParseLocale(controller.text, scale: 2),
          candidate.startsWith('12') ? 1250 : 148482,
        );
      }
    },
  );

  testWidgets('recent value is explicit, editable and cannot overwrite text', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              FieldDecimalInput(
                controller: controller,
                decoration: const InputDecoration(labelText: 'Precio'),
              ),
              RecentDecimalSuggestion(
                controller: controller,
                label: 'Usar último precio',
                formattedValue: '80,125',
              ),
            ],
          ),
        ),
      ),
    );
    final suggestion = find.text('Usar último precio: 80,125');
    expect(suggestion, findsOneWidget);
    expect(controller.text, isEmpty);
    await tester.enterText(find.byType(TextField), '90.1');
    await tester.pump();
    expect(suggestion, findsNothing);
    expect(controller.text, '90.1');
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(suggestion);
    await tester.pump();
    expect(controller.text, '80,125');
    expect(suggestion, findsNothing);
    await tester.enterText(find.byType(TextField), '80,25');
    expect(controller.text, '80,25');
  });
}
