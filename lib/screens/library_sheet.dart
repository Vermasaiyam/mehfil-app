import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/library_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/connectors.dart';
import '../widgets/song_search.dart';

/// Saved playlists, kept on this device — reopen or remove them. Matches the
/// website's library.
class LibrarySheet extends StatelessWidget {
  const LibrarySheet({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final lists = c.savedLists;

    return Container(
      decoration: const BoxDecoration(
        color: AppInk.c800,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      padding: EdgeInsets.fromLTRB(
          16, 12, 16, 24 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text('Your library',
                style: TextStyle(
                    color: Cream.c50,
                    fontSize: 20,
                    fontFamily: 'Georgia')),
          ),
          const SizedBox(height: 12),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: SongSearch(),
          ),
          const SizedBox(height: 14),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Connectors(),
          ),
          const Divider(color: Colors.white10, height: 28),
          if (lists.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                'Save a playlist and it waits here for next time. Nothing to sign in to — it stays on this device.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Cream.c400, height: 1.5),
              ),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: lists.length,
                itemBuilder: (context, i) {
                  final l = lists[i];
                  return ListTile(
                    onTap: () {
                      Navigator.of(context).pop();
                      c.openSaved(l);
                    },
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: (l.artUrl == null || l.artUrl!.isEmpty)
                          ? Container(width: 46, height: 46, color: AppInk.c600)
                          : CachedNetworkImage(
                              imageUrl: l.artUrl!,
                              width: 46,
                              height: 46,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) => Container(
                                  width: 46, height: 46, color: AppInk.c600),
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
                              style: const TextStyle(color: Cream.c50, fontSize: 14)),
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
                            value: 'rename',
                            child: Text('Rename', style: TextStyle(color: Cream.c50))),
                        const PopupMenuItem(
                            value: 'remove',
                            child: Text('Remove', style: TextStyle(color: Cream.c50))),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  void _rename(BuildContext context, PlayerController c, SavedList l) {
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
              c.renameSaved(l.id, input.text);
              Navigator.of(context).pop();
            },
            style: FilledButton.styleFrom(
                backgroundColor: Cream.c50, foregroundColor: AppInk.c900),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
