import 'package:flutter/material.dart';

import '../nav.dart';
import '../screens/artist_screen.dart';
import '../theme.dart';
import 'artist_row.dart';

/// The artists named in a song, offered one per row — tapping a name opens that
/// artist's screen (which records the view, so they start surfacing at home).
///
/// A single artist skips the sheet and opens straight away (there's nothing to
/// choose); two or more get the sheet. Opened by tapping the title/artist in the
/// full-screen player. Mirrors the website's artists sheet.
Future<void> openArtists(BuildContext context, List<String> names) {
  if (names.isEmpty) return Future.value();
  if (names.length == 1) {
    pushOnce(context, ArtistScreen.route(names.first));
    return Future.value();
  }
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetCtx) => SafeArea(
      child: Container(
        decoration: const BoxDecoration(
          color: AppInk.c800,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Cream.c600.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text('Artists',
                style: TextStyle(
                    color: Cream.c50,
                    fontSize: 18,
                    fontFamily: 'Montserrat',
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            const Text('Open any artist in this song',
                style: TextStyle(color: Cream.c600, fontSize: 12)),
            const SizedBox(height: 8),
            // Scrollable in the rare case of a long credit list.
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final name in names)
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          pushOnce(context, ArtistScreen.route(name));
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              // No per-artist image here — the monogram keeps the
                              // sheet instant; the artist screen loads real art.
                              ArtistAvatar(name: name, art: null, size: 44),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Text(name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Cream.c50, fontSize: 15)),
                              ),
                              const Icon(Icons.chevron_right_rounded,
                                  color: Cream.c600, size: 22),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
