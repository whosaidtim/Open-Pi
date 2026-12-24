import 'package:flutter_test/flutter_test.dart';

import 'package:open_pi/main.dart';

void main() {
  testWidgets('Startbildschirm zeigt Verbindungsaufforderung', (tester) async {
    await tester.pumpWidget(const OpenPiApp());
    await tester.pump();

    expect(find.text('Mit deinem Raspberry Pi verbinden'), findsOneWidget);
    expect(find.text('Jetzt suchen'), findsOneWidget);
    expect(find.text('Manuell verbinden'), findsOneWidget);
  });
}
