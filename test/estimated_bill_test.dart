import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/presentation/feature_user/sales/models/estimated_bill.dart';
import '../lib/presentation/feature_user/sales/screens/estimated_bill_screen.dart';
import '../lib/presentation/feature_user/sales/services/estimated_bill_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PDF supports Nepali text, blank rows and multiple pages', () async {
    for (final count in [2, 80]) {
      final bill = EstimatedBill(
        companyName: 'Mart of Bhedetar / भेडेटार',
        partyName: 'Customer / ग्राहक',
        date: '2083-07-13',
        lines: List.generate(
          count,
          (index) => EstimatedBillLine(
            particulars: 'Product $index / चामल',
            quantity: 10,
            rate: 20,
          ),
        ),
      );
      expect(bill.total, count * 200);
      final bytes = await buildEstimatedBillPdf(bill);
      final pdf = latin1.decode(bytes);
      expect(pdf, startsWith('%PDF-'));
      final pages = RegExp(r'/Type\s*/Page\b').allMatches(pdf).length;
      expect(pages, count == 2 ? 1 : greaterThan(1));
    }
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1200, 1800),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: EstimatedBillScreen())),
    );
    await tester.pumpAndSettle();
  }

  Finder field(String name, int row) =>
      find.byKey(ValueKey('estimate-$name-$row'));

  testWidgets('edits amounts, recalculates total and removes rows', (
    tester,
  ) async {
    await open(tester);
    expect(find.byType(TextFormField), findsNWidgets(32));
    await tester.enterText(field('particulars', 0), 'aayush');
    await tester.enterText(field('quantity', 0), '10');
    await tester.enterText(field('rate', 0), '300');
    await tester.enterText(field('particulars', 1), 'Smabi');
    await tester.enterText(field('quantity', 1), '10');
    await tester.enterText(field('rate', 1), '20');
    await tester.pump();
    expect(find.text('Total Amount: NPR 3200.00'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove row 1'));
    await tester.pumpAndSettle();
    expect(find.text('Total Amount: NPR 200.00'), findsOneWidget);
    expect(find.text('Smabi'), findsOneWidget);
    await tester.tap(find.text('Add row'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(32));
    expect(tester.takeException(), isNull);
  });

  testWidgets('blocks printing incomplete and invalid lines', (tester) async {
    await open(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Company Name'),
      'Test Mart',
    );
    await tester.enterText(field('particulars', 0), 'Rice');
    await tester.enterText(field('quantity', 0), '-1');
    await tester.enterText(field('rate', 0), 'NaN');
    await tester.tap(find.text('Print estimated bill'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a positive quantity'), findsOneWidget);
    expect(find.text('Enter a valid rate (0 or more)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone layout scrolls table without overflow', (tester) async {
    await open(tester, size: const Size(390, 844));
    expect(find.text('ESTIMATED'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(-550, 0),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
