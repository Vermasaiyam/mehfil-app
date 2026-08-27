import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../nav.dart';
import '../services/library_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/connectors.dart';
import '../widgets/offline_block.dart';
import '../widgets/offline_dialog.dart';
import '../widgets/song_search.dart';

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
        Text('Your playlists',
            style: TextStyle(color: Cream.c400, fontSize: 12, letterSpacing: 0.5)),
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
          for (final l in lists) _tile(context, c, l),
      ],
    );
  }

  Widget _tile(BuildContext context, PlayerController c, SavedList l) {
    // The running playlist: gold title, a Pause over its art, and a tap toggles
    // play/pause rather than reopening it.
    final active = c.currentListId == l.id;
    // The list's own cover, or its first song's when it has none — a synced list
    // or a mix arrives without an artUrl, exactly as Home's playlist card does,
    // so the Library shows real covers instead of a music-note for every one.
    final art = (l.artUrl != null && l.artUrl!.isNotEmpty)
        ? l.artUrl!
        : (l.tracks.isNotEmpty ? l.tracks.first.thumbnail : null);
    final cover = (art == null || art.isEmpty)
        ? Container(width: 48, height: 48, color: AppInk.c600, child: Icon(Icons.music_note, color: Gold.c400.withValues(alpha: 0.5), size: 20))
        : CachedNetworkImage(
            imageUrl: art,
            width: 48,
            height: 48,
            fit: BoxFit.cover,
            errorWidget: (_, __, ___) => Container(width: 48, height: 48, color: AppInk.c600),
          );
    return OfflineBlock(
      blocked: c.offlineRestricted && !c.listPlayableOffline(l),
      message: 'Only your downloads play offline.',
      child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      onTap: () {
        if (active) {
          c.toggle();
          return;
        }
        // A synced list with no local tracks needs the network to load.
        if (l.tracks.isEmpty &&
            blockedOffline(context,
                "This playlist isn't on this device yet — connect once to load it.")) {
          return;
        }
        c.openSaved(l);
        onOpen?.call();
      },
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Stack(
            fit: StackFit.expand,
            children: [
              cover,
              if (active)
                Container(
                  color: Colors.black.withValues(alpha: 0.45),
                  child: Icon(c.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: Gold.c400, size: 24),
                ),
            ],
          ),
        ),
      ),
      title: Row(
        children: [
          if (l.pinned) ...[
            Icon(Icons.push_pin, color: Gold.c400, size: 13),
            const SizedBox(width: 5),
          ],
          Expanded(
            child: Text(l.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: active ? Gold.c400 : Cream.c50, fontSize: 14.5)),
          ),
        ],
      ),
      subtitle: Text(
          '${l.count} songs${(l.plays ?? 0) > 1 ? ' · played ${l.plays} times' : ''}',
          style: const TextStyle(color: Cream.c400, fontSize: 12)),
      trailing: PopupMenuButton<String>(
        icon: const Icon(Icons.more_vert, color: Cream.c600, size: 20),
        color: AppInk.c700,
        onSelected: (v) {
          switch (v) {
            case 'pin':
              c.togglePin(l.id);
            case 'rename':
              _rename(context, c, l);
            case 'remove':
              c.removeSaved(l.id);
          }
        },
        itemBuilder: (_) => [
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
