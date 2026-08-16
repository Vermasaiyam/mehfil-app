import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/greeting.dart';
import '../services/stations_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// The landing look when nothing is playing: a greeting from your own clock, a
/// line about listening that changes on its own, and — if the console has set
/// any — a few one-tap stations. The website's hero, quietly.
class HomeIntro extends StatelessWidget {
  const HomeIntro({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
      children: const [
        _GreetingLine(),
        SizedBox(height: 20),
        Text(
          'Paste a link from YouTube, Spotify, Apple Music, JioSaavn, Gaana or Deezer — or just search for a song.\n\nIt plays start to finish, and keeps playing when you lock your phone.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Cream.c400, height: 1.6, fontSize: 15),
        ),
        SizedBox(height: 24),
        _QuoteLine(),
        _Stations(),
      ],
    );
  }
}

class _GreetingLine extends StatefulWidget {
  const _GreetingLine();
  @override
  State<_GreetingLine> createState() => _GreetingLineState();
}

class _GreetingLineState extends State<_GreetingLine> {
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
      children: [
        Text(_g.hello,
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: Cream.c50, fontSize: 22, fontFamily: 'Georgia')),
        const SizedBox(height: 6),
        Text(_g.line,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Cream.c400, fontSize: 13, height: 1.4)),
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
                      onTap: () => c.open(s.list),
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
