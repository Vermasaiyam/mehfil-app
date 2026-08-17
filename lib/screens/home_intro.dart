import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/greeting.dart';
import '../services/stations_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/offline_dialog.dart';

/// The scrolling part of the landing: a rotating line about listening, and — if
/// the console has set any — a few one-tap stations. The greeting and clock sit
/// above it, in the fixed header.
class HomeIntro extends StatelessWidget {
  const HomeIntro({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
      children: const [
        _QuoteLine(),
        _Stations(),
      ],
    );
  }
}

/// A live clock — big serif time and a date line, from the listener's own
/// device, the way the website's top bar reads. Ticks to the minute.
class Clock extends StatefulWidget {
  const Clock({super.key});
  @override
  State<Clock> createState() => _ClockState();
}

class _ClockState extends State<Clock> {
  Timer? _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static const _days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  static const _months = [
    'JANUARY', 'FEBRUARY', 'MARCH', 'APRIL', 'MAY', 'JUNE',
    'JULY', 'AUGUST', 'SEPTEMBER', 'OCTOBER', 'NOVEMBER', 'DECEMBER',
  ];

  @override
  Widget build(BuildContext context) {
    final h24 = _now.hour;
    final h = h24 % 12 == 0 ? 12 : h24 % 12;
    final m = _now.minute.toString().padLeft(2, '0');
    final ampm = h24 < 12 ? 'am' : 'pm';
    final date =
        '${_days[_now.weekday - 1]} · ${_now.day} ${_months[_now.month - 1]}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichText(
          text: TextSpan(
            children: [
              TextSpan(
                text: '$h:$m',
                style: const TextStyle(
                    color: Cream.c50, fontSize: 38, fontFamily: 'Georgia', height: 1),
              ),
              TextSpan(
                text: ' $ampm',
                style: TextStyle(
                    color: Cream.c400, fontSize: 18, fontFamily: 'Georgia', height: 1),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(date,
            style: TextStyle(
                color: Gold.c400.withValues(alpha: 0.85),
                fontSize: 10.5,
                letterSpacing: 2)),
      ],
    );
  }
}

/// The greeting from your own clock — reused in the home header.
class GreetingLine extends StatefulWidget {
  const GreetingLine({super.key});
  @override
  State<GreetingLine> createState() => _GreetingLineState();
}

class _GreetingLineState extends State<GreetingLine> {
  late Greeting _g;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _read();
    // Re-read every minute so an evening turning to night, or midnight passing,
    // does not leave yesterday's greeting up.
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _read());
  }

  void _read() {
    final now = DateTime.now();
    setState(() => _g = greetingFor(now, now.hour));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_g.hello,
            style: const TextStyle(
                color: Cream.c50, fontSize: 21, fontFamily: 'Georgia')),
        const SizedBox(height: 4),
        Text(_g.line,
            style: const TextStyle(color: Cream.c400, fontSize: 12.5, height: 1.4)),
      ],
    );
  }
}

class _QuoteLine extends StatefulWidget {
  const _QuoteLine();
  @override
  State<_QuoteLine> createState() => _QuoteLineState();
}

class _QuoteLineState extends State<_QuoteLine> {
  int _at = 0;
  int _roll = 3; // seeds the first shuffle without Math.random at construction
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _at = DateTime.now().second % quotes.length;
    _timer = Timer.periodic(const Duration(seconds: 9), (_) => _shuffle());
  }

  void _shuffle() {
    _roll = (_roll * 7 + 3) % (quotes.length - 1); // cheap changing index
    setState(() => _at = nextQuote(_at, _roll));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = quotes[_at];
    return GestureDetector(
      onTap: _shuffle,
      child: Column(
        children: [
          Text(
            q.text,
            textAlign: TextAlign.center,
            style: TextStyle(
                color: Cream.c200,
                fontSize: 15,
                height: q.hi ? 1.8 : 1.5,
                fontFamily: 'Georgia'),
          ),
          if (q.who != null) ...[
            const SizedBox(height: 6),
            Text('— ${q.who}',
                style: const TextStyle(color: Cream.c600, fontSize: 12)),
          ],
        ],
      ),
    );
  }
}

class _Stations extends StatefulWidget {
  const _Stations();
  @override
  State<_Stations> createState() => _StationsState();
}

class _StationsState extends State<_Stations> {
  late final Future<List<Station>> _future = StationsService().fetch();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Station>>(
      future: _future,
      builder: (context, snap) {
        final stations = snap.data ?? const <Station>[];
        if (stations.isEmpty) return const SizedBox.shrink();
        final c = context.read<PlayerController>();
        return Padding(
          padding: const EdgeInsets.only(top: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Start with one of these',
                  style: TextStyle(color: Cream.c600, fontSize: 12)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in stations)
                    GestureDetector(
                      onTap: () {
                        if (blockedOffline(context,
                            'Stations load fresh from the internet — connect to play one.')) {
                          return;
                        }
                        c.open(s.list);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppInk.c700,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(s.title,
                                style: const TextStyle(
                                    color: Cream.c50, fontSize: 13)),
                            if (s.subtitle != null)
                              Text(s.subtitle!,
                                  style: const TextStyle(
                                      color: Cream.c400, fontSize: 11)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
