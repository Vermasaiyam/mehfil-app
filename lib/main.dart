import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'screens/home_screen.dart';
import 'services/audio_handler.dart';
import 'state/player_controller.dart';
import 'theme.dart';

late final MehfilAudioHandler audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Registers the foreground service + MediaSession. Everything about
  // background playback and lock-screen controls flows from this being set up
  // before the first frame.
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
}

class MehfilApp extends StatelessWidget {
  const MehfilApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => PlayerController(audioHandler),
      child: MaterialApp(
        title: 'Mehfil',
        debugShowCheckedModeBanner: false,
        theme: mehfilTheme(),
        home: const HomeScreen(),
      ),
    );
  }
}
