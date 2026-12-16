import 'package:flutter_test/flutter_test.dart';
import 'package:buckme_savings/main.dart';

void main() {
  testWidgets('App renders home screen', (WidgetTester tester) async {
    await tester.pumpWidget(const BuckMeApp());
    expect(find.text('BuckMe'), findsWidgets);
  });
}
