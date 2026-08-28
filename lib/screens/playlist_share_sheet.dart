import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../main.dart' show authService;
import '../services/library_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'home_intro.dart' show PlaylistCover;

/// The "Share this playlist" sheet — Spotify's beautiful share card. It shows a
/// rendered card (cover collage, name, owner, first songs, the Mehfil wordmark)
/// and a Share button that shoots the card to a PNG and hands it, with the link,
/// to the OS share sheet (WhatsApp, Stories, Copy link, …). A Copy-link-only
/// option is there too for a plain text share.
Future<void> showPlaylistShareSheet(BuildContext context, SavedList list) {
  final c = context.read<PlayerController>();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => ChangeNotifierProvider.value(
      value: c,
      child: _PlaylistShareSheet(list: list),
    ),
  );
}

class _PlaylistShareSheet extends StatefulWidget {
  const _PlaylistShareSheet({required this.list});
  final SavedList list;

  @override
  State<_PlaylistShareSheet> createState() => _PlaylistShareSheetState();
}

class _PlaylistShareSheetState extends State<_PlaylistShareSheet> {
  final GlobalKey _cardKey = GlobalKey();
  bool _sharing = false;

  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    final c = context.read<PlayerController>();
    String? path;
    try {
      await WidgetsBinding.instance.endOfFrame;
      final obj = _cardKey.currentContext?.findRenderObject();
      if (obj is RenderRepaintBoundary) {
        final image = await obj.toImage(pixelRatio: 3.0);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes != null) {
          final dir = await getTemporaryDirectory();
          final file = File('${dir.path}/mehfil-playlist.png');
          await file.writeAsBytes(bytes.buffer.asUint8List());
          path = file.path;
        }
      }
    } catch (_) {/* best-effort — fall back to a text-only share */}
    if (mounted) Navigator.of(context).maybePop();
    await c.shareList(widget.list, imagePath: path);
  }

  @override
  Widget build(BuildContext context) {
    final live = context
        .watch<PlayerController>()
        .savedLists
        .firstWhere((e) => e.id == widget.list.id, orElse: () => widget.list);
    return SafeArea(
      child: Container(
        decoration: const BoxDecoration(
          color: AppInk.c800,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 18),
            // The card that becomes the shared image.
            RepaintBoundary(
              key: _cardKey,
              child: _ShareCard(list: live),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Gold.c400,
                  foregroundColor: AppInk.c900,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: _sharing ? null : _share,
                icon: _sharing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppInk.c900))
                    : const Icon(Icons.ios_share_rounded, size: 20),
                label: Text(_sharing ? 'Preparing…' : 'Share',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The share card itself — a self-contained image of the playlist.
class _ShareCard extends StatelessWidget {
  const _ShareCard({required this.list});
  final SavedList list;

  @override
  Widget build(BuildContext context) {
    final songs = list.tracks;
    final owner = authService.user?.name ?? 'You';
    return Container(
      width: 320,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 96,
                  height: 96,
                  child: PlaylistCover(list: list, memCacheWidth: 320),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(list.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontFamily: 'Montserrat',
                            fontWeight: FontWeight.w800,
                            height: 1.15)),
                    const SizedBox(height: 6),
                    Text('Playlist · $owner',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.75), fontSize: 12.5)),
                  ],
                ),
              ),
            ],
          ),
          if (songs.isNotEmpty) ...[
            const SizedBox(height: 16),
            for (final t in songs.take(4))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: CachedNetworkImage(
                        imageUrl: t.thumbnail,
                        width: 36,
                        height: 36,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(width: 36, height: 36, color: Colors.white12),
                        errorWidget: (_, __, ___) =>
                            Container(width: 36, height: 36, color: Colors.white12),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(t.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                          if ((t.artist ?? '').isNotEmpty)
                            Text(t.artist!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.7), fontSize: 11)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(Icons.graphic_eq_rounded, color: Gold.c400, size: 18),
              const SizedBox(width: 6),
              const Text('MEHFIL',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontFamily: 'Montserrat',
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2)),
              const Spacer(),
              Text('${list.count} songs',
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7), fontSize: 11.5)),
            ],
          ),
        ],
      ),
    );
  }
}
