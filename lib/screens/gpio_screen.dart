import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';

class GpioScreen extends StatelessWidget {
  const GpioScreen({super.key, required this.session});

  final PiSession session;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('GPIO'),
        actions: [
          IconButton(
            tooltip: 'Aktualisieren',
            icon: const Icon(Icons.refresh),
            onPressed: () => session.refreshGpio(),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          final model = session.activeProfile?.model ?? 'Raspberry Pi';
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: scheme.errorContainer,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              Icons.grid_view_outlined,
                              color: scheme.onErrorContainer,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'GPIO-Steuerung',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                Text(
                                  model,
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Prüfe zuerst den aktuellen Zustand und wähle dann '
                                  'den genauen Zustand, in den der Pin wechseln soll. '
                                  'Es wird „pinctrl“ auf dem Pi ausgeführt.',
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Sicherheitshinweis',
                            icon: const Icon(Icons.info_outline),
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (context) => AlertDialog(
                                title: const Text('Hinweis'),
                                content: const Text(
                                  'GPIO-Pins sind nicht gegen Fehlbeschaltung geschützt. '
                                  'Schalten nur mit geeigneter Beschaltung (Widerstände, '
                                  'Pegelwandler) und niemals 5-V-Signale an 3,3-V-Pins legen.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(context).pop(),
                                    child: const Text('Verstanden'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Text(
                        'Physischer Header',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const Spacer(),
                      Chip(label: const Text('26-pin')),
                    ],
                  ),
                  const SizedBox(height: 12),
                  GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 2.45,
                    children: [
                      for (final pin in session.pins)
                        _PinTile(
                          pin: pin,
                          onTap: () => _onPinTap(context, pin),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _onPinTap(BuildContext context, GpioPin pin) {
    if (pin.kind != PinKind.gpio || pin.bcm == null) {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Pin ${pin.physical}: ${pin.label}'),
          content: Text(
            pin.kind == PinKind.reserved
                ? 'Dieser Pin ist reserviert (z. B. EEPROM/ID-SD) und wird nicht geschaltet.'
                : '${pin.sublabel}. Dieser Pin ist kein schaltbarer GPIO-Ausgang.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Schließen'),
            ),
          ],
        ),
      );
      return;
    }
    _showPinSheet(context, pin);
  }

  void _showPinSheet(BuildContext context, GpioPin pin) {
    PinState selected = pin.state == PinState.unknown
        ? PinState.input
        : pin.state;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final scheme = Theme.of(context).colorScheme;
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '${pin.label} (BCM ${pin.bcm})',
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Physischer Pin ${pin.physical} · Aktuell: ${pin.stateLabel}',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Neuer Zustand',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<PinState>(
                    segments: const [
                      ButtonSegment(
                        value: PinState.input,
                        icon: Icon(Icons.arrow_downward),
                        label: Text('Input'),
                      ),
                      ButtonSegment(
                        value: PinState.low,
                        icon: Icon(Icons.power_outlined),
                        label: Text('LOW'),
                      ),
                      ButtonSegment(
                        value: PinState.high,
                        icon: Icon(Icons.power),
                        label: Text('HIGH'),
                      ),
                    ],
                    selected: {selected},
                    onSelectionChanged: (s) =>
                        setSheetState(() => selected = s.first),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    selected == PinState.input
                        ? 'Der Pin wird hochohmiger Eingang (pinctrl set ${pin.bcm} ip).'
                        : 'Der Pin wird Ausgang: '
                              '${selected == PinState.high ? '3,3 V (HIGH)' : '0 V (LOW)'} '
                              '(pinctrl set ${pin.bcm} op ${selected == PinState.high ? 'dh' : 'dl'}).',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final navigator = Navigator.of(context);
                      try {
                        await session.setPin(pin, selected);
                        navigator.pop();
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(
                              '${pin.label} auf ${selected.name.toUpperCase()} gesetzt.',
                            ),
                          ),
                        );
                      } catch (e) {
                        messenger.showSnackBar(SnackBar(content: Text('$e')));
                      }
                    },
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    child: const Text('Anwenden'),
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

class _PinTile extends StatelessWidget {
  const _PinTile({required this.pin, required this.onTap});

  final GpioPin pin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg, dotColor) = switch (pin.kind) {
      PinKind.power33 => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
        null,
      ),
      PinKind.power5 => (scheme.errorContainer, scheme.onErrorContainer, null),
      PinKind.ground || PinKind.reserved => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
        null,
      ),
      PinKind.gpio => switch (pin.state) {
        PinState.high => (
          scheme.secondaryContainer,
          scheme.onSecondaryContainer,
          scheme.secondary,
        ),
        PinState.low => (
          scheme.surfaceContainerHigh,
          scheme.onSurface,
          scheme.onSurfaceVariant,
        ),
        _ => (
          scheme.primaryContainer,
          scheme.onPrimaryContainer,
          scheme.primary,
        ),
      },
    };
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '${pin.physical}',
                  style: TextStyle(color: fg.withValues(alpha: 0.6)),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      pin.label,
                      style: TextStyle(color: fg, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      pin.kind == PinKind.gpio
                          ? (pin.state == PinState.unknown
                                ? 'Unbekannt'
                                : pin.stateLabel)
                          : pin.sublabel,
                      style: TextStyle(
                        color: fg.withValues(alpha: 0.75),
                        fontSize: 12,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (dotColor != null)
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
