import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/player_controller.dart';
import '../theme.dart';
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
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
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
          const SizedBox(height: 12),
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
                    title: Text(l.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Cream.c50, fontSize: 14)),
                    subtitle: Text('${l.count} songs',
                        style: TextStyle(color: Cream.c400, fontSize: 12)),
                    trailing: IconButton(
                      icon: Icon(Icons.close, color: Cream.c600, size: 18),
                      onPressed: () => c.removeSaved(l.id),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
