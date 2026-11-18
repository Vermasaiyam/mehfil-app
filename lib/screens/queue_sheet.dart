import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/insights.dart' show RecTrack;
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/shimmer.dart';
import '../widgets/taste_shelf.dart';
import '../nav.dart';
import '../widgets/blocked_block.dart';

/// "Up next" — the whole queue, reorderable, with a box at the top to add a
/// song or merge another playlist without interrupting what's playing. The
/// website's Queue panel + AddToQueue in one sheet.
class QueueSheet extends StatelessWidget {
  const QueueSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.72,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (context, scroll) => Container(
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
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Queue',
                                  style: TextStyle(
                                      color: Cream.c50, fontSize: 20, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                              const SizedBox(height: 2),
                              Text(
                                c.tracks.isEmpty
                                    ? 'Nothing queued yet'
                                    : c.current != null
                                        ? 'Now playing · ${c.current!.title}'
                                        : '${c.listTitle} · ${c.tracks.length} songs',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Cream.c400, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        // Play/pause the queue: pause when playing, resume when
                        // paused, else start from the current song (the 1st if
                        // nothing is active). Hidden with an empty queue.
                        if (c.tracks.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          GestureDetector(
                            onTap: c.togglePlayFromQueue,
                            child: Container(
                              width: 52,
                              height: 52,
                              decoration: const BoxDecoration(color: Gold.c400, shape: BoxShape.circle),
                              child: Icon(c.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                  color: AppInk.c900, size: 30),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    const _AddToQueue(),
                  ],
                ),
              ),
              Expanded(
                child: c.tracks.isEmpty
                    ? _EmptyQueue(scroll: scroll)
                    : _QueueList(scroll: scroll),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The reorderable queue list. Stateful only so it can, once on open, scroll
/// the playing song up to the top — you almost always want to see what's on now
/// and what's coming, not the very start of a long queue. Previous songs stay
/// one scroll up, upcoming ones below; the order itself is untouched.
class _QueueList extends StatefulWidget {
  const _QueueList({required this.scroll});
  final ScrollController scroll;

  @override
  State<_QueueList> createState() => _QueueListState();
}

class _QueueListState extends State<_QueueList> {
  bool _scrolledToCurrent = false;
  int _scrollTries = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
  }

  void _scrollToCurrent() {
    if (_scrolledToCurrent || !mounted || !widget.scroll.hasClients) return;
    final i = context.read<PlayerController>().currentIndex;
    if (i <= 0) {
      _scrolledToCurrent = true; // already at (or before) the top
      return;
    }
    // Land the playing song at the top: everything above it (the "NEXT UP"
    // header + the earlier rows) scrolls off. Estimated row height, biased 6px
    // so the row isn't clipped.
    const rowHeight = 64.0, headerHeight = 28.0;
    final pos = widget.scroll.position;
    final target = headerHeight + i * rowHeight - 6;
    final reachable = target.clamp(0.0, pos.maxScrollExtent);
    if (reachable > pos.pixels) widget.scroll.jumpTo(reachable);
    // A ReorderableListView.builder is lazy: before the rows below are built it
    // under-reports maxScrollExtent, so the first jump stops short (the "current
    // song a row shy of the top" bug). Jumping built more, so retry next frame
    // until we reach the target — or the queue genuinely ends first. Bounded so
    // it can never spin.
    if (reachable >= target - 1 || ++_scrollTries > 8) {
      _scrolledToCurrent = true;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    return ReorderableListView.builder(
      scrollController: widget.scroll,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
      buildDefaultDragHandles: false,
      // A non-reorderable section label, Spotify-style. Hold &
      // drag any row to reorder, as before.
      header: const Padding(
        padding: EdgeInsets.fromLTRB(6, 0, 6, 6),
        child: Text('NEXT UP · hold & drag to reorder',
            style: TextStyle(
                color: Cream.c400, fontSize: 11, letterSpacing: 1.2)),
      ),
      onReorder: c.moveTrack,
      itemCount: c.tracks.length,
      itemBuilder: (context, i) {
        final t = c.tracks[i];
        final active = i == c.currentIndex;
        return BlockedBlock(
          // The key belongs on the TOP-LEVEL item, not on the ListTile inside:
          // ReorderableListView asserts on every child it is handed, and with
          // the key one layer down it throws the moment the queue opens.
          key: ValueKey('$i-${t.videoId ?? t.title}'),
          track: t,
          onAllowed: () => c.playAt(i),
          child: ListTile(
          onTap: t.missing ? null : () => c.playAt(i),
          contentPadding: const EdgeInsets.symmetric(horizontal: 6),
          // The playing row gets a soft gray wash (plus its gold title and
          // badge) — enough to pick it out at a glance without shouting.
          tileColor: active ? Colors.white.withValues(alpha: 0.09) : null,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: active
                  ? BorderSide(
                      color: Colors.white.withValues(alpha: 0.14), width: 1)
                  : BorderSide.none),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 46,
              height: 46,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // An imported song has no cover until it is
                  // matched to a video, which happens only as
                  // the queue reaches it — a flat grey square
                  // for all that time reads as "there is no
                  // picture", not as "one is coming".
                  if (t.thumbnail.isEmpty)
                    const Shimmer(width: 46, height: 46, radius: 6)
                  else
                    CachedNetworkImage(
                      imageUrl: t.thumbnail,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) =>
                          Container(color: AppInk.c600),
                    ),
                  // A playing badge over the art of the current
                  // song — the unmistakable "this one" marker.
                  if (active)
                    Container(
                      color: Colors.black.withValues(alpha: 0.45),
                      child: const Icon(Icons.equalizer_rounded,
                          color: Gold.c400, size: 22),
                    ),
                ],
              ),
            ),
          ),
          title: Text(t.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: t.missing
                      ? Cream.c600
                      : (active ? Gold.c400 : Cream.c50),
                  fontSize: 14)),
          subtitle: t.artist == null
              ? null
              : Text(t.missing ? 'Could not find this song' : t.artist!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Cream.c400, fontSize: 12)),
          trailing: ReorderableDragStartListener(
            index: i,
            child: const Icon(Icons.drag_handle_rounded,
                color: Cream.c600, size: 20),
          ),
        ));
      },
    );
  }
}

