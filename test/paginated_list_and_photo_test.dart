import 'package:agrohoy/core/widgets/paginated_list_view.dart';
import 'package:agrohoy/features/compras/data/purchase_photo_store.dart';
import 'package:agrohoy/features/ventas/data/sale_photo_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class _SpyImagePicker extends ImagePicker {
  double? lastMaxWidth;
  double? lastMaxHeight;
  int? lastImageQuality;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    lastMaxWidth = maxWidth;
    lastMaxHeight = maxHeight;
    lastImageQuality = imageQuality;
    return null;
  }
}

void main() {
  testWidgets(
    'PaginatedListView paginates long lists and expands on tap with >=48dp touch target',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final items = List<int>.generate(45, (i) => i + 1);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PaginatedListView<int>(
              items: items,
              pageSize: 30,
              itemBuilder: (_, item, _) => SizedBox(
                height: 48,
                child: Text('Item $item'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Mostrar más (15 restantes)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final btnFinder = find.widgetWithText(
        OutlinedButton,
        'Mostrar más (15 restantes)',
      );
      expect(btnFinder, findsOneWidget);
      expect(tester.getSize(btnFinder).height, greaterThanOrEqualTo(48));

      await tester.tap(btnFinder);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Item 45'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Item 45'), findsOneWidget);
      expect(find.textContaining('Mostrar más'), findsNothing);
    },
  );

  test('PurchasePhotoStore and SalePhotoStore request bounded compressed photos', () async {
    final purchaseSpy = _SpyImagePicker();
    final saleSpy = _SpyImagePicker();

    await PurchasePhotoStore(picker: purchaseSpy).pickImage(ImageSource.camera);
    await SalePhotoStore(picker: saleSpy).pickImage(ImageSource.gallery);

    expect(purchaseSpy.lastMaxWidth, PurchasePhotoStore.maxPhotoDimensionPx);
    expect(purchaseSpy.lastMaxHeight, PurchasePhotoStore.maxPhotoDimensionPx);
    expect(
      purchaseSpy.lastImageQuality,
      PurchasePhotoStore.photoCompressionQuality,
    );

    expect(saleSpy.lastMaxWidth, SalePhotoStore.maxPhotoDimensionPx);
    expect(saleSpy.lastMaxHeight, SalePhotoStore.maxPhotoDimensionPx);
    expect(saleSpy.lastImageQuality, SalePhotoStore.photoCompressionQuality);
  });
}
