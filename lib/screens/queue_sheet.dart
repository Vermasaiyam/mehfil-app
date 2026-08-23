import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/shimmer.dart';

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
                    const Text('Up next',
                        style: TextStyle(
                            color: Cream.c50, fontSize: 20, fontFamily: 'Georgia')),
                    const SizedBox(height: 2),
                    Text(
                      c.tracks.isEmpty
                          ? 'Nothing queued yet'
                          : '${c.listTitle} · ${c.tracks.length} songs · hold & drag to reorder',
                      style: const TextStyle(color: Cream.c400, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    const _AddToQueue(),
                  ],
                ),
              ),
              Expanded(
                child: c.tracks.isEmpty
                    ? Center(
                        child: Text('Load a playlist and every track lands here.',
                            style: TextStyle(color: Cream.c600, fontSize: 13)))
                    : ReorderableListView.builder(
                        scrollController: scroll,
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        buildDefaultDragHandles: false,
                        onReorder: c.moveTrack,
                        itemCount: c.tracks.length,
                        itemBuilder: (context, i) {
                          final t = c.tracks[i];
                          final active = i == c.currentIndex;
                          return ListTile(
                            key: ValueKey('$i-${t.videoId ?? t.title}'),
                            onTap: t.missing ? null : () => c.playAt(i),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              // An imported song has no cover until it is
                              // matched to a video, which happens only as the
                              // queue reaches it — a flat grey square for all
                              // that time reads as "there is no picture", not
                              // as "one is coming".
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
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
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
    final messenger = ScaffoldMessenger.of(context);
    try {
      final added = await context.read<PlayerController>().addToQueue(text);
      _input.clear();
      messenger.showSnackBar(SnackBar(
          content: Text(added == 1
              ? 'Added one song to the queue.'
              : 'Added $added songs to the queue.')));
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
