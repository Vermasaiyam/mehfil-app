import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/moderation_service.dart';
import '../theme.dart';

/// WHAT PEOPLE SENT BACK — the reviews, and everything reported as broken.
///
/// The website has had this since the beginning; a phone had no way to read
/// any of it, which meant the only way to answer somebody was to be at a
/// desk. Same two lists, same actions, same plain-text copy format, so a
/// report pasted from here reads exactly like one pasted from the browser.
///
/// Admin-only, and that is enforced in `firestore.rules`, not here: this
/// screen refusing to open is convenience, the database is the lock. Hiding a
/// review is reversible and changes only what this console shows; deleting is
/// the permanent one, and it asks first. A report can be deleted but never
/// edited — it is evidence, and evidence that can be rewritten is worth less
/// than none.
class ModerationAdminScreen extends StatefulWidget {
  const ModerationAdminScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const ModerationAdminScreen());

  @override
  State<ModerationAdminScreen> createState() => _ModerationAdminScreenState();
}

class _ModerationAdminScreenState extends State<ModerationAdminScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);

  List<Review>? _reviews;
  List<Report>? _reports;
  bool _busy = false;
  String? _error;

  /// Hidden reviews are out of the way, not gone — one toggle brings them back.
  bool _showHidden = false;
  ReportGroup? _group; // null = every kind

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final reviews = await ModerationService.instance.reviews();
      final reports = await ModerationService.instance.reports();
      if (!mounted) return;
      setState(() {
        _reviews = reviews;
        _reports = reports;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      // A rules rejection lands here too, and reads the same to an admin whose
      // account simply is not one: say so rather than showing an empty list,
      // which would read as "nobody has ever written in".
      setState(() {
        _busy = false;
        _error = 'Could not read these. This account may not be an admin.';
      });
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    _say('$what copied');
  }

  /// Deleting cannot be taken back, so it names what is about to go — "Delete?"
  /// on the wrong row is the mistake this is here to stop.
  Future<bool> _confirmDelete(String what, String preview) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Delete this $what for good?'),
          content: Text(preview, maxLines: 4, overflow: TextOverflow.ellipsis),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Keep it')),
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Delete')),
          ],
        ),
      ) ??
      false;

  /// Delete everything currently listed, after saying how many. What goes is
  /// exactly what is on screen (the hidden toggle and the report filter apply),
  /// and the list drops only what was really deleted.
  Future<void> _deleteAll(String what, String collection, List<String> ids) async {
    if (ids.isEmpty) return;
    final yes = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Delete all ${ids.length} $what for good?'),
            content: const Text('There is no undo.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Keep them')),
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Delete all')),
            ],
          ),
        ) ??
        false;
    if (!yes || !mounted) return;
    final gone = await ModerationService.instance.deleteMany(collection, ids);
    if (!mounted) return;
    setState(() {
      _reviews = _reviews?.where((r) => !gone.contains(r.id)).toList();
      _reports = _reports?.where((r) => !gone.contains(r.id)).toList();
    });
    _say(gone.length == ids.length
        ? '${gone.length} $what deleted'
        : 'Deleted ${gone.length} of ${ids.length}');
  }

  List<Review> get _shownReviews =>
      (_reviews ?? const <Review>[]).where((r) => _showHidden || !r.hidden).toList();

  List<Report> get _shownReports => (_reports ?? const <Report>[])
      .where((r) => _group == null || r.group == _group)
      .toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppInk.c900,
      appBar: AppBar(
        backgroundColor: AppInk.c900,
        title: const Text('Reviews & reports'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: Gold.c400,
          unselectedLabelColor: Cream.c400,
          indicatorColor: Gold.c400,
          tabs: [
            Tab(text: 'Reviews${_shownReviews.isEmpty ? '' : ' · ${_shownReviews.length}'}'),
            Tab(text: 'Reports${_shownReports.isEmpty ? '' : ' · ${_shownReports.length}'}'),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: _error != null
            ? _Note(text: _error!)
            : _busy && _reviews == null
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabs,
                    children: [_reviewsTab(), _reportsTab()],
                  ),
      ),
    );
  }

  // ── reviews ───────────────────────────────────────────────────────────────

  Widget _reviewsTab() {
    final shown = _shownReviews;
    final hidden = (_reviews ?? const <Review>[]).where((r) => r.hidden).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Bar(children: [
          if (hidden > 0)
            _BarButton(
              label: _showHidden ? 'Hide archived' : 'Show hidden · $hidden',
              onTap: () => setState(() => _showHidden = !_showHidden),
            ),
          if (shown.isNotEmpty)
            _BarButton(
              label: 'Copy all',
              onTap: () => _copy(shown.map(reviewText).join('\n\n———\n\n'),
                  '${shown.length} reviews'),
            ),
          if (shown.isNotEmpty)
            _BarButton(
              label: 'Delete all',
              onTap: () => _deleteAll(
                  'reviews', 'feedback', [for (final r in shown) r.id]),
            ),
        ]),
        Expanded(
          child: shown.isEmpty
              ? _Note(
                  text: hidden > 0
                      ? 'Everything here has been dealt with. Show hidden to read them again.'
                      : 'Nothing yet. Anything anyone sends lands here.')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
                  itemCount: shown.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => _reviewCard(shown[i]),
                ),
        ),
      ],
    );
  }

  Widget _reviewCard(Review r) => Opacity(
        opacity: r.hidden ? 0.5 : 1,
        child: _Card(
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(r.name ?? 'Someone not signed in',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Cream.c200, fontSize: 12)),
                if (r.rating != null)
                  Text('★' * r.rating!,
                      style: const TextStyle(color: Gold.c400, fontSize: 12)),
                Text(r.at != null ? _when(r.at!) : 'just now',
                    style: const TextStyle(color: Cream.c600, fontSize: 11)),
              ],
            ),
            const SizedBox(height: 6),
            // Plain text, always: this is somebody else's writing, and it is
            // never given a chance to be anything but words on a page.
            Text(r.message,
                style: const TextStyle(
                    color: Cream.c50, fontSize: 13.5, height: 1.4)),
            if (r.email != null) ...[
              const SizedBox(height: 6),
              Text(r.email!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Cream.c400, fontSize: 11)),
            ],
            _Actions(children: [
              _BarButton(label: 'Copy', onTap: () => _copy(reviewText(r), 'Review')),
              _BarButton(
                label: r.hidden ? 'Unhide' : 'Hide',
                onTap: () async {
                  final ok = await ModerationService.instance
                      .setHidden(r.id, !r.hidden);
                  if (!ok) {
                    _say('Could not change that');
                    return;
                  }
                  // Updated in place: a reload would drop whoever is reading
                  // back to the top to learn one boolean.
                  setState(() => _reviews = [
                        for (final x in _reviews ?? const <Review>[])
                          x.id == r.id ? x.withHidden(!r.hidden) : x
                      ]);
                },
              ),
              _BarButton(
                label: 'Delete',
                danger: true,
                onTap: () async {
                  if (!await _confirmDelete('review', r.message)) return;
                  if (!await ModerationService.instance.deleteReview(r.id)) {
                    _say('Could not delete that');
                    return;
                  }
                  setState(() => _reviews =
                      (_reviews ?? const <Review>[]).where((x) => x.id != r.id).toList());
                  _say('Review deleted');
                },
              ),
            ]),
          ],
        ),
      );

  // ── reports ───────────────────────────────────────────────────────────────

  Widget _reportsTab() {
    final shown = _shownReports;
    int count(ReportGroup? g) => (_reports ?? const <Report>[])
        .where((r) => g == null || r.group == g)
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Bar(children: [
          for (final g in <(ReportGroup?, String)>[
            (null, 'All'),
            (ReportGroup.song, 'Song'),
            (ReportGroup.app, 'App'),
            (ReportGroup.crash, 'Crashes'),
          ])
            _BarButton(
              label: '${g.$2}${count(g.$1) > 0 ? ' ${count(g.$1)}' : ''}',
              selected: _group == g.$1,
              onTap: () => setState(() => _group = g.$1),
            ),
          if (shown.isNotEmpty)
            _BarButton(
              label: 'Copy all',
              onTap: () => _copy(shown.map(reportText).join('\n\n———\n\n'),
                  '${shown.length} reports'),
            ),
          if (shown.isNotEmpty)
            _BarButton(
              label: 'Delete all',
              onTap: () => _deleteAll(
                  'reports', 'errors', [for (final e in shown) e.id]),
            ),
        ]),
        Expanded(
          child: shown.isEmpty
              ? const _Note(
                  text: 'Nothing has broken for anyone. Anything reported lands here.')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
                  itemCount: shown.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => _reportCard(shown[i]),
                ),
        ),
      ],
    );
  }

  Widget _reportCard(Report e) => _Card(
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                  '${reportGroupLabel(e.group)}${e.issue.isNotEmpty ? ' · ${e.issue}' : ''}',
                  style: const TextStyle(color: Gold.c400, fontSize: 12)),
              if (e.song.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 190),
                  child: Text(e.song,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Cream.c200, fontSize: 12)),
                ),
              Text(e.at != null ? _when(e.at!) : 'just now',
                  style: const TextStyle(color: Cream.c600, fontSize: 11)),
            ],
          ),
          const SizedBox(height: 6),
          Text(e.message.isNotEmpty ? e.message : '(no message)',
              style: const TextStyle(
                  color: Cream.c50, fontSize: 13, height: 1.35)),
          if (e.stack.isNotEmpty || e.trace.isNotEmpty || e.ua.isNotEmpty)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: const Text('stack · trace · browser',
                    style: TextStyle(color: Cream.c400, fontSize: 11)),
                children: [
                  _Mono(text: e.stack.isEmpty ? '(no stack)' : e.stack),
                  if (e.trace.isNotEmpty) _Mono(text: e.trace),
                  if (e.ua.isNotEmpty) _Mono(text: e.ua),
                ],
              ),
            ),
          _Actions(children: [
            _BarButton(label: 'Copy', onTap: () => _copy(reportText(e), 'Report')),
            _BarButton(
              label: 'Delete',
              danger: true,
              onTap: () async {
                if (!await _confirmDelete('report', e.message.isNotEmpty ? e.message : e.kind)) {
                  return;
                }
                if (!await ModerationService.instance.deleteReport(e.id)) {
                  _say('Could not delete that');
                  return;
                }
                setState(() => _reports =
                    (_reports ?? const <Report>[]).where((x) => x.id != e.id).toList());
                _say('Report deleted');
              },
            ),
          ]),
        ],
      );
}

String _when(DateTime at) {
  final d = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
}

class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );
}

class _Actions extends StatelessWidget {
  const _Actions({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(mainAxisAlignment: MainAxisAlignment.end, children: children),
      );
}

class _Bar extends StatelessWidget {
  const _Bar({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
        child: Wrap(spacing: 6, runSpacing: 6, children: children),
      );
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.label,
    required this.onTap,
    this.danger = false,
    this.selected = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool danger;
  final bool selected;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          backgroundColor:
              selected ? Colors.white.withValues(alpha: 0.10) : Colors.transparent,
          foregroundColor: danger
              ? const Color(0xFFE58B8B)
              : (selected ? Cream.c50 : Cream.c400),
        ),
        child: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12)),
      );
}

class _Note extends StatelessWidget {
  const _Note({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
        child: Text(text,
            style: const TextStyle(color: Cream.c600, fontSize: 13, height: 1.5)),
      );
}

class _Mono extends StatelessWidget {
  const _Mono({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(10),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 180),
          child: SingleChildScrollView(
            child: Text(text,
                style: const TextStyle(
                    color: Cream.c400, fontSize: 10.5, height: 1.35)),
          ),
        ),
      );
}
