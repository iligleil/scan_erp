import 'package:flutter_test/flutter_test.dart';
import 'package:scan_erp/services/scanner_parser.dart';

void main() {
  group('ScannerParser.parseRawCode', () {
    test('extracts name and GUID from QR JSON', () {
      final result = ScannerParser.parseRawCode(
        '{"NAME":"Монитор","GUID":"A111"}',
      );

      expect(result['title'], 'Монитор');
      expect(result['guid'], 'A111');
      expect(result['cleanJson'], '{"NAME":"Монитор","GUID":"A111"}');
    });

    test('keeps different GUIDs for items with the same name', () {
      final first = ScannerParser.parseRawCode(
        '{"NAME":"Монитор","GUID":"A111"}',
      );
      final second = ScannerParser.parseRawCode(
        '{"NAME":"Монитор","GUID":"B222"}',
      );

      expect(first['title'], second['title']);
      expect(first['guid'], isNot(second['guid']));
    });

    test('reads GUID field case-insensitively', () {
      final result = ScannerParser.parseRawCode(
        '{"name":"Монитор","guid":"A111"}',
      );

      expect(result['title'], 'Монитор');
      expect(result['guid'], 'A111');
    });

    test('keeps legacy behavior for JSON without GUID', () {
      final result = ScannerParser.parseRawCode(
        '{"NAME":"Монитор"}',
      );

      expect(result['title'], 'Монитор');
      expect(result['guid'], '');
    });
  });
}
