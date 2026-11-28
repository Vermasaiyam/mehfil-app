import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../services/deep_link_service.dart' show openLink;
import '../services/device_id.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/why_mehfil.dart';
import 'playlist_share_sheet.dart';

/// About Mehfil — how it works, the honest answers, and a way to get in touch.
/// The website's About + FAQ + Footer, on one calm screen.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static Route<void> route() => MaterialPageRoute(
      settings: const RouteSettings(name: 'about'),
      builder: (_) => const AboutScreen());

  static const _cards = [
    ('Your playlist, start to finish',
        'Paste a playlist link — Spotify, Apple Music, Gaana, Deezer and more. It plays in order, all the way through — no suggestions, nothing pulling you off course.'),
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
    ('Are there ads between songs?',
        'No — Mehfil plays one song straight into the next with nothing in between, and shows no advertising of its own. Most songs play from a plain audio file that carries no ads at all; only the few available solely as a video carry whatever that video carries.'),
    ('Can I listen to my Spotify or Apple Music playlists?',
        'Yes — Spotify, Apple Music, Gaana and Deezer. Paste the link and it plays your playlist start to finish. You do not need an account with any of them.'),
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

  /// EVERY LINE HERE WAS CHECKED AGAINST THE CODE, not written from memory of
  /// what the app is meant to do. Where the honest answer is unflattering —
  /// Google sees your playback, nobody has audited any of this — it is on the
  /// screen rather than left out: that is the half people are actually trying
  /// to find out, and omitting it is what makes a privacy notice worthless.
  ///
  /// The website carries the same text at /privacy. Change both together.
  static const _privacy = [
    ('Nothing about you is sold',
        'Mehfil makes no money. There is no advertising, no analytics product to sell and no investor expecting either — which is the real reason this list is short, rather than any promise of virtue.'),
    ('Your library lives on this phone',
        'Saved playlists, downloads, where you stopped in a song and everything cached are stored on the phone itself. Nothing is copied anywhere unless you sign in, and uninstalling takes all of it with you.'),
    ('Signing in is optional',
        'Signed out, Mehfil has no idea who you are. Signed in, it stores your saved playlists, your listening totals, a name for each of your devices and your text-size setting — so your library appears on your other phone. That is the whole list.'),
    ('Playing music means those services see you',
        'Mehfil hosts no music: audio and video come from third-party services, which receive the request, your IP address and which song. No player can honestly claim otherwise. Artwork loads straight from Spotify, Apple, Gaana or Deezer too, so those companies see the same.'),
    ('Your rough area, to pick songs for you',
        'When you open Mehfil, the country, state and city your internet connection appears to be in are used to choose songs popular around you, and, if you allow notifications, to send you news meant for your area. It is a rough guess from your connection, not your exact position — Mehfil never asks for your location and never reads your GPS. The area is not stored on our side and is not tied to who you are.'),
    ('What the usage events contain',
        'Counts and category names — that a playlist of 42 songs loaded, that an import happened, that an error had a particular code. Never a song title, a search, or a link you pasted.'),
    ('The permissions, and why',
        'Internet; a foreground service so playback survives you leaving the app; notifications, which is what puts the controls on your lock screen; a wake lock while something plays; and permission to install its own updates. It never asks for contacts, location, the microphone, the camera or your files.'),
    ('Nobody independent has audited this',
        'All of the above is written by the person who built it, and no outside party has verified any of it — so weigh it accordingly. What is offered instead is that the source is public and every claim here matches code you can read. If you check and find something wrong, write in and the correction goes up.'),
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
          _eyebrow('What you get'),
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
          const SizedBox(height: 26),
          _eyebrow('Privacy'),
          const SizedBox(height: 6),
          Text(
            'Short version: there is no database of what you listen to, nothing '
            'about you is sold, and there is no advertising. The longer version, '
            'including the parts that are not flattering:',
            style: TextStyle(color: Cream.c400, fontSize: 13, height: 1.55),
          ),
          const SizedBox(height: 10),
          for (final p in _privacy)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                iconColor: Gold.c400,
                collapsedIconColor: Cream.c600,
                tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                title: Text(p.$1, style: const TextStyle(color: Cream.c50, fontSize: 14.5)),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(p.$2,
                        style: const TextStyle(color: Cream.c400, fontSize: 13, height: 1.55)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          // Both legal pages live on the website, so there is one copy of each
          // to keep true rather than two that drift. Wrapped so they stack
          // instead of overflowing at large text sizes.
          Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              children: [
                TextButton(
                  onPressed: () =>
                      openLink('https://mehfilmusic.vercel.app/privacy'),
                  child: Text('Read the full privacy page',
                      style: TextStyle(color: Gold.c400, fontSize: 13)),
                ),
                TextButton(
                  onPressed: () =>
                      openLink('https://mehfilmusic.vercel.app/terms'),
                  child: Text('Terms of use',
                      style: TextStyle(color: Gold.c400, fontSize: 13)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Center(
            child: OutlinedButton.icon(
              onPressed: () => showAppShareSheet(context),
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
              onTap: () => openLink(l.$3),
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
            'Mehfil plays playlists you already have. It is not connected to, or endorsed by, any music service.',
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

/// The build's version + number, read from the package at runtime, and the
/// short install id a crash report is filed under — so "it crashed on my
/// phone" can be matched to its Crashlytics report (Users → that id).
class _VersionLine extends StatelessWidget {
  const _VersionLine();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<String>>(
      future: Future.wait([
        PackageInfo.fromPlatform().then((p) => p.version),
        DeviceId.get(),
      ]),
      builder: (context, snap) {
        final v = snap.data;
        // Only the first 8 characters of the device id, and only as many as
        // there are — a short id must not take the About screen down with it.
        final id = v == null ? '' : v[1];
        final text =
            v == null ? 'Mehfil' : 'Mehfil v${v[0]} · device ${id.substring(0, min(8, id.length))}';
        return Text(text,
            style: TextStyle(color: Cream.c600.withValues(alpha: 0.7), fontSize: 11));
      },
    );
  }
}
