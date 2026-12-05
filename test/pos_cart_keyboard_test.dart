import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/data/datasource/datasource_user/inventory_categories_datasource.dart';
import '../lib/data/datasource/datasource_user/inventory_products_datasource.dart';
import '../lib/presentation/feature_user/sales/models/pos_cart_item.dart';
import '../lib/presentation/feature_user/sales/widgets/pos_product_selection.dart';
import '../lib/providers/providers_user/inventory_categories_provider.dart';
import '../lib/providers/providers_user/inventory_products_provider.dart';

void main() {
  testWidgets('cart arrows edit quantity and Tab switches panels', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: options.path.contains('/selling-units') ? {
                'success': true,
                'data': [
                  {'id': 1, 'productId': 1, 'unit': {'id': 1, 'name': 'Piece', 'symbol': 'pc'}, 'packQuantity': 1, 'sellingPrice': 10},
                  {'id': 3, 'productId': 1, 'unit': {'id': 3, 'name': 'Carton', 'symbol': 'ctn'}, 'packQuantity': 12, 'sellingPrice': 100},
                ],
              } : {
                'success': true,
                'data': {'content': [], 'last': true},
              },
            ),
          );
        },
      ),
    );
    final cart = [
      const PosCartItem(
        productId: 1,
        productName: 'Test product',
        sellingUnitId: 1,
        sellingUnitLabel: 'pc',
        rate: 10,
      ),
      const PosCartItem(
        productId: 2,
        productName: 'Next product',
        sellingUnitId: 2,
        sellingUnitLabel: 'pc',
        rate: 20,
      ),
    ];
    var paid = false;
    var scans = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          inventoryCategoriesRemoteDataSourceProvider.overrideWithValue(
            InventoryCategoriesRemoteDataSource(dio),
          ),
          inventoryProductsRemoteDataSourceProvider.overrideWithValue(
            InventoryProductsRemoteDataSource(dio),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return PosProductSelection(
                  cart: cart,
                  selectedCartIndex: 0,
                  onCartRowSelected: (_) {},
                  onCartItemUpdated: (index, item) => setState(() {
                    if (item.quantity <= 0) {
                      cart.removeAt(index);
                    } else {
                      cart[index] = item;
                    }
                  }),
                  onCartItemRemoved: (index) =>
                      setState(() => cart.removeAt(index)),
                  onAddUnitToCart: (_) {},
                  onProceedToPayment: () => paid = true,
                  onScanBarcode: () => scans++,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Change or add unit'), findsNWidgets(2));
    await tester.tap(find.text('Change or add unit').first);
    await tester.pumpAndSettle();
    expect(find.text('Carton'), findsOneWidget);
    expect(find.text('Switch'), findsNWidgets(2));
    expect(find.text('Add'), findsNWidgets(2));
    await tester.tap(find.text('Close').last);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'pos-cart');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(cart.first.quantity, 2);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'pos-cart');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(cart.first.quantity, 1);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'pos-cart');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'pos-search');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(cart.first.quantity, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'pos-cart');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(paid, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(cart.single.productId, 2);
    // Keep the outgoing row on screen while its removal animates.
    expect(find.text('Test product'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Test product'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Test product'), findsNothing);
    expect(find.text('Next product'), findsOneWidget);
    // The surviving row's controls must now target its new index.
    await tester.tap(find.byTooltip('Decrease'));
    await tester.pump();
    expect(cart, isEmpty);
    expect(find.text('Next product'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Next product'), findsNothing);
    expect(find.text('Ready to scan'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'pos-cart');
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Scan barcode'));
    expect(scans, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
