import 'package:dmm_delivery/models/run_sheet_diff.dart';
import 'package:flutter_test/flutter_test.dart';

SheetCheck? _check(Map<String, dynamic>? map) => RunSheetDiff.fromMap({'sheet_check': map}).sheetCheck;

Map<String, dynamic> _short(String name, int read, int onSheet) => {
  'customer_name': name,
  'units_read': read,
  'units_on_sheet': onSheet,
};

void main() {
  test('a sheet read in full says so', () {
    final check = _check({'stops_read': 73, 'stops_on_sheet': 73, 'short': <Object>[]})!;
    expect(check.complete, isTrue);
    expect(check.message, 'All 73 stops on the PDF were read, with every product.');
  });

  test('a missing stop is a warning with both numbers', () {
    final check = _check({'stops_read': 71, 'stops_on_sheet': 73, 'short': <Object>[]})!;
    expect(check.complete, isFalse);
    expect(check.message, contains('The PDF lists 73 stops, but 71 were read.'));
    expect(check.message, contains('before you confirm'));
  });

  test('missing products name the stops, up to five', () {
    final check = _check({
      'stops_read': 9,
      'stops_on_sheet': 9,
      'short': [for (var i = 1; i <= 7; i++) _short('Cafe $i', 1, 5)],
    })!;
    expect(check.complete, isFalse);
    expect(check.message, contains('Cafe 1 (1 of 5 units)'));
    expect(check.message, contains('Cafe 5 (1 of 5 units), 2 more.'));
    expect(check.message, isNot(contains('Cafe 6')));
    expect(check.message, isNot(contains('The PDF lists')));
  });

  test('nothing is claimed for an older upload, or a sheet with no totals', () {
    expect(_check(null), isNull);
    expect(_check({'stops_read': 4, 'stops_on_sheet': null, 'short': <Object>[]}), isNull);
  });
}
