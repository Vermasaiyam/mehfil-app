import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/why_mehfil.dart';

/// About Mehfil — how it works, the honest answers, and a way to get in touch.
/// The website's About + FAQ + Footer, on one calm screen.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static Route<void> route() => MaterialPageRoute(
      settings: const RouteSettings(name: 'about'),
      builder: (_) => const AboutScreen());

  static const _cards = [
    ('Your playlist, start to finish',
        'Paste a link from YouTube, Spotify, Apple Music, JioSaavn, Gaana or Deezer. It plays in order, all the way through — no suggestions, nothing pulling you off course.'),
    ('One screen, and that is all',
        'No sign-up needed, nothing to pay, no feed to fall into. Just the song that is playing, the words if you want them, and the controls you actually reach for.'),
    ('Made for a patchy signal',
        'If a song does stop, it carries on from where you were instead of starting the track again. The music keeps going.'),
    ('Keeps playing when you look away',
        'The song and its artwork show on your lock screen, and your headphone buttons work — it keeps going while you use something else.'),
    ('Listen, or watch',
        'Every song plays as audio, and the ones with a video can be watched full-screen — then the moment you leave, the sound hands back to audio and carries on.'),
    ('Save a whole playlist, for offline',
        'Download a full list in one go and play it with no signal — on a flight, underground, anywhere. Free, no account needed.'),
    ('Play together, in a jam',
        'Start a room, read out the code, and every phone that joins hears the same song at the same second.'),
  ];

  static const _faqs = [
    ('Does it remove ads?',
        'No, and we would rather say so. Mehfil does not block anything. Most songs play from a plain audio file, which carries no ads at all; the few only available as a video play that way instead, and those can carry whatever the video carries.'),
    ('Can I listen to my Spotify or Apple Music playlists?',
        'Yes — Spotify, Apple Music, JioSaavn, Gaana and Deezer. The music does not come from them; Mehfil reads your playlist (the song names and artists), finds each song, and plays it. You do not need an account with any of them.'),
    ('Will it keep playing when I lock my phone?',
        'Yes. The song, artwork and controls appear on your lock screen, and your headphone buttons work. It holds playback for as long as something is playing, and lets go the moment you pause.'),
    ('Is there a limit to how many songs it plays?',
        'A very long playlist is fine. If songs are ever left out, Mehfil says so on the queue rather than quietly dropping them.'),
    ('Do the lyrics follow along?',
        'When lyrics are available, each line lights up as it is sung, and you can tap a line to jump there. Some songs have none, and a few are untimed — those appear as plain text.'),
    ('Why did a song get skipped?',
        'Less often than it used to. If a song will not play one way, Mehfil tries it another before giving up. One that is genuinely unavailable — taken down, private, or blocked in your country — is passed over rather than sat on, and the queue carries on.'),
    ('Do I need an account? Does it cost anything?',
        'No to both. The playlists you save stay on your own device; signing in only makes them follow you across your devices.'),
  ];

  static const _links = [
    ('Email', 'vermasaiyam9@gmail.com', 'mailto:vermasaiyam9@gmail.com'),
    ('GitHub', '@Vermasaiyam', 'https://github.com/Vermasaiyam'),
    ('Portfolio', 'saiyam05.vercel.app', 'https://saiyam05.vercel.app/'),
    ('LinkedIn', 'saiyam05', 'https://www.linkedin.com/in/saiyam05/'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppInk.c900,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('About Mehfil',
            style: TextStyle(color: Cream.c50, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
        iconTheme: const IconThemeData(color: Cream.c200),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
        children: [
          _eyebrow('Why Mehfil'),
          const SizedBox(height: 12),
          const WhyMehfil(),
          const SizedBox(height: 24),
          _eyebrow('How it works'),
          const SizedBox(height: 12),
          for (final c in _cards) ...[
            GlassPanel(
              radius: 16,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.$1,
                      style: const TextStyle(
                          color: Cream.c50, fontSize: 17, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(c.$2,
                      style: const TextStyle(color: Cream.c200, fontSize: 13, height: 1.5)),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 18),
          _eyebrow('Questions'),
          const SizedBox(height: 6),
          for (final f in _faqs)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                iconColor: Gold.c400,
                collapsedIconColor: Cream.c600,
                tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                title: Text(f.$1, style: const TextStyle(color: Cream.c50, fontSize: 14.5)),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(f.$2,
                        style: const TextStyle(color: Cream.c400, fontSize: 13, height: 1.55)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 24),
          Center(
            child: OutlinedButton.icon(
              onPressed: () => SharePlus.instance.share(ShareParams(
                  text: 'Mehfil — play any playlist, start to finish, with background audio. ${AppConfig.backendUrl}')),
              icon: const Icon(Icons.ios_share_rounded, size: 16, color: Cream.c200),
              label: const Text('Share Mehfil', style: TextStyle(color: Cream.c200)),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.white24),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: const StadiumBorder(),
              ),
            ),
          ),
          const SizedBox(height: 28),
          _eyebrow('Get in touch'),
          const SizedBox(height: 4),
          Text('Saiyam Verma',
              style: TextStyle(color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          for (final l in _links)
            InkWell(
              onTap: () => launchUrl(Uri.parse(l.$3), mode: LaunchMode.externalApplication),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Row(
                  children: [
                    SizedBox(
                        width: 78,
                        child: Text(l.$1,
                            style: TextStyle(color: Cream.c600, fontSize: 12.5))),
                    Text(l.$2, style: TextStyle(color: Gold.c400, fontSize: 13.5)),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 24),
          Text(
            'Mehfil plays playlists you already have. It is not connected to, or endorsed by, YouTube or Spotify.',
            style: TextStyle(color: Cream.c600, fontSize: 11, height: 1.5),
          ),
          const SizedBox(height: 16),
          const _VersionLine(),
        ],
        ),
      ),
    );
  }

  Widget _eyebrow(String text) => Text(text.toUpperCase(),
      style: TextStyle(color: Gold.c400.withValues(alpha: 0.7), fontSize: 10.5, letterSpacing: 3));
}

/// The build's version + number, read from the package at runtime.
class _VersionLine extends StatelessWidget {
  const _VersionLine();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, snap) {
        final v = snap.data;
        final text = v == null ? 'Mehfil' : 'Mehfil v${v.version} (${v.buildNumber})';
        return Text(text,
            style: TextStyle(color: Cream.c600.withValues(alpha: 0.7), fontSize: 11));
      },
    );
  }
}
