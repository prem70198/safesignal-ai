import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/main.dart';

void main() {
  testWidgets('SafeSignal v2 launch and language selection test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const SafeSignalApp());

    // Verify first launch language picker
    expect(find.text('English'), findsWidgets);
    expect(find.text('हिन्दी'), findsWidgets);

    // Tap continue to go to single-screen promise
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Verify SafeSignal title is found on intro promise screen
    expect(find.text('SafeSignal'), findsWidgets);
  });
}
