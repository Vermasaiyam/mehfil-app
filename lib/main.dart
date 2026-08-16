import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'screens/home_screen.dart';
import 'services/audio_handler.dart';
import 'services/security_service.dart';
import 'services/settings_service.dart';
import 'state/player_controller.dart';
import 'theme.dart';

late final MehfilAudioHandler audioHandler;
final SettingsService settings = SettingsService();

Future<void> main() async {
  // Catch anything that escapes so a stray error never becomes a blank screen.
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      if (kDebugMode) debugPrint('Mehfil error: ${details.exception}');
    };

    await settings.load();
    // Integrity check runs in the background; the UI reads the result later and
    // only ever shows a dismissible notice.
    unawaited(SecurityService.check());

    audioHandler = await AudioService.init(
      builder: () => MehfilAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'ai.mehfil.audio',
        androidNotificationChannelName: 'Mehfil playback',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );

    runApp(const MehfilApp());
  }, (error, stack) {
    if (kDebugMode) debugPrint('Mehfil uncaught: $error');
  });
}

class MehfilApp extends StatelessWidget {
  const MehfilApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => PlayerController(audioHandler)),
        ChangeNotifierProvider.value(value: settings),
      ],
      child: MaterialApp(
        title: 'Mehfil',
        debugShowCheckedModeBanner: false,
        theme: mehfilTheme(),
        home: const HomeScreen(),
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          final set = context.watch<SettingsService>();

          // Cap the text scale: a huge OS font size (or Display-size setting)
          // otherwise overflows rows and buttons. Device scale is clamped, then
          // the listener's own Normal/Large/Larger step applies on top, bounded
          // again — mirrors ecommerce_app's clamped scaling.
          final deviceScale = mq.textScaler.scale(1.0);
          final finalScale = set.effectiveScale(deviceScale);

          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(finalScale)),
            child: child ?? const SizedBox.shrink(),
          );
        },
      ),
    );
  }
}
