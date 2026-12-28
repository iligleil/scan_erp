import 'package:flutter_test/flutter_test.dart';
import 'package:scan_erp/services/scanner_parser.dart';

void main() {
  test('parses QR payload without losing GUID', () {
    final result = ScannerParser.parseRawCode(
      '{"NAME":"Тестовый объект","GUID":"11111111-2222-3333-4444-555555555555"}',
    );

    expect(result['title'], 'Тестовый объект');
    expect(result['guid'], '11111111-2222-3333-4444-555555555555');
  });
}
