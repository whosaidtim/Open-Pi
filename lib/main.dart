import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'notifications.dart';
import 'pi_session.dart';
import 'screens/alerts_screen.dart';
import 'screens/connect_screen.dart';
import 'screens/cron_screen.dart';
import 'screens/device_screen.dart';
import 'screens/files_screen.dart';
import 'screens/gpio_screen.dart';
import 'screens/activity_log_screen.dart';
import 'screens/more_screen.dart';
import 'screens/processes_screen.dart';
import 'screens/services_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/terminal_screen.dart';
import 'theme.dart';

void main() {
  runApp(const OpenPiApp());
}

class OpenPiApp extends StatefulWidget {
  const OpenPiApp({super.key});

  @override
  State<OpenPiApp> createState() => _OpenPiAppState();
}

class _OpenPiAppState extends State<OpenPiApp> {
  final PiSession _session = PiSession();
  final AlertNotifications _notifications = AlertNotifications();
  ThemeMode _themeMode = ThemeMode.system;
  Color _seedColor = seedColorChoices.first;

  @override
  void initState() {
    super.initState();
    _session.onAlertCreated = (alert) =>
        unawaited(_notifications.showAlert(alert));
    unawaited(_session.loadPersisted());
    unawaited(_notifications.initialize());
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  void _openSettings(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          session: _session,
          themeMode: _themeMode,
          seedColor: _seedColor,
          onThemeModeChanged: (mode) => setState(() => _themeMode = mode),
          onSeedChanged: (color) => setState(() => _seedColor = color),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Open Pi',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: buildOpenPiTheme(_seedColor, Brightness.light),
      darkTheme: buildOpenPiTheme(_seedColor, Brightness.dark),
      home: ListenableBuilder(
        listenable: _session,
        builder: (context, _) {
          if (!_session.isConnected) {
            return ConnectScreen(
              session: _session,
              onOpenSettings: () => _openSettings(context),
            );
          }
          return _OpenPiShell(
            session: _session,
            onOpenSettings: () => _openSettings(context),
          );
        },
      ),
    );
  }
}

class _OpenPiShell extends StatefulWidget {
  const _OpenPiShell({required this.session, required this.onOpenSettings});

  final PiSession session;
  final VoidCallback onOpenSettings;

  @override
  State<_OpenPiShell> createState() => _OpenPiShellState();
}

class _OpenPiShellState extends State<_OpenPiShell> {
  int _page = 0;

  // Seitenreihenfolge:
  // 0 Gerät, 1 Dienste, 2 Alarme, 3 Terminal, 4 Dateien,
  // 5 GPIO (nur als Route), 6 Aufgaben, 7 Prozesse, 8 Mehr
  static const _titles = [
    'Gerät',
    'Dienste',
    'Alarme',
    'Terminal',
    'Dateien',
    'GPIO',
    'Geplante Aufgaben',
    'Aktive Prozesse',
    'Mehr',
  ];

  PiSession get session => widget.session;

