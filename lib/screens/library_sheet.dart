import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../nav.dart';
import '../services/library_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/branded_footer.dart';
import '../widgets/artist_row.dart';
import '../widgets/auto_playlists.dart';
import '../widgets/connectors.dart';
import '../widgets/taste_shelf.dart';
import '../widgets/song_search.dart';
import 'home_intro.dart' show PlaylistCard;
import 'playlist_share_sheet.dart';

/// Opens the library as a bottom sheet — every saved playlist plus the add
/// options — so "Change playlist" from the player can pick another or add one
/// without leaving. The website's Change-playlist button opens the same list.
Future<void> showChangePlaylistSheet(BuildContext context, PlayerController c) {
  return openOnce(
    'change-playlist',
    () => showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ChangeNotifierProvider.value(
        value: c,
        child: const _ChangePlaylistSheet(),
      ),
    ),
  );
}

class _ChangePlaylistSheet extends StatelessWidget {
  const _ChangePlaylistSheet();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.88,
        child: Container(
          decoration: const BoxDecoration(
            color: AppInk.c800,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 14, 20, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Change playlist',
                      style: TextStyle(color: Cream.c50, fontSize: 20, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                ),
              ),
              // Opening a list closes the sheet, landing back on the player.
              Expanded(child: LibraryBody(onOpen: () => Navigator.of(context).maybePop())),
            ],
          ),
        ),
      ),
    );
  }
}

/// The library, as a tab body: search your songs, bring a channel's playlists,
/// and every saved playlist (auto-saved as you play), pinned-first. Scrolls on
/// its own so it drops straight into a tab.
class LibraryBody extends StatelessWidget {
  const LibraryBody({super.key, this.onOpen});

  /// Called after a saved list is opened (e.g. to show the full player).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final lists = c.savedLists;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        const SongSearch(),
        const SizedBox(height: 16),
        const Connectors(),
        const Divider(color: Colors.white10, height: 32),
        Row(
          children: [
            Text('Your playlists',
                style: TextStyle(color: Cream.c400, fontSize: 12, letterSpacing: 0.5)),
            const Spacer(),
            // Share the WHOLE library in one link — whoever opens it copies every
            // playlist in one go. Hidden when there is nothing to share.
            if (lists.isNotEmpty)
              TextButton.icon(
                onPressed: () => showAllPlaylistsShareSheet(context),
                icon: const Icon(Icons.ios_share_rounded, color: Gold.c400, size: 16),
                label: Text('Share all',
                    style: TextStyle(color: Gold.c400, fontSize: 12.5)),
                style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        if (lists.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Text(
              'Playlists you open are saved here automatically. Pin the ones you love to the top.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Cream.c600, height: 1.5),
            ),
          )
        else
          // The SAME expandable card Home uses, so the playlist "dropdown" —
          // open to reveal its songs, play/queue/remove each, Share/Export — is
          // identical here. The Library keeps its pin/rename/remove menu via the
          // card's trailingMenu slot.
          for (final l in lists)
            PlaylistCard(
              list: l,
              onOpen: onOpen,
              trailingMenu: PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, color: Cream.c600, size: 20),
                color: AppInk.c700,
                onSelected: (v) {
                  switch (v) {
                    case 'share':
                      // The same Spotify-style share card (with the Card/Story
                      // toggle) the playlist detail screen uses.
                      showPlaylistShareSheet(context, l);
                    case 'pin':
                      c.togglePin(l.id);
                    case 'rename':
                      _rename(context, c, l);
                    case 'remove':
                      c.removeSaved(l.id);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                      value: 'share', child: Text('Share', style: TextStyle(color: Cream.c50))),
                  PopupMenuItem(
                      value: 'pin',
                      child: Text(l.pinned ? 'Unpin' : 'Pin to top',
                          style: const TextStyle(color: Cream.c50))),
                  const PopupMenuItem(
                      value: 'rename', child: Text('Rename', style: TextStyle(color: Cream.c50))),
                  const PopupMenuItem(
                      value: 'remove', child: Text('Remove', style: TextStyle(color: Cream.c50))),
                ],
              ),
            ),
        // Recommendations fill the library too — so it's never a dead end, even
        // with no playlists yet. Each shelf hides itself when it has nothing.
        // The artist circles lead: habits first, then taste, then a genre
        // fallback, so some artists show even with nothing played.
        const ArtistRow(),
        // The auto-made playlists — mixes per artist, playlists per genre.
        const DailyMixesRow(),
        const RecommendedPlaylistsRow(),
        const TasteShelf(),
        const ArtistShelves(),
        // The same sign-off the home feed ends on — the Library scrolls just as
        // far and used to stop on nothing, which reads as a list cut short.
        const BrandedFooter(message: 'Everything you have saved, in one place.'),
      ],
    );
  }

  void _rename(BuildContext context, PlayerController c, SavedList l) {
    if (tappedTwice('rename')) return; // ignore a double-tap
    final input = TextEditingController(text: l.label);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppInk.c800,
        title: const Text('Rename', style: TextStyle(color: Cream.c50, fontSize: 18)),
        content: TextField(
          controller: input,
          autofocus: true,
          style: const TextStyle(color: Cream.c50),
          decoration: InputDecoration(
            filled: true,
            fillColor: AppInk.c700,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('Cancel', style: TextStyle(color: Cream.c400)),
          ),
          FilledButton(
            onPressed: () {
              final name = input.text.trim();
              if (name.isEmpty) return;
              c.renameSaved(l.id, name);
              Navigator.of(context).pop();
            },
            style: FilledButton.styleFrom(backgroundColor: Cream.c50, foregroundColor: AppInk.c900),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
