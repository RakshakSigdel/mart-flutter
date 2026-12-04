import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/core.dart';
import '../lib/core/network/api_exception.dart';
import '../lib/data/datasource/datasource_user/vendor_datasource.dart';
import '../lib/data/datasource/datasource_user/inventory_products_datasource.dart';
import '../lib/data/models/models_user/vendor_model.dart';
import '../lib/data/models/models_user/inventory_products_model.dart';
import '../lib/data/models/models_user/inventory_units_model.dart';
import '../lib/providers/providers_user/vendor_provider.dart';
import '../lib/providers/providers_user/inventory_products_provider.dart';
import '../lib/presentation/feature_user/purchases/screens/purchase_form_screen.dart';
import '../lib/presentation/feature_user/purchases/widgets/purchase_line_item_row.dart';

const _vendor = VendorModel(id: 1, name: 'Himalayan Suppliers');
const _product = ProductModel(
  id: 1,
  name: 'Basmati rice · 25 kg bag',
  active: true,
);
const _unit = ProductPurchaseUnitModel(
  id: 1,
  unit: InventoryUnitModel(
    id: 1,
    name: 'Bag',
    symbol: 'bag',
    referenceUnit: false,
    systemDefined: false,
  ),
  packQuantity: 25,
  purchasePrice: 1800,
  active: true,
  isDefault: true,
);

class _Vendors extends VendorRemoteDataSource {
  _Vendors() : super(Dio());
  bool fail = false;
  @override
  Future<List<VendorModel>> selection() async {
    if (fail) throw const ApiException(ApiFailureType.network, 'Offline');
    return [_vendor];
  }
}

class _Products extends InventoryProductsRemoteDataSource {
  _Products() : super(Dio());
  @override
  Future<List<ProductPurchaseUnitModel>> purchaseUnits(int id) async => [_unit];
}

Future<void> _mount(
  WidgetTester tester,
  Size size, {
  double scale = 1,
  _Vendors? vendors,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        vendorRemoteDataSourceProvider.overrideWithValue(vendors ?? _Vendors()),
        inventoryProductsRemoteDataSourceProvider.overrideWithValue(
          _Products(),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const RepaintBoundary(
          key: ValueKey('preview'),
          child: PurchaseFormScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _addProduct(WidgetTester tester) async {
  tester
      .widget<AppSearchableDropdownField<VendorModel>>(
        find.byType(AppSearchableDropdownField<VendorModel>),
      )
      .onChanged(_vendor);
  tester
      .widget<AppSearchableDropdownField<ProductModel>>(
        find.byType(AppSearchableDropdownField<ProductModel>),
      )
      .onChanged(_product);
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [
    const Size(360, 800),
    const Size(768, 1024),
    const Size(1440, 1000),
  ]) {
    testWidgets('receive stock fits ${size.width} and keeps Save visible', (
      tester,
    ) async {
      await _mount(tester, size);
      expect(tester.takeException(), isNull);
      expect(find.text('Save received stock').hitTestable(), findsOneWidget);
      await _addProduct(tester);
      await tester.ensureVisible(find.byType(PurchaseLineItemRow));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Save received stock').hitTestable(), findsOneWidget);
    });
  }

  testWidgets('quantity updates total; removal can be undone', (tester) async {
    await _mount(tester, const Size(1440, 1100));
    await _addProduct(tester);
    await tester.ensureVisible(find.byIcon(Icons.add));
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('1 item • Rs. 3600.00'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove ${_product.name}'));
    await tester.pumpAndSettle();
    expect(find.text('0 items • Rs. 0.00'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('1 item • Rs. 3600.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('product picker follows the last item as the list grows', (
    tester,
  ) async {
    await _mount(tester, const Size(360, 800));
    final picker = find.byType(AppSearchableDropdownField<ProductModel>);

    for (var i = 0; i < 6; i++) {
      tester
          .widget<AppSearchableDropdownField<ProductModel>>(picker)
          .onChanged(_product);
      await tester.pumpAndSettle();
      expect(find.byType(PurchaseLineItemRow), findsNWidgets(i + 1));
      expect(
        tester.getTopLeft(picker).dy,
        greaterThan(
          tester.getTopLeft(find.byType(PurchaseLineItemRow).last).dy,
        ),
      );
    }

    await tester.ensureVisible(picker);
    await tester.pumpAndSettle();
    expect(picker.hitTestable(), findsOneWidget);
    expect(find.text('Save received stock').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid discount and required bill prevent saving', (
    tester,
  ) async {
    await _mount(tester, const Size(1440, 1100));
    await _addProduct(tester);
    final discount = find.descendant(
      of: find.widgetWithText(AppTextField, 'Bill discount (Rs.) • optional'),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(discount, '2000');
    await tester.tap(find.text('Save received stock'));
    await tester.pumpAndSettle();
    expect(find.text('Discount cannot exceed the goods total'), findsOneWidget);
    expect(find.text('Bill number is required'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('supplier loading failure offers a working retry', (
    tester,
  ) async {
    final vendors = _Vendors()..fail = true;
    await _mount(tester, const Size(1440, 1000), vendors: vendors);
    expect(find.text('Could not load suppliers. Try again'), findsOneWidget);
    vendors.fail = false;
    await tester.tap(find.text('Could not load suppliers. Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load suppliers. Try again'), findsNothing);
    expect(
      tester
          .widget<AppSearchableDropdownField<VendorModel>>(
            find.byType(AppSearchableDropdownField<VendorModel>),
          )
          .items,
      [_vendor],
    );
  });

  testWidgets('phone supports larger text without overflow', (tester) async {
    await _mount(tester, const Size(360, 800), scale: 1.5);
    await _addProduct(tester);
    await tester.ensureVisible(find.byType(PurchaseLineItemRow));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('How are you paying?'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