  void _openGpio() {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => GpioScreen(session: session)));
  }

  void _openActivity() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ActivityLogScreen(session: session)),
    );
  }

  void _switchProfile(PiProfile? profile) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ConnectScreen(
          session: session,
          initialProfile: profile,
          onOpenSettings: widget.onOpenSettings,
        ),
      ),
    );
  }

  String get _healthLabel {
    final t = session.telemetry;
    if (t == null) return 'Verbinde…';
    for (final m in MetricType.values) {
      final v = t.valueFor(m);
      if (v != null && v >= m.criticalThreshold) return 'Kritisch';
    }
    for (final m in MetricType.values) {
      final v = t.valueFor(m);
      if (v != null && v >= m.warningThreshold) return 'Eingeschränkt';
    }
    return 'Gesund';
  }

  Widget _buildTitle(BuildContext context) {
    if (_page == 0) {
      final scheme = Theme.of(context).colorScheme;
      final color = switch (_healthLabel) {
        'Kritisch' => scheme.error,
        'Eingeschränkt' => const Color(0xFFEF6C00),
        _ => const Color(0xFF2E7D32),
      };
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline, size: 17, color: color),
            const SizedBox(width: 6),
            Text(
              _healthLabel,
              style: TextStyle(
                color: scheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }
    return Text(_titles[_page]);
  }

  Widget _bellButton(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final unread = session.unreadAlerts;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        IconButton(
          tooltip: 'Alarme',
          icon: const Icon(Icons.notifications_none_outlined),
          onPressed: () => setState(() => _page = 2),
        ),
        if (unread > 0)
          Positioned(
            top: 6,
            right: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              constraints: const BoxConstraints(minWidth: 17, minHeight: 17),
              decoration: BoxDecoration(
                color: scheme.error,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '$unread',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: scheme.onError,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      DeviceScreen(
        session: session,
        onOpenGpio: _openGpio,
        onSwitchProfile: _switchProfile,
      ),
      ServicesScreen(session: session),
      AlertsScreen(session: session),
      TerminalScreen(session: session),
      FilesScreen(session: session),
      // Index 5 wird nur als Route (GPIO) geöffnet, hat hier einen
      // Platzhalter, damit die Rail-/Stack-Indizes stabil bleiben.
      const SizedBox.shrink(),
      CronScreen(session: session),
      ProcessesScreen(session: session),
      MoreScreen(
        onOpenGpio: _openGpio,
        onOpenCron: () => setState(() => _page = 6),
        onOpenProcesses: () => setState(() => _page = 7),
        onOpenActivity: _openActivity,
      ),
    ];

    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 700;
            final destinations = <NavigationDestination>[
              const NavigationDestination(
                icon: Icon(Icons.grid_view_outlined),
                selectedIcon: Icon(Icons.grid_view),
                label: 'Gerät',
              ),
              const NavigationDestination(
                icon: Icon(Icons.view_list_outlined),
                selectedIcon: Icon(Icons.view_list),
                label: 'Dienste',
              ),
              const NavigationDestination(
                icon: Icon(Icons.warning_amber_outlined),
                selectedIcon: Icon(Icons.warning_amber),
                label: 'Alarme',
              ),
              const NavigationDestination(
                icon: Icon(Icons.terminal_outlined),
                selectedIcon: Icon(Icons.terminal),
                label: 'Terminal',
              ),
              const NavigationDestination(
                icon: Icon(Icons.folder_outlined),
                selectedIcon: Icon(Icons.folder),
                label: 'Dateien',
              ),
              const NavigationDestination(
                icon: Icon(Icons.schedule_outlined),
                selectedIcon: Icon(Icons.schedule),
                label: 'Aufgaben',
              ),
              const NavigationDestination(
                icon: Icon(Icons.monitor_heart_outlined),
                selectedIcon: Icon(Icons.monitor_heart),
                label: 'Prozesse',
              ),
            ];

            NavigationDestination navDest(NavigationDestination d) => d;

            final appBar = AppBar(
              leading: Padding(
                padding: const EdgeInsets.only(left: 10),
                child: IconButton.filledTonal(
                  tooltip: 'Einstellungen',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: widget.onOpenSettings,
                ),
              ),
              title: _buildTitle(context),
              actions: [_bellButton(context), const SizedBox(width: 8)],
            );

            if (!wide) {
              // Mobile Navigation: 5 Hauptziele + „Mehr“ (Material You).
              final mobileIndex = _page <= 4 ? _page : 5;
              return Scaffold(
                appBar: appBar,
                body: IndexedStack(index: _page, children: pages),
                bottomNavigationBar: NavigationBar(
                  selectedIndex: mobileIndex,
                  onDestinationSelected: (index) {
                    setState(() => _page = index == 5 ? 8 : index);
                  },
                  destinations: [
                    ...destinations.take(5).map(navDest),
                    const NavigationDestination(
                      icon: Icon(Icons.apps_outlined),
                      selectedIcon: Icon(Icons.apps),
                      label: 'Mehr',
                    ),
                  ],
                ),
              );
            }

            // Breite Layouts (Tablet/Windows): Navigation Rail.
            // Seiten-Indizes: 6 = Aufgaben, 7 = Prozesse, 8 = Mehr.
            // Rail-Indizes:   5 = Aufgaben, 6 = Prozesse.
            final railIndex = switch (_page) {
              6 => 5,
              7 => 6,
              8 => 0,
              _ => _page,
            };
            const railToPage = [0, 1, 2, 3, 4, 6, 7];
            return Scaffold(
              appBar: appBar,
              body: Row(
                children: [
                  NavigationRail(
                    extended: constraints.maxWidth >= 1200,
                    selectedIndex: railIndex,
                    labelType: constraints.maxWidth >= 1200
                        ? NavigationRailLabelType.none
                        : NavigationRailLabelType.all,
                    onDestinationSelected: (index) =>
                        setState(() => _page = railToPage[index]),
                    destinations: destinations
                        .map(
                          (d) => NavigationRailDestination(
                            icon: d.icon,
                            selectedIcon: d.selectedIcon,
                            label: Text(d.label),
                          ),
                        )
                        .toList(),
                    trailing: Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: IconButton.filledTonal(
                            tooltip: 'GPIO-Steuerung',
                            icon: const Icon(Icons.grid_view_outlined),
                            onPressed: _openGpio,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: IndexedStack(index: _page, children: pages),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
