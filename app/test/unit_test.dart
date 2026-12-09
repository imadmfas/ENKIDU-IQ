import 'package:enkidu_iq/core/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('idempotency keys are random 32-hex strings', () {
    final a = Api.newKey();
    final b = Api.newKey();
    expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(a, isNot(b));
  });

  test('API errors keep the server code for localisation', () {
    final e = ApiException(409, 'SLOT_UNAVAILABLE');
    expect(e.code, 'SLOT_UNAVAILABLE');
    expect(e.status, 409);
  });
}
