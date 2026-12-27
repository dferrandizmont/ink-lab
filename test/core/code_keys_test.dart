import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/code_keys.dart';

void main() {
  test('a code is found as before, in any case', () {
    expect(codeContainsQuery('RV14', 'v1'), isTrue);
    expect(codeContainsQuery('B010', 'B010'), isTrue);
    expect(codeContainsQuery('B010', 'B11'), isFalse);
    expect(codeContainsQuery('N-5', '-5'), isTrue);
  });

  test('a code is found with or without its hyphen', () {
    for (final String query in <String>['N5', 'n5', 'n-5', 'N 5']) {
      expect(codeContainsQuery('N-5', query), isTrue, reason: query);
    }
    expect(codeContainsQuery('W-10', 'w1'), isTrue);
    expect(codeContainsQuery('N5', 'n-5'), isTrue);
    expect(codeContainsQuery('N-5', 'N6'), isFalse);
    // Only from the start of the code, and never by a number alone.
    expect(codeContainsQuery('BN-5', 'n5'), isFalse);
    expect(codeContainsQuery('C-12', '5-1'), isFalse);
  });
}
