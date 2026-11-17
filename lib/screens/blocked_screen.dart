import 'package:flutter/material.dart';

import '../services/blocklist_service.dart';
import '../theme.dart';

/// WHAT WILL NEVER PLAY, and the one place to change your mind.
///
/// Blocking happens in the moment, from the song's "…" menu. This is the other
/// half of that: without somewhere to undo it, a block made by accident is
/// permanent and invisible, and the listener is left wondering why a song they
/// like never comes up any more.
class BlockedScreen extends StatefulWidget {
  const BlockedScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const BlockedScreen());

  @override
  State<BlockedScreen> createState() => _BlockedScreenState();
}

class _BlockedScreenState extends State<BlockedScreen> {
  BlocklistService get _list => BlocklistService.instance;

  Future<void> _clearAll() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: AppInk.c700,
        title: const Text('Unblock everything?',
            style: TextStyle(color: Cream.c50)),
        content: const Text(
            'Every song and artist you blocked will be allowed to play again.',
            style: TextStyle(color: Cream.c200)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(false),
              child: const Text('Keep them blocked')),
          TextButton(
              onPressed: () => Navigator.of(c).pop(true),
              child: const Text('Unblock all')),
        ],
      ),
    );
    if (yes != true) return;
    await _list.clear();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppInk.c900,
        appBar: AppBar(
          backgroundColor: AppInk.c900,
          title: const Text('Blocked'),
        ),
        body: SafeArea(
          child: ValueListenableBuilder<int>(
            valueListenable: _list.revision,
            builder: (context, _, __) {
              final songs = _list.songs;
              final artists = _list.artists;
              if (songs.isEmpty && artists.isEmpty) return const _Empty();
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                children: [
                  const Text(
                    'These never play — not in a mix, not on the radio, not '
                    'when a playlist reaches them.',
                    style: TextStyle(
                        color: Cream.c400, fontSize: 13, height: 1.45),
                  ),
                  const SizedBox(height: 18),
                  if (artists.isNotEmpty) ...[
                    const _Heading('Artists'),
                    for (final name in artists)
                      _Row(
                        icon: Icons.person_off_rounded,
                        title: name,
                        subtitle: 'Everything credited to them',
                        onUnblock: () => _list.unblockArtist(name),
                      ),
                    const SizedBox(height: 18),
                  ],
                  if (songs.isNotEmpty) ...[
                    const _Heading('Songs'),
                    for (final song in songs)
                      _Row(
                        icon: Icons.block_rounded,
                        title: song.title.isEmpty ? song.id : song.title,
                        subtitle:
                            song.artist.isEmpty ? 'This song only' : song.artist,
                        onUnblock: () => _list.unblockSong(song.id),
                      ),
                  ],
                  const SizedBox(height: 18),
                  TextButton(
                    onPressed: _clearAll,
                    child: const Text('Unblock everything',
                        style: TextStyle(color: Cream.c400)),
                  ),
                ],
              );
            },
          ),
        ),
      );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: const TextStyle(
              color: Cream.c50, fontSize: 15, fontWeight: FontWeight.w700),
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onUnblock,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onUnblock;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        decoration: BoxDecoration(
          color: AppInk.c600,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(icon, color: Cream.c600, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Cream.c50, fontSize: 14.5),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Cream.c600, fontSize: 12),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onUnblock,
              child: const Text('Unblock',
                  style: TextStyle(color: Gold.c400, fontSize: 13)),
            ),
          ],
        ),
      );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.block_rounded, color: Cream.c600, size: 44),
              SizedBox(height: 14),
              Text(
                'Nothing is blocked',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Cream.c50, fontSize: 17, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 8),
              Text(
                'Tap the "…" beside any song to stop it, or its artist, from '
                'ever playing.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Cream.c400, fontSize: 13.5, height: 1.45),
              ),
            ],
          ),
        ),
      );
}