class _AddToQueue extends StatefulWidget {
  const _AddToQueue();
  @override
  State<_AddToQueue> createState() => _AddToQueueState();
}

class _AddToQueueState extends State<_AddToQueue> {
  final _input = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final text = _input.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    final messenger = rootMessenger;
    try {
      final added = await context.read<PlayerController>().addToQueue(text);
      _input.clear();
      messenger.showSnackBar(SnackBar(
          content: Text(switch (added) {
        // Nothing landed because the queue already holds it — say so, rather
        // than the old "Added 0 songs to the queue."
        0 => 'Those songs are already in the queue.',
        1 => 'Added one song to the queue.',
        _ => 'Added $added songs to the queue.',
      })));
    } on AddException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _input,
            style: const TextStyle(color: Cream.c50, fontSize: 13),
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _add(),
            decoration: InputDecoration(
              hintText: 'Add a song or merge a playlist',
              hintStyle: const TextStyle(color: Cream.c600, fontSize: 13),
              filled: true,
              fillColor: AppInk.c700,
              isDense: true,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 44,
          child: FilledButton(
            onPressed: _busy ? null : _add,
            style: FilledButton.styleFrom(
              backgroundColor: AppInk.c600,
              foregroundColor: Cream.c50,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Cream.c200))
                : const Text('Add'),
          ),
        ),
      ],
    );
  }
}

/// With nothing queued, "Up next" offers your On Repeat mix — your most-played
/// songs — so there is always something one tap away. Tapping a row starts the
/// whole mix from there. Falls back to a hint when there is too little listening.
class _EmptyQueue extends StatefulWidget {
  const _EmptyQueue({required this.scroll});
  final ScrollController scroll;

  @override
  State<_EmptyQueue> createState() => _EmptyQueueState();
}

