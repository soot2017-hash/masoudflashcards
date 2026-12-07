import 'package:flutter_test/flutter_test.dart';

import 'package:ielts_dict_app/main.dart';

void main() {
  testWidgets('App builds and shows dictionary title', (WidgetTester tester) async {
    await tester.pumpWidget(const IeltsDictApp());
    await tester.pump();
    expect(find.text('دیکشنری آیلتس'), findsOneWidget);
  });
}
