import 'package:flutter_test/flutter_test.dart';

import '../lib/data/models/models_user/customer_model.dart';

void main() {
  test('customer request includes initial credit only when provided', () {
    const withBalance = UpsertCustomerRequest(
      name: 'Customer', creditLimit: 1000, active: true, initialCredit: 250,
    );
    const withoutBalance = UpsertCustomerRequest(
      name: 'Customer', creditLimit: 1000, active: true,
    );
    expect(withBalance.toJson()['initialCredit'], 250);
    expect(withoutBalance.toJson().containsKey('initialCredit'), isFalse);
  });
}
