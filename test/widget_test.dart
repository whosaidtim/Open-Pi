import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:open_pi/main.dart';
import 'package:open_pi/pi_session.dart';
import 'package:open_pi/screens/settings_screen.dart';
import 'package:open_pi/theme.dart';
import 'package:open_pi/widgets/metric_chart.dart';
import 'package:open_pi/widgets/sysstat_hint.dart';

void main() {
  testWidgets('Startbildschirm zeigt Verbindungsaufforderung', (tester) async {
    await tester.pumpWidget(const OpenPiApp());
    await tester.pump();

    expect(find.text('Mit deinem Raspberry Pi verbinden'), findsOneWidget);
    expect(find.text('Suchen'), findsOneWidget);
    expect(find.text('Manuell verbinden'), findsOneWidget);
  });

  testWidgets('Startbildschirm nutzt breite Fenster zweispaltig', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const OpenPiApp());
    await tester.pump();

    expect(find.text('Netzwerk'), findsOneWidget);
    expect(find.text('Manuell verbinden'), findsOneWidget);
    // Beide Karten liegen nebeneinander, nicht untereinander.
    final network = tester.getTopLeft(find.text('Netzwerk'));
    final manual = tester.getTopLeft(find.text('Manuell verbinden'));
    expect(network.dy, closeTo(manual.dy, 80));
    expect(manual.dx, greaterThan(network.dx));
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

  testWidgets('Einstellungen nutzen breite Fenster zweispaltig', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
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

    final design = tester.getTopLeft(find.text('Darstellung'));
    final about = tester.getTopLeft(find.text('Über'));
    expect(about.dy, closeTo(design.dy, 12));
    expect(about.dx, greaterThan(design.dx));
  });

  testWidgets('Diagramm zoomt per Button und zeigt Werte per Tippen', (
    tester,
  ) async {
    final now = DateTime(2026, 12, 26, 12, 0, 0);
    final times = [
      for (var i = 0; i < 60; i++) now.add(Duration(seconds: i * 3)),
    ];
    final values = [for (var i = 0; i < 60; i++) 40 + 8 * math.sin(i / 5)];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildOpenPiTheme(seedColorChoices.first, Brightness.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 640,
              child: MetricChart(
                values: values,
                times: times,
                color: const Color(0xFFEF6C00),
                height: 260,
                valueFormatter: (v) => '${v.toStringAsFixed(1)} °C',
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byTooltip('Vergrößern'), findsOneWidget);
    expect(find.byTooltip('Zoom zurücksetzen'), findsNothing);

    // Tippen auf das Diagramm setzt den Fokus (Tooltip wird gezeichnet).
    await tester.tapAt(tester.getCenter(find.byType(MetricChart)));
    await tester.pump();

    // Hineinzoomen blendet den Zurücksetzen-Button ein …
    await tester.tap(find.byTooltip('Vergrößern'));
    await tester.pump();
    expect(find.byTooltip('Zoom zurücksetzen'), findsOneWidget);

    // … und der Reset stellt den Gesamtverlauf wieder her.
    await tester.tap(find.byTooltip('Zoom zurücksetzen'));
    await tester.pump();
    expect(find.byTooltip('Zoom zurücksetzen'), findsNothing);
    expect(find.byTooltip('Vergrößern'), findsOneWidget);
  });

  testWidgets('Diagramm reagiert auf Maus-Hover und Mausrad', (tester) async {
    final now = DateTime(2026, 12, 26, 12, 0, 0);
    final times = [
      for (var i = 0; i < 60; i++) now.add(Duration(seconds: i * 3)),
    ];
    final values = [for (var i = 0; i < 60; i++) 40 + 8 * math.sin(i / 5)];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildOpenPiTheme(seedColorChoices.first, Brightness.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 640,
              child: MetricChart(
                values: values,
                times: times,
                color: const Color(0xFFEF6C00),
                height: 260,
                valueFormatter: (v) => '${v.toStringAsFixed(1)} °C',
              ),
            ),
          ),
        ),
      ),
    );

    final center = tester.getCenter(find.byType(MetricChart));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: center);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(center + const Offset(80, 10));
    await tester.pump();
    await mouse.moveTo(center + const Offset(-120, -10));
    await tester.pump();

    // Mausrad zoomt hinein und der Reset-Button erscheint.
    await tester.sendEventToBinding(
      PointerScrollEvent(position: center, scrollDelta: const Offset(0, -240)),
    );
    await tester.pump();
    expect(find.byTooltip('Zoom zurücksetzen'), findsOneWidget);
  });
}