class _EmptyQueueState extends State<_EmptyQueue> {
  Future<List<RecTrack>>? _future;
  int _seenVersion = -1;

  @override
  Widget build(BuildContext context) {
    // Offline with nothing playing: On Repeat would only offer songs that can't
    // stream, so show the Downloads collection instead — what you CAN play now.
    final co = context.watch<PlayerController>();
    if (co.offlineRestricted && co.hasOffline) {
      final tracks = co.offlineTracks;
      return ListView.builder(
        controller: widget.scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        itemCount: tracks.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 6, left: 4),
              child: Text('DOWNLOADS · AVAILABLE OFFLINE',
                  style: TextStyle(
                      color: Cream.c400, fontSize: 11, letterSpacing: 1.4)),
            );
          }
          final t = tracks[i - 1];
          return ListTile(
            onTap: () => co.playOffline(startIndex: i - 1),
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: t.thumbnail.isEmpty
                  ? const Shimmer(width: 46, height: 46, radius: 6)
                  : CachedNetworkImage(
                      imageUrl: t.thumbnail,
                      width: 46,
                      height: 46,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) =>
                          Container(width: 46, height: 46, color: AppInk.c600),
                    ),
            ),
            title: Text(t.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Cream.c50, fontSize: 14)),
            subtitle: t.artist == null
                ? null
                : Text(t.artist!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Cream.c400, fontSize: 12)),
            trailing: const Icon(Icons.download_done_rounded,
                color: Color(0xFF2FA46A), size: 16),
          );
        },
      );
    }
    // Recompute only when the recommendation source changes (a cross-device
    // warm resolved), so the On Repeat mix appears once the account log arrives.
    final version = context.select<PlayerController, int>((c) => c.recVersion);
    if (_seenVersion != version) {
      _seenVersion = version;
      _future = context.read<PlayerController>().recommended();
    }
    return FutureBuilder<List<RecTrack>>(
      future: _future,
      builder: (context, snap) {
        final recs = snap.data ?? const <RecTrack>[];
        if (recs.length < 4) {
          // Not enough play history for On Repeat yet — fill the empty queue
          // with taste/popular recommendations so it's never a dead end. The
          // shelves hide when they have nothing; the hint stays below.
          return ListView(
            controller: widget.scroll,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              const TasteShelf(),
              const ArtistShelves(),
              const SizedBox(height: 24),
              Center(
                child: Text('Load a playlist and every track lands here.',
                    style: TextStyle(color: Cream.c600, fontSize: 13)),
              ),
            ],
          );
        }
        final c = context.read<PlayerController>();
        final shown = recs.take(30).toList();
        return ListView.builder(
          controller: widget.scroll,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          itemCount: shown.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 6, left: 4),
                child: Text('ON REPEAT · YOUR MOST PLAYED',
                    style: TextStyle(
                        color: Cream.c400, fontSize: 11, letterSpacing: 1.4)),
              );
            }
            final r = shown[i - 1];
            final art = (r.art != null && r.art!.isNotEmpty)
                ? r.art!
                : (r.videoId.isNotEmpty
                    ? 'https://i.ytimg.com/vi/${r.videoId}/mqdefault.jpg'
                    : null);
            return ListTile(
              onTap: () => c.playRecommended(startIndex: i - 1),
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: art == null
                    ? const Shimmer(width: 46, height: 46, radius: 6)
                    : CachedNetworkImage(
                        imageUrl: art,
                        width: 46,
                        height: 46,
                        fit: BoxFit.cover,
                        memCacheWidth: 128,
                        placeholder: (_, __) =>
                            const Shimmer(width: 46, height: 46, radius: 6),
                        errorWidget: (_, __, ___) =>
                            const Shimmer(width: 46, height: 46, radius: 6),
                      ),
              ),
              title: Text(r.title ?? 'Unknown',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Cream.c50, fontSize: 14)),
              subtitle: (r.artist != null && r.artist!.isNotEmpty)
                  ? Text(r.artist!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Cream.c400, fontSize: 12))
                  : null,
            );
          },
        );
      },
    );
  }
}
