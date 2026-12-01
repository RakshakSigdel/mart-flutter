import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/network/dio_client.dart';
import '../lib/core/widgets/app_searchable_dropdown.dart';
import '../lib/data/models/models_user/inventory_units_model.dart';
import '../lib/presentation/feature_user/stock/screens/stock_adjustments_screen.dart';
import '../lib/presentation/feature_user/stock/screens/stock_screen.dart';

const _newProduct = {'id': 2, 'name': 'New product', 'productCode': 'NEW-01'};
const _existingProduct = {'id': 1, 'name': 'Existing product'};
const _existingStock = {
  'productId': 1,
  'productName': 'Existing product',
  'quantity': 12,
  'reorderLevel': 2,
  'status': 'IN_STOCK',
};
const _unit = InventoryUnitModel(
  id: 3,
  name: 'Piece',
  symbol: 'pc',
  referenceUnit: false,
  systemDefined: false,
);

class _StockApi {
  final requests = <RequestOptions>[];
  bool hasNewProduct = true;
  num? adjustedQuantity;

  Dio createClient() {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request);
          Response<Map<String, dynamic>> response(
            Object? data, [
            int status = 200,
          ]) => Response(
            requestOptions: request,
            statusCode: status,
            data: {'success': status == 200, 'data': data},
          );
          switch (request.path) {
            case '/inventory/products':
              final search = request.queryParameters['search'];
              final products = [
                if (hasNewProduct) _newProduct,
                if (search == null) _existingProduct,
              ];
              handler.resolve(response(_page(products)));
            case '/stock/products/1':
              handler.resolve(response(_existingStock));
            case '/stock/products/2':
              if (adjustedQuantity == null) {
                handler.reject(
                  DioException.badResponse(
                    statusCode: 404,
                    requestOptions: request,
                    response: response(null, 404),
                  ),
                );
              } else {
                handler.resolve(
                  response({
                    'productId': 2,
                    'productName': 'New product',
                    'quantity': adjustedQuantity,
                    'baseUnitSymbol': 'pc',
                  }),
                );
              }
            case '/stock/adjustments':
              final body = request.data as Map<String, dynamic>;
              expect(body['productId'], 2);
              expect(body['unitId'], _unit.id);
              adjustedQuantity = body['quantity'] as num;
              handler.resolve(response({'balanceAfter': adjustedQuantity}));
            case '/stock':
              handler.resolve(response(_page([])));
            case '/stock/overview':
              handler.resolve(
                response({'trackedProducts': 1, 'needingAttention': 0}),
              );
            case '/inventory/units/selection':
              handler.resolve(
                response([
                  {'id': _unit.id, 'name': _unit.name, 'symbol': _unit.symbol},
                ]),
              );
            case '/inventory/categories/selection':
              handler.resolve(response([]));
            default:
              fail('Unexpected request ${request.path}');
          }
        },
      ),
    );
    return dio;
  }
}

Map<String, dynamic> _page(List<Object> items) => {
  'content': items,
  'pageNumber': 1,
  'pageSize': 20,
  'totalElements': items.length,
  'totalPages': 1,
  'last': true,
};

Future<void> _mount(WidgetTester tester, _StockApi api, Widget screen) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dioClientProvider.overrideWithValue(api.createClient())],
      child: MaterialApp(home: Scaffold(body: screen)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'stock corrections find a new product and save its first adjustment',
    (tester) async {
      final api = _StockApi();
      await _mount(tester, api, const StockAdjustmentsScreen());

      await tester.tap(find.text('Search by product name or code'));
      await tester.pumpAndSettle();
      expect(find.text('New product (NEW-01)'), findsOneWidget);
      expect(find.text('Existing product'), findsOneWidget);

      final searchField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == 'Search...',
      );
      await tester.enterText(searchField, 'NEW-01');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Existing product'), findsNothing);
      final option = find.text('New product (NEW-01)');
      await tester.tapAt(tester.getTopLeft(option) + const Offset(6, 12));
      await tester.pumpAndSettle();
      expect(find.text('Current on hand: 0'), findsOneWidget);

      tester
          .widget<AppSearchableDropdownField<InventoryUnitModel>>(
            find.byType(AppSearchableDropdownField<InventoryUnitModel>),
          )
          .onChanged(_unit);
      await tester.enterText(find.widgetWithText(TextFormField, 'e.g. 5'), '5');
      final save = find.text('Save adjustment');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Current on hand: 5 pc'), findsOneWidget);
      expect(api.requests.first.queryParameters['page'], 1);
      expect(
        api.requests.any(
          (request) => request.queryParameters['search'] == 'NEW-01',
        ),
        isTrue,
      );
      expect(
        api.requests.any(
          (request) => request.queryParameters.containsKey('lowOnly'),
        ),
        isFalse,
      );
    },
  );

  testWidgets('stock reordering reloads new products and searches all stock', (
    tester,
  ) async {
    final api = _StockApi()..hasNewProduct = false;
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    await _mount(
      tester,
      api,
      ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (_, isActive, child) =>
            TickerMode(enabled: isActive, child: child!),
        child: const StockScreen(),
      ),
    );
    expect(find.text('Existing product'), findsOneWidget);
    expect(find.text('New product'), findsNothing);

    active.value = false;
    await tester.pumpAndSettle();
    api.hasNewProduct = true;
    active.value = true;
    await tester.pumpAndSettle();
    expect(find.text('New product'), findsOneWidget);
    expect(find.text('Existing product'), findsOneWidget);

    await tester.tap(find.text('Needs ordering'));
    await tester.pumpAndSettle();
    expect(api.requests.last.queryParameters['lowOnly'], true);

    await tester.enterText(find.byType(TextFormField), 'NEW-01');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('New product'), findsOneWidget);
    expect(find.text('Existing product'), findsNothing);
    final search = api.requests.firstWhere(
      (request) => request.queryParameters['search'] == 'NEW-01',
    );
    expect(search.path, '/inventory/products');
    expect(search.queryParameters.containsKey('lowOnly'), isFalse);
  });
}
