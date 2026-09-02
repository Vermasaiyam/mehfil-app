import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/api_client.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'offline_dialog.dart';

/// Bring a whole YouTube channel's public playlists across at once — the
/// website's Connectors. Paste youtube.com/@yourname, and every public playlist
/// shows up to open (opening one saves it to your library, like anything else).
/// Private playlists and Liked Songs stay on YouTube — only public ones can be
/// read, and the copy says so honestly.
class Connectors extends StatefulWidget {
  const Connectors({super.key, this.initialQuery});

  /// A channel link to pre-fill and look up straight away — set when a channel
  /// link is pasted into the main box and this opens in its own sheet.
  final String? initialQuery;

  @override
  State<Connectors> createState() => _ConnectorsState();
}

class _ConnectorsState extends State<Connectors> {
  final _input = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _channelName;
  List<ChannelPlaylist> _results = const [];

  @override
  void initState() {
    super.initState();
    final seed = widget.initialQuery?.trim();
    if (seed != null && seed.isNotEmpty) {
      _input.text = seed;
      // After the first frame so context (offline check) and the field are ready.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _find();
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    final text = _input.text.trim();
    if (text.isEmpty || _busy) return;
    if (blockedOffline(context,
        'Bringing playlists across reads them from YouTube — connect to do it.')) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await context.read<PlayerController>().findChannelPlaylists(text);
      if (!mounted) return;
      setState(() {
        _channelName = res.channel;
        _results = res.playlists;
      });
    } on ImportException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not read that channel. Try again in a moment.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Bring your YouTube playlists',
            style: TextStyle(color: Cream.c200, fontSize: 13.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text('Only public playlists can be read — Liked Songs and private ones stay on YouTube.',
            style: TextStyle(color: Cream.c600, fontSize: 11, height: 1.35)),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _input,
                style: const TextStyle(color: Cream.c50, fontSize: 13),
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => _find(),
                decoration: InputDecoration(
                  hintText: 'youtube.com/@yourname',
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
                onPressed: _busy ? null : _find,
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
                    : const Text('Find'),
              ),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: Color(0xFFE58B8B), fontSize: 12)),
        ],
        if (_results.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('${_channelName ?? 'Channel'} · ${_results.length} playlists',
              style: TextStyle(color: Cream.c600, fontSize: 11.5)),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _results.length,
              itemBuilder: (context, i) {
                final p = _results[i];
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    final c = context.read<PlayerController>();
                    Navigator.of(context).pop();
                    c.open(p.url);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                    child: Row(
                      children: [
                        const Icon(Icons.playlist_play_rounded, color: Cream.c400, size: 20),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(p.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Cream.c50, fontSize: 13)),
                        ),
                        Text('${p.count}',
                            style: const TextStyle(color: Cream.c600, fontSize: 11)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

/// Open the channel connector in its own sheet, pre-filled with [seed] and
/// looking it up at once — used when a channel link is pasted into the main box
/// (a channel has no single playable item, so it opens this rather than playing).
Future<void> showConnectorsSheet(BuildContext context, String seed) {
  final c = context.read<PlayerController>();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => ChangeNotifierProvider.value(
      value: c,
      child: SafeArea(
        child: DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.92,
          expand: false,
          builder: (_, scroll) => Container(
            decoration: const BoxDecoration(
              color: AppInk.c800,
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                        color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 16),
                Connectors(initialQuery: seed),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
