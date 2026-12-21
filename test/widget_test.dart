// Smoke test: the app widget builds without crashing. The splash screen
// starts a navigation timer, so the test pumps past it instead of asserting
// on the first frame.

import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/main.dart';

void main() {
  testWidgets('App widget builds', (WidgetTester tester) async {
    await tester.pumpWidget(const BuckMeApp());
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('BuckMe'), findsWidgets);
  });
}
