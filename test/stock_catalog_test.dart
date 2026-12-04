import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/network/dio_client.dart';
import '../lib/presentation/feature_user/stock/screens/stock_adjustments_screen.dart';
import '../lib/presentation/feature_user/stock/screens/stock_screen.dart';

const _newStock = {
  'productId': 2,
  'productName': 'New product',
  'productCode': 'NEW-01',
  'quantity': 0,
  'reorderLevel': 0,
  'status': 'OUT_OF_STOCK',
  'baseUnitSymbol': 'pc',
};
const _existingStock = {
  'productId': 1,
  'productName': 'Existing product',
  'quantity': 12,
  'reorderLevel': 2,
  'status': 'IN_STOCK',
};

class _StockApi {
  _StockApi({this.catalogForbidden = false});

  final bool catalogForbidden;
  final requests = <RequestOptions>[];
  bool hasNewProduct = true;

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
          void denyAccess() => handler.reject(
            DioException.badResponse(
              statusCode: 403,
              requestOptions: request,
              response: response(null, 403),
            ),
          );
          switch (request.path) {
            case '/inventory/products/by-barcode/123456':
              handler.resolve(response({
                'id': 7,
                'productId': 2,
                'productName': 'New product',
                'barcode': '123456',
                'unit': <String, dynamic>{},
              }));
            case '/inventory/products':
              if (catalogForbidden) {
                denyAccess();
              } else {
                final search = request.queryParameters['search'];
                handler.resolve(
                  response(
                    _page([
                      if (hasNewProduct &&
                          (search == null || search == 'NEW-01'))
                        {
                          'id': 2,
                          'name': 'New product',
                          'productCode': 'NEW-01',
                        },
                      if (search == null) {'id': 1, 'name': 'Existing product'},
                    ]),
                  ),
                );
              }
            case '/stock/products/1':
              handler.resolve(response(_existingStock));
            case '/stock/products/2':
              handler.resolve(response(_newStock));
            case '/stock/adjustments':
              final body = request.data as Map<String, dynamic>;
              expect(body['productId'], 2);
              expect(body.containsKey('unitId'), isFalse);
              expect(body['quantity'], 5);
              handler.resolve(response({'balanceAfter': 5}));
            case '/stock':
              final search = request.queryParameters['search'];
              final lowOnly = request.queryParameters['lowOnly'] == true;
              handler.resolve(
                response(
                  _page([
                    if (!lowOnly && (search == null || search == 'Existing'))
                      _existingStock,
                  ]),
                ),
              );
            case '/stock/overview':
              handler.resolve(
                response({'trackedProducts': 1, 'needingAttention': 0}),
              );
            case '/inventory/units/selection':
            case '/inventory/categories/selection':
              if (catalogForbidden) {
                denyAccess();
              } else {
                handler.resolve(response([]));
              }
            default:
              if (request.path.startsWith('/inventory/products/by-barcode/')) {
                handler.reject(DioException.badResponse(
                  statusCode: 404,
                  requestOptions: request,
                  response: response(null, 404),
                ));
                return;
              }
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

      await tester.tap(find.text('Search by product name, code or barcode'));
      await tester.pumpAndSettle();
      expect(find.text('New product (NEW-01)'), findsOneWidget);
      expect(find.text('Existing product'), findsOneWidget);

      final searchField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == 'Type or scan a name, code or barcode',
      );
      await tester.enterText(searchField, 'NEW-01');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Existing product'), findsNothing);
      final option = find.text('New product (NEW-01)');
      await tester.tapAt(tester.getTopLeft(option) + const Offset(6, 12));
      await tester.pumpAndSettle();
      expect(find.text('Current on hand: 0 pc'), findsOneWidget);
      expect(find.text('Use product base unit (pc)'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, 'e.g. 5'), '5');
      final save = find.text('Save adjustment');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Current on hand: 5 pc'), findsOneWidget);
      expect(api.requests.first.queryParameters['page'], 1);
      expect(api.requests.first.path, '/inventory/products');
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

  testWidgets('stock corrections find and adjust a product by barcode', (tester) async {
    final api = _StockApi();
    await _mount(tester, api, const StockAdjustmentsScreen());
    await tester.tap(find.text('Search by product name, code or barcode'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byWidgetPredicate((widget) =>
        widget is TextField && widget.decoration?.hintText == 'Type or scan a name, code or barcode'), '123456');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final option = find.text('New product').last;
    await tester.tapAt(tester.getTopLeft(option) + const Offset(6, 12));
    await tester.pumpAndSettle();
    expect(find.text('Current on hand: 0 pc'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'e.g. 5'), '5');
    final save = find.text('Save adjustment');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Current on hand: 5 pc'), findsOneWidget);
  });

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
    expect(api.requests.where((request) => request.path == '/stock'), isEmpty);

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

  testWidgets('a Store Keeper can still find existing stock in both screens', (
    tester,
  ) async {
    final api = _StockApi(catalogForbidden: true);
    await _mount(tester, api, const StockScreen());
    expect(find.text('Existing product'), findsOneWidget);
    expect(find.text('New product'), findsNothing);

    await _mount(tester, api, const StockAdjustmentsScreen());
    await tester.tap(find.text('Search by product name, code or barcode'));
    await tester.pumpAndSettle();
    expect(find.text('Existing product'), findsOneWidget);
    final searchField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'Type or scan a name, code or barcode',
    );
    await tester.enterText(searchField, 'Existing');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Existing product'), findsOneWidget);
    expect(
      api.requests.any(
        (request) =>
            request.path == '/stock' &&
            request.queryParameters['search'] == 'Existing',
      ),
      isTrue,
    );
  });
}
