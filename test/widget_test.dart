import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:open_pi/main.dart';
import 'package:open_pi/pi_session.dart';
import 'package:open_pi/screens/settings_screen.dart';
import 'package:open_pi/theme.dart';
import 'package:open_pi/widgets/sysstat_hint.dart';

void main() {
  testWidgets('Startbildschirm zeigt Verbindungsaufforderung', (tester) async {
    await tester.pumpWidget(const OpenPiApp());
    await tester.pump();

    expect(find.text('Mit deinem Raspberry Pi verbinden'), findsOneWidget);
    expect(find.text('Suchen'), findsOneWidget);
    expect(find.text('Manuell verbinden'), findsOneWidget);
  });

  testWidgets('Hinweis auf fehlendes sysstat', (tester) async {
    final session = PiSession()..sysstatInstalled = false;
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildOpenPiTheme(seedColorChoices.first, Brightness.dark),
        home: Scaffold(body: SysstatHintCard(session: session)),
      ),
    );

    expect(find.text('7-Tage-Verlauf nicht verfügbar'), findsOneWidget);
    expect(find.text('sysstat fehlt auf dem Pi.'), findsOneWidget);
    // Ohne Rechte kein Installieren-Button, sondern der Info-Weg.
    expect(find.text('Installieren'), findsNothing);
    expect(find.byTooltip('So geht es von Hand'), findsOneWidget);
  });

  testWidgets('Einstellungen bleiben auf schmalem Display ohne Überlauf', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = PiSession();
    addTearDown(session.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildOpenPiTheme(seedColorChoices.first, Brightness.dark),
        home: SettingsScreen(
          session: session,
          themeMode: ThemeMode.system,
          seedColor: seedColorChoices.first,
          onThemeModeChanged: (_) {},
          onSeedChanged: (_) {},
        ),
      ),
    );

    expect(find.text('Einstellungen'), findsOneWidget);
    expect(find.text('Kein Pi verbunden.'), findsOneWidget);
    expect(find.text('Akzentfarbe'), findsOneWidget);
  });
}
