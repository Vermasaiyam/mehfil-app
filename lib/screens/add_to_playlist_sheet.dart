import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../services/library_service.dart';
import '../services/own_lists.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// Putting a song on a playlist of your own, from wherever you met it.
///
/// One sheet for every entry point — the song playing, a card in Recently
/// played, a liked song — because the decision is the same each time and a
/// second way of making it is a second thing to keep in step. Mirrors the
/// website's components/AddToPlaylist.tsx.
///
/// Each row TOGGLES. A song already on a list shows a tick, and tapping takes
/// it off again — which is the only way to remove one without a screen of its
/// own, and is what a tick already implies.
Future<void> showAddToPlaylist(BuildContext context, Track track) {
  final c = context.read<PlayerController>();
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => ChangeNotifierProvider.value(
      value: c,
      child: _AddToPlaylistSheet(track: track),
    ),
  );
}

class _AddToPlaylistSheet extends StatefulWidget {
  const _AddToPlaylistSheet({required this.track});
  final Track track;

  @override
  State<_AddToPlaylistSheet> createState() => _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends State<_AddToPlaylistSheet> {
  final TextEditingController _name = TextEditingController();
  bool _naming = false;
  // Feedback shows INSIDE the sheet — a ScaffoldMessenger snackbar renders
  // behind the still-open sheet, so the confirmation was never seen.
  String? _note;
  Timer? _noteTimer;

  @override
  void dispose() {
    _name.dispose();
    _noteTimer?.cancel();
    super.dispose();
  }

  void _say(String message) {
    if (!mounted) return;
    setState(() => _note = message);
    _noteTimer?.cancel();
    _noteTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _note = null);
    });
  }

  Future<void> _put(PlayerController c, String id, String label) async {
    final outcome = await c.addToOwnList(id, widget.track);
    if (outcome == AddOutcome.full) {
      _say('“$label” is full — a playlist holds $ownTrackMax songs.');
      return;
    }
    _say('Added to “$label”.');
  }

  Future<void> _create(PlayerController c) async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final id = await c.createOwnList(name);
    await _put(c, id, name);
    if (!mounted) return;
    setState(() {
      _naming = false;
      _name.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    // Every playlist, not only the ones you built — a link-formed list becomes
    // your own editable copy the moment you add a song to it.
    final lists = c.savedLists.toList();

    return Padding(
      // Lift the sheet above the keyboard so the "New playlist" field stays
      // visible while typing — without this it sits behind the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
      child: Container(
        decoration: const BoxDecoration(
          color: AppInk.c800,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Add to a playlist',
                style: TextStyle(color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(widget.track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Cream.c600, fontSize: 12)),
            if (_note != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Gold.c400.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(_note!,
                    style: const TextStyle(color: Gold.c400, fontSize: 12.5)),
              ),
            ],
            const SizedBox(height: 12),

            if (!_naming)
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => setState(() => _naming = true),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                  child: Row(children: [
                    Icon(Icons.add_rounded, color: Gold.c400, size: 22),
                    SizedBox(width: 12),
                    Text('New playlist', style: TextStyle(color: Cream.c200, fontSize: 14)),
                  ]),
                ),
              )
            else
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _name,
                    autofocus: true,
                    maxLength: 60,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _create(c),
                    style: const TextStyle(color: Cream.c200, fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: 'Name it',
                      counterText: '',
                      hintStyle: TextStyle(color: Cream.c600),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(onPressed: () => _create(c), child: const Text('Create')),
              ]),

            if (lists.isEmpty && !_naming)
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: Text(
                  'You have not made a playlist yet. Make one and this song goes straight into it.',
                  style: TextStyle(color: Cream.c600, fontSize: 12, height: 1.4),
                ),
              ),

            if (lists.isNotEmpty) ...[
              const SizedBox(height: 6),
              // Capped and scrolled: a long library must not push the sheet
              // taller than the screen.
              ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.42),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: lists.length,
                  itemBuilder: (_, i) => _Row(
                    entry: lists[i],
                    track: widget.track,
                    onAdd: () => _put(c, lists[i].id, lists[i].label),
                    onRemove: () async {
                      await c.removeFromOwnList(lists[i].id, widget.track);
                      _say('Removed from “${lists[i].label}”.');
                    },
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.entry,
    required this.track,
    required this.onAdd,
    required this.onRemove,
  });

  final SavedList entry;
  final Track track;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final has = ownHas(entry.tracks, track);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: has ? onRemove : onAdd,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Row(children: [
          Icon(has ? Icons.check_rounded : Icons.queue_music_rounded,
              color: has ? Gold.c400 : Cream.c400, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: has ? Gold.c400 : Cream.c200, fontSize: 14)),
                Text(
                    has
                        ? 'Added — tap to take it off'
                        : '${entry.count} ${entry.count == 1 ? 'song' : 'songs'}',
                    style: const TextStyle(color: Cream.c600, fontSize: 11)),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}
