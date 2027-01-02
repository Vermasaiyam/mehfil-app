import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'package:flutter/services.dart';

import '../config.dart';
import '../page_links.dart';
import '../models/broadcast.dart';
import '../models/track.dart';
import '../services/profanity.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// ONE MESSAGE TO EVERYONE WHO HAS MEHFIL — written here, sent by the website.
///
/// It reaches every phone with the app and every browser that has allowed
/// notifications, signed in or not. There is no undo: a notification that has
/// gone has gone. So the screen is deliberately slow in two places — a preview
/// of exactly what will appear, and a confirm step that names the audience.
///
/// Sending is `/api/push/send` on the website, which checks the caller's ID
/// token against `admin/{uid}` on the server. This screen refusing to draw is
/// convenience; the server is the lock.
class NotifyAdminScreen extends StatefulWidget {
  const NotifyAdminScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const NotifyAdminScreen());

  @override
  State<NotifyAdminScreen> createState() => _NotifyAdminScreenState();
}

class _NotifyAdminScreenState extends State<NotifyAdminScreen> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _image = TextEditingController();
  final _media = TextEditingController();
  final _link = TextEditingController();
  final _country = TextEditingController();
  final _state = TextEditingController();
  final _city = TextEditingController();
  final _linkArtist = TextEditingController();
  final _linkSong = TextEditingController();
  final _linkSongBy = TextEditingController();
  String _platform = 'all';
  String _account = 'all';
  bool _confirming = false;
  bool _sending = false;
  String _note = '';

  @override
  void dispose() {
    for (final c in [
      _title,
      _body,
      _image,
      _media,
      _link,
      _country,
      _state,
      _city,
      _linkArtist,
      _linkSong,
      _linkSongBy,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// What is wrong with the draft, or null when it is ready. The same rules as
  /// the website's shapeBroadcast — the server re-checks all of them.
  String? get _problem {
    if (_title.text.trim().isEmpty) return 'Give it a title.';
    if (_body.text.trim().isEmpty) return 'Give it a line of text.';
    for (final (label, c) in [
      ('picture', _image),
      ('picture or video', _media),
      ('link', _link),
    ]) {
      final typed = c.text.trim();
      if (typed.isNotEmpty && safeBroadcastUrl(typed).isEmpty) {
        return 'That $label is not an https link.';
      }
    }
    if ([_title, _body].any((c) => containsProfanity(c.text))) {
      return profanityMessage;
    }
    final country = _country.text.trim();
    if (country.isNotEmpty && !RegExp(r'^[A-Za-z]{2}$').hasMatch(country)) {
      return 'The country must be a two-letter code, like IN or US.';
    }
    if ((_state.text.trim().isNotEmpty || _city.text.trim().isNotEmpty) &&
        country.isEmpty) {
      return 'Choose a country before a state or city.';
    }
    if (_state.text.trim().isNotEmpty &&
        !RegExp(r'^[A-Za-z0-9]{1,3}$').hasMatch(_state.text.trim())) {
      return 'The state must be its short code, like PB or TN.';
    }
    return null;
  }

  /// Who it goes to, in words — shown before and again at the confirm step.
  String get _summary {
    final who = _account == 'member'
        ? 'Signed-in people'
        : _account == 'guest'
            ? 'People who are not signed in'
            : 'Everyone';
    final where = _platform == 'app'
        ? 'on the Android app'
        : _platform == 'web'
            ? 'on the website'
            : 'on the app and the website';
    final city = _city.text.trim();
    final state = _state.text.trim().toUpperCase();
    final country = _country.text.trim().toUpperCase();
    final place = country.isEmpty
        ? ''
        : city.isNotEmpty
            ? ' in $city, $country'
            : state.isNotEmpty
                ? ' in $state, $country'
                : ' in $country';
    return '$who $where$place.';
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _note = '';
    });
    var message = 'Could not send it. Try again.';
    try {
      final user = FirebaseAuth.instance.currentUser;
      final token = await user?.getIdToken(true);
      if (token == null) {
        message = 'Signed out — sign in again and retry.';
      } else {
        final res = await http
            .post(
              Uri.parse('${AppConfig.backendUrl}/api/push/send'),
              headers: {
                'content-type': 'application/json',
                'authorization': 'Bearer $token',
                // The deployment's firewall refuses a request with no
                // browser-style origin (see ApiClient).
                'Origin': AppConfig.backendUrl,
              },
              body: jsonEncode({
                'title': _title.text.trim(),
                'body': _body.text.trim(),
                'imageUrl': _image.text.trim(),
                'mediaUrl': _media.text.trim(),
                'link': _link.text.trim(),
                'audience': {
                  'platform': _platform,
                  'account': _account,
                  'country': _country.text.trim(),
                  'state': _state.text.trim(),
                  'city': _city.text.trim(),
                },
              }),
            )
            .timeout(const Duration(seconds: 20));
        final data = jsonDecode(res.body);
        final ok = data is Map && data['ok'] == true;
        message = ok
            ? 'Sent. It reaches phones and browsers within a minute or so.'
            : (data is Map && data['error'] is String
                ? data['error'] as String
                : message);
        if (ok) {
          for (final c in [
            _title,
            _body,
            _image,
            _media,
            _link,
            _country,
            _state,
            _city,
            _linkArtist,
            _linkSong,
            _linkSongBy,
          ]) {
            c.clear();
          }
          _platform = 'all';
          _account = 'all';
          _confirming = false;
        }
      }
    } catch (_) {
      // Left as the generic line: the reason is rarely something an admin can
      // act on, and the server's own words are already passed through above.
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _note = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return Scaffold(
      backgroundColor: AppInk.c900,
      appBar: AppBar(
        backgroundColor: AppInk.c900,
        title: const Text('Notifications'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            const Text(
              'You choose who gets it: the app, the website or both; people '
              'signed in, people who are not, or everyone; and, if you like, '
              'one country, state or city. There is no way to take one back, '
              'so read the preview.',
              style: TextStyle(color: Cream.c400, fontSize: 13, height: 1.45),
            ),
            const SizedBox(height: 16),
            _field(_title, 'Title', kMaxBroadcastTitle),
            _field(_body, 'Message', kMaxBroadcastBody, lines: 3),
            _field(_image, 'Picture in the notification (https, optional)',
                kMaxBroadcastUrl,
                help: 'A still. Android shows it under the text when the '
                    'notification is opened out.'),
            _field(
                _media,
                'Picture or video to show when it is opened (https, optional)',
                kMaxBroadcastUrl,
                help: 'A notification cannot play a video. This is what the '
                    'message screen shows on a tap — .mp4, .webm or .mov '
                    'plays, anything else is shown as a picture.'),
            _field(_link, 'Link (https, optional)', kMaxBroadcastUrl,
                help: 'Where a tap goes. Leave it empty and a tap just opens '
                    'Mehfil with the message.'),
            _linkPicker(),
            _pageLinks(),
            const SizedBox(height: 8),
            const Text('Who gets it',
                style: TextStyle(
                    color: Cream.c50, fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            _pick('Where', _platform, const {
              'all': 'App and website',
              'app': 'Android app only',
              'web': 'Website only',
            }, (v) => setState(() => _platform = v)),
            _pick('Which people', _account, const {
              'all': 'Everyone',
              'member': 'Signed in only',
              'guest': 'Not signed in only',
            }, (v) => setState(() => _account = v)),
            _field(_country, 'Country code (optional, like IN or US)', 2),
            if (_country.text.trim().isNotEmpty) ...[
              _field(_state, 'State code (optional, like PB or TN)', 3),
              _field(_city, 'City (optional)', 40,
                  help: 'Overrides the state. Only people whose connection '
                      'places them there get it.'),
            ],
            Text('Goes to: $_summary',
                style: const TextStyle(color: Cream.c200, fontSize: 13)),
            const SizedBox(height: 4),
            const Text(
                'Place and sign-in targeting reach people on a current version '
                'of Mehfil; older installs only get messages to everyone.',
                style: TextStyle(color: Cream.c400, fontSize: 11.5)),
            const SizedBox(height: 20),
            const Text('What people will see',
                style: TextStyle(
                    color: Cream.c50, fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            _preview(),
            if (problem != null) ...[
              const SizedBox(height: 14),
              Text(problem,
                  style: const TextStyle(color: Cream.c400, fontSize: 13)),
            ],
            if (_note.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(_note,
                  style: const TextStyle(color: Cream.c200, fontSize: 13)),
            ],
            const SizedBox(height: 18),
            if (!_confirming)
              FilledButton(
                onPressed:
                    problem != null ? null : () => setState(() => _confirming = true),
                child: const Text('Send'),
              )
            else ...[
              Text('$_summary It goes out at once. Sure?',
                  style: TextStyle(color: Cream.c200, fontSize: 13.5)),
              const SizedBox(height: 10),
              Row(
                children: [
                  FilledButton(
                    onPressed: _sending ? null : _send,
                    child: Text(_sending ? 'Sending…' : 'Yes, send it'),
                  ),
                  const SizedBox(width: 10),
                  TextButton(
                    onPressed: _sending
                        ? null
                        : () => setState(() => _confirming = false),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Every screen's link, to copy into the Link box above.
  Widget _pageLinks() {
    final base = AppConfig.backendUrl.replaceAll(RegExp(r'/+$'), '');
    String url(PageLink l) => '$base${l.path == '/' ? '' : l.path}';
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Links to every screen',
            style: TextStyle(color: Cream.c200, fontSize: 14)),
        children: [
          for (final l in pageLinks)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Cream.c200, fontSize: 13.5)),
              subtitle: Text(
                  url(l) +
                      (l.where == 'app'
                          ? ' · app only'
                          : l.where == 'web'
                              ? ' · website only'
                              : ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Cream.c400, fontSize: 12)),
              trailing: IconButton(
                tooltip: 'Copy link',
                icon: const Icon(Icons.copy_rounded, size: 18),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: url(l)));
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Link copied')));
                },
              ),
            ),
        ],
      ),
    );
  }

  /// Builds the Link field FOR you, in the exact shape the app and the
  /// website already open on a tap — an artist's screen, or a song already
  /// playing — instead of a hand-typed link silently falling back to the
  /// plain message screen over a typo or the wrong query string.
  Widget _linkPicker() {
    final c = context.read<PlayerController>();
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Link to an artist or a song',
            style: TextStyle(color: Cream.c200, fontSize: 14)),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _field(_linkArtist, 'Artist name', 120),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: FilledButton.tonal(
                  onPressed: _linkArtist.text.trim().isEmpty
                      ? null
                      : () => setState(() =>
                          _link.text = c.linkForArtist(_linkArtist.text.trim())),
                  child: const Text('Use'),
                ),
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _field(_linkSong, 'Song title', 200)),
              const SizedBox(width: 8),
              Expanded(child: _field(_linkSongBy, 'By (artist, optional)', 120)),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              onPressed: _linkSong.text.trim().isEmpty
                  ? null
                  : () => setState(() => _link.text = c.linkForTrack(Track(
                      title: _linkSong.text.trim(),
                      artist: _linkSongBy.text.trim().isEmpty
                          ? null
                          : _linkSongBy.text.trim()))),
              child: const Text('Use'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(TextEditingController c, String label, int max,
      {int lines = 1, String? help}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: c,
            maxLength: max,
            maxLines: lines,
            style: const TextStyle(color: Cream.c50, fontSize: 14.5),
            decoration: InputDecoration(
              labelText: label,
              labelStyle: const TextStyle(color: Cream.c400, fontSize: 13),
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (help != null)
            Text(help,
                style: const TextStyle(
                    color: Cream.c600, fontSize: 11.5, height: 1.35)),
        ],
      ),
    );
  }

  Widget _pick(String label, String value, Map<String, String> options,
      ValueChanged<String> onChanged) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DropdownButtonFormField<String>(
        value: value,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Cream.c400, fontSize: 13),
          border: const OutlineInputBorder(),
        ),
        items: [
          for (final e in options.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }

  /// The notification as a phone draws it, and where a tap lands.
  Widget _preview() {
    final title = _title.text.trim().isEmpty ? 'Your title' : _title.text.trim();
    final body =
        _body.text.trim().isEmpty ? 'The line under it.' : _body.text.trim();
    final link = safeBroadcastUrl(_link.text.trim());
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppInk.c700,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.music_note_rounded, color: Cream.c400, size: 14),
              const SizedBox(width: 6),
              Text('Mehfil · now',
                  style: const TextStyle(color: Cream.c400, fontSize: 11)),
            ],
          ),
          const SizedBox(height: 6),
          Text(title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Cream.c50, fontSize: 14, fontWeight: FontWeight.w700)),
          Text(body,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Cream.c200, fontSize: 12.5)),
          const SizedBox(height: 10),
          Text(
            link.isNotEmpty
                ? 'A tap opens $link'
                : 'A tap opens Mehfil with the message.',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Cream.c400, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}
