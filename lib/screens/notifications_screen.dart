import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/broadcast.dart';
import '../services/inbox_service.dart';
import '../theme.dart';
import 'message_screen.dart';

/// EVERY MESSAGE MEHFIL HAS SENT THIS PHONE, newest first.
///
/// The shade is not storage: a notification is gone the moment it is swiped,
/// and these carry the offers. This is where they stay — kept by
/// [InboxService] whether the app saw them live or Android drew them while it
/// was shut.
///
/// Opening the screen marks them read, which is also what clears the badge on
/// the bell: there is no separate "mark as read", because being on this screen
/// IS having read them.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const NotificationsScreen());

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late Future<List<InboxItem>> _items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    // The list is read BEFORE they are marked, so the unread dots are still
    // drawn on the visit that clears them — otherwise a message is read before
    // it has been seen and nothing ever shows as new.
    //
    // `ignore()` rather than a bare cascade: the marking is a second future
    // nobody awaits, and an unawaited future that fails is an unhandled async
    // error, which the app reports as a crash. There is nothing to do about a
    // failed mark except leave the dots on.
    final loading = InboxService.instance.all();
    _items = loading;
    loading.then((_) => InboxService.instance.markAllRead()).ignore();
  }

  Future<void> _clear() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: AppInk.c700,
        title: const Text('Clear notifications?',
            style: TextStyle(color: Cream.c50)),
        content: const Text('They will be removed from this phone.',
            style: TextStyle(color: Cream.c200)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(false),
              child: const Text('Keep')),
          TextButton(
              onPressed: () => Navigator.of(c).pop(true),
              child: const Text('Clear')),
        ],
      ),
    );
    if (yes != true) return;
    await InboxService.instance.clear();
    if (mounted) setState(_load);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppInk.c900,
        appBar: AppBar(
          backgroundColor: AppInk.c900,
          title: const Text('Notifications'),
        ),
        body: SafeArea(
          child: FutureBuilder<List<InboxItem>>(
            future: _items,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(
                    child: CircularProgressIndicator(color: Gold.c400));
              }
              final items = snap.data ?? const <InboxItem>[];
              if (items.isEmpty) return const _Empty();
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                itemCount: items.length + 1,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, i) {
                  if (i == items.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: TextButton(
                        onPressed: _clear,
                        child: const Text('Clear all',
                            style: TextStyle(color: Cream.c400)),
                      ),
                    );
                  }
                  return _Row(item: items[i]);
                },
              );
            },
          ),
        ),
      );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.notifications_none_rounded,
                  color: Cream.c600, size: 44),
              const SizedBox(height: 14),
              const Text(
                'Nothing yet',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Cream.c50, fontSize: 17, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                'News from Mehfil lands here — new features, and the odd hello.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Cream.c400, fontSize: 13.5, height: 1.45),
              ),
            ],
          ),
        ),
      );
}

/// One message: its picture if it has one, the words, how long ago, and a dot
/// while it is unread.
class _Row extends StatelessWidget {
  const _Row({required this.item});

  final InboxItem item;

  @override
  Widget build(BuildContext context) {
    final m = item.message;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => Navigator.of(context).push(MessageScreen.route(m)),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppInk.c600,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Thumb(url: m.imageUrl.isNotEmpty ? m.imageUrl : m.mediaUrl),
            const SizedBox(width: 12),
            // Expanded, and every line bounded: a title is capped at 80
            // characters by the model but can still be wider than a small
            // phone, and an unbounded Text in a Row overflows rather than wraps.
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          m.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Cream.c50,
                            fontSize: 15,
                            fontWeight:
                                item.read ? FontWeight.w600 : FontWeight.w700,
                          ),
                        ),
                      ),
                      if (!item.read) ...[
                        const SizedBox(width: 8),
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                              color: Lamp.flame, shape: BoxShape.circle),
                        ),
                      ],
                    ],
                  ),
                  if (m.body.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      m.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Cream.c200, fontSize: 13, height: 1.4),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    agoLabel(item.at),
                    style: const TextStyle(color: Cream.c600, fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    const size = 52.0;
    // A video has no still to show, and an image may not load — both fall back
    // to the bell rather than a broken box.
    final isImage = url.isNotEmpty && broadcastMediaKind(url) == BroadcastMedia.image;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: size,
        height: size,
        child: isImage
            ? CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => const _ThumbFallback(),
                placeholder: (_, __) => const _ThumbFallback(),
              )
            : const _ThumbFallback(),
      ),
    );
  }
}

class _ThumbFallback extends StatelessWidget {
  const _ThumbFallback();

  @override
  Widget build(BuildContext context) => Container(
        color: AppInk.c700,
        child: const Icon(Icons.notifications_rounded,
            color: Cream.c600, size: 22),
      );
}

/// "just now" · "12 min ago" · "3 h ago" · "2 days ago".
String agoLabel(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} day${d.inDays == 1 ? '' : 's'} ago';
}
