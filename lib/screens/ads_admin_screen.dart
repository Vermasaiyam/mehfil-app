import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ad_config.dart';
import '../services/ads_service.dart';
import '../services/profanity.dart';
import '../services/reel_notice.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/ads.dart';
import '../widgets/glass.dart';

/// The NirmaanAI promos, edited here and nowhere else.
///
/// Reachable only from the account sheet's admin row, which only appears for
/// an account with an `admin/{uid}` document — and the Firestore rules refuse
/// the write regardless, so this screen is convenience, not security.
///
/// Everything a listener can see is on this screen: the master switch, each
/// format, where it appears on the phone AND on the website, every creative,
/// every link. Nothing about an ad is hardcoded except the built-in card.
class AdsAdminScreen extends StatefulWidget {
  const AdsAdminScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const AdsAdminScreen());

  @override
  State<AdsAdminScreen> createState() => _AdsAdminScreenState();
}

/// The app screens an admin can tick, and the ids stored in the document.
const _appScreens = <String, String>{
  'home': 'Home',
  'search': 'Search',
  'library': 'Library',
  'playlist': 'Playlist / album',
  'account': 'Account',
};

/// The website pages, ticked here too — one document feeds both.
const _webPages = <String, String>{
  '/': 'Home',
  '/faq': 'FAQ',
  '/how-it-works': 'Features',
  '/download': 'Download',
  '/playlist': 'Playlist pages',
};

class _AdsAdminScreenState extends State<AdsAdminScreen> {
  late Map<String, Object?> _doc;

  /// The built-in creatives currently kept, in canonical order.
  List<String> get _house {
    final raw = _doc['house'];
    if (raw is! List) return kHouseAdIds;
    return [for (final id in kHouseAdIds) if (raw.contains(id)) id];
  }
  bool _saving = false;

  /// ON by default, as the owner asked: publishing a reel tells everyone, and the
  /// tap opens Spotlight. Untick it for a save that should stay quiet.
  bool _tellAll = true;

  /// The document as last loaded or saved. Save is live only while it differs.
  String _base = '';
  String _snapshot() {
    try {
      return jsonEncode(_doc);
    } catch (_) {
      return DateTime.now().toString(); // unencodable: treat as changed
    }
  }

  bool get _dirty => _snapshot() != _base;

  /// The one creative open in each format, by identity so it survives a reorder.
  final Map<String, Map<String, Object?>?> _open = {};

  @override
  void initState() {
    super.initState();
    _doc = _toDoc(context.read<AdsService>().config);
    _base = _snapshot();
  }

  /// The config as the document it came from, so an edit here never silently
  /// drops a field this build does not know about.
  Map<String, Object?> _toDoc(AdsConfig c) => {
        'enabled': c.enabled,
        'defaultLink': c.defaultLink,
        'utmCampaign': c.utmCampaign,
        'house': [...c.houseAds],
        'banner': {
          'enabled': c.banner.enabled,
          'app': c.banner.app,
          'web': c.banner.web,
          'appScreens': [...c.banner.screens],
          'webPages': [...c.banner.webPages],
          'position': c.banner.position,
          'rotateSeconds': c.banner.rotateSeconds,
          'items': [for (final i in c.banner.items) i.toMap()],
        },
        'popup': {
          'enabled': c.popup.enabled,
          'app': c.popup.app,
          'web': c.popup.web,
          'delaySeconds': c.popup.delaySeconds,
          'closeAfterSeconds': c.popup.closeAfterSeconds,
          'frequency': c.popup.frequency,
          'everyHours': c.popup.everyHours,
          'items': [for (final i in c.popup.items) i.toMap()],
        },
        'corner': {
          'enabled': c.corner.enabled,
          'app': c.corner.app,
          'web': c.corner.web,
          'side': c.corner.side,
          'items': [for (final i in c.corner.items) i.toMap()],
        },
        'listCard': {
          'enabled': c.listCard.enabled,
          'app': c.listCard.app,
          'web': c.listCard.web,
          'appScreens': [...c.listCard.screens],
          'webPages': [...c.listCard.webPages],
          'everyRows': c.listCard.everyRows,
          'items': [for (final i in c.listCard.items) i.toMap()],
        },
        'playerStrip': {
          'enabled': c.playerStrip.enabled,
          'app': c.playerStrip.app,
          'web': c.playerStrip.web,
          'items': [for (final i in c.playerStrip.items) i.toMap()],
        },
        'searchEmpty': {
          'enabled': c.searchEmpty.enabled,
          'app': c.searchEmpty.app,
          'web': c.searchEmpty.web,
          'items': [for (final i in c.searchEmpty.items) i.toMap()],
        },
        'reels': {
          'enabled': c.reels.enabled,
          'app': c.reels.app,
          'web': c.reels.web,
          'label': c.reels.label,
          'startMuted': c.reels.startMuted,
          'items': [for (final i in c.reels.items) i.toMap()],
        },
        'announce': {
          'enabled': c.announce.enabled,
          'web': c.announce.web,
          'items': [for (final i in c.announce.items) i.toMap()],
        },
        'audio': {
          'enabled': c.audio.enabled,
          'app': c.audio.app,
          'web': c.audio.web,
          'everySongs': c.audio.everySongs,
          'everyMinutes': c.audio.everyMinutes,
          'minGapMinutes': c.audio.minGapMinutes,
          'maxPerHour': c.audio.maxPerHour,
          'maxPerDay': c.audio.maxPerDay,
          'notBeforeSongs': c.audio.notBeforeSongs,
          'skipAfterSeconds': c.audio.skipAfterSeconds,
          'clipUrl': c.audio.clipUrl,
          'useBuiltin': c.audio.useBuiltin,
          'maxSeconds': c.audio.maxSeconds,
          'item': c.audio.item.toMap(),
          'items': _audioSpots(c),
        },
      };

  /// The audio spots as the editor holds them. A document written before an
  /// admin could add more than one has its single clip and card here as the
  /// first spot, so opening this screen and saving does not quietly drop it.
  static List<Map<String, Object?>> _audioSpots(AdsConfig c) {
    if (c.audio.items.isNotEmpty) {
      return [for (final i in c.audio.items) i.toMap()];
    }
    if (c.audio.clipUrl.isEmpty) return [];
    return [
      {...c.audio.item.toMap(), 'clipUrl': c.audio.clipUrl}
    ];
  }

  Map<String, Object?> _sec(String name) =>
      (_doc[name] as Map).cast<String, Object?>();

  void _set(String section, String key, Object? value) =>
      setState(() => _sec(section)[key] = value);

  List<Map<String, Object?>> _items(String section) =>
      ((_sec(section)['items'] as List?) ?? [])
          .cast<Map<String, Object?>>();

  /// Everything a listener reads goes through the same filter the feedback box
  /// uses — an admin is still a person typing into a box.
  String? _profanity() {
    for (final section in const [
      'banner', 'popup', 'corner', 'listCard', 'playerStrip', 'searchEmpty',
      'reels', 'audio'
    ]) {
      for (final item in _items(section)) {
        for (final key in const ['title', 'subtitle', 'cta']) {
          final v = (item[key] ?? '').toString();
          if (v.isNotEmpty && containsProfanity(v)) return profanityMessage;
        }
      }
    }
    final audioItem = (_sec('audio')['item'] as Map?)?.cast<String, Object?>();
    for (final key in const ['title', 'subtitle', 'cta']) {
      final v = (audioItem?[key] ?? '').toString();
      if (v.isNotEmpty && containsProfanity(v)) return profanityMessage;
    }
    return null;
  }

  Future<void> _save() async {
    final bad = _profanity();
    if (bad != null) {
      rootMessenger.showSnackBar(SnackBar(content: Text(bad)));
      return;
    }
    setState(() => _saving = true);
    final before = _base;
    final ok = await context.read<AdsService>().save(_doc);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _base = _snapshot();
    });
    var message = ok ? 'Ads saved.' : 'Could not save. Check your connection.';
    // A test build with a local override never sends a real notification.
    if (ok && _tellAll && !context.read<AdsService>().usingOverride) {
      Map? was;
      try {
        was = jsonDecode(before) as Map?;
      } catch (_) {}
      final fresh = newReels(was, _doc);
      if (fresh.isNotEmpty) {
        final sent = await announceReels(
            fresh, (_sec('reels')['label'] ?? '').toString());
        message = sent
            ? 'Saved, and everyone was told about '
                '${fresh.length == 1 ? 'the new reel' : '${fresh.length} new reels'}.'
            : 'Saved, but the notification could not be sent — send it from Notifications.';
      }
    }
    rootMessenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final ads = context.watch<AdsService>();
    return Scaffold(
      backgroundColor: AppInk.c900,
      appBar: AppBar(
        backgroundColor: AppInk.c900,
        title: const Text('Ads'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: (_saving || !_dirty) ? null : _save,
              child: Text(_saving ? 'Saving…' : _dirty ? 'Save changes' : 'Saved'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (ads.usingOverride)
              _note('A local override is active (MEHFIL_ADS_OVERRIDE), so this '
                  'device is NOT showing the saved document. Saving still '
                  'writes the real one.'),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _tellAll && !ads.usingOverride,
              onChanged: ads.usingOverride
                  ? null
                  : (v) => setState(() => _tellAll = v ?? true),
              title: const Text('Tell everyone when I publish a new reel'),
              subtitle: const Text('The notification opens Spotlight.'),
            ),
            _card([
              SwitchListTile(
                value: _doc['enabled'] == true,
                onChanged: (v) => setState(() => _doc['enabled'] = v),
                title: const Text('Show ads'),
                subtitle: const Text(
                    'The master switch. Off means nothing appears anywhere, '
                    'on the phone or the website.'),
              ),
              _text(
                label: 'Default link (https, optional)',
                value: (_doc['defaultLink'] ?? '').toString(),
                onChanged: (v) => setState(() => _doc['defaultLink'] = v),
                hint: 'https://nirmaan.ai',
                help: 'Where an ad goes when it has no link of its own. Leave '
                    'it blank and ads open nothing unless you give one a link '
                    '— a poster rather than a button.',
              ),
              _text(
                label: 'UTM campaign (optional)',
                value: (_doc['utmCampaign'] ?? '').toString(),
                onChanged: (v) => setState(() => _doc['utmCampaign'] = v),
                hint: 'diwali',
              ),
            ]),
            _card([
              const ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Built-in creatives'),
                subtitle: Text(
                    'What a format shows when you have given it no pictures '
                    'of your own. Untick the ones you do not want. Untick '
                    'them all and a format with no pictures shows nothing.'),
              ),
              for (final id in kHouseAdIds)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _house.contains(id),
                  onChanged: (v) => setState(() {
                    final kept = _house.toSet();
                    v ? kept.add(id) : kept.remove(id);
                    // Canonical order, always — the list is a selection, not
                    // an ordering, and a stored order nobody chose is a bug
                    // waiting to be reported as "they swapped around".
                    _doc['house'] = [
                      for (final k in kHouseAdIds) if (kept.contains(k)) k
                    ];
                  }),
                  title: Text(kHouseAdsById[id]!.title),
                  subtitle: Text(
                    kHouseAdsById[id]!.subtitle,
                    style: TextStyle(color: Cream.c400, fontSize: 11.5),
                  ),
                ),
              const SizedBox(height: 6),
              for (final id in _house)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AdCreative(
                    item: kHouseAdsById[id]!,
                    format: 'preview',
                    height: 56,
                  ),
                ),
            ]),
            _format(
              name: 'banner',
              title: 'Banner',
              hint: 'A strip inside the screen. 320×50 on a phone, 728×90 on '
                  'a wide screen.',
              extra: [
                _screens('banner'),
                _web('banner'),
                _choice(
                  label: 'Position',
                  value: (_sec('banner')['position'] ?? 'bottom').toString(),
                  options: const {'top': 'Top', 'bottom': 'Bottom'},
                  onChanged: (v) => _set('banner', 'position', v),
                ),
                _number(
                  label: 'Rotate every (seconds)',
                  value: (_sec('banner')['rotateSeconds'] as num?)?.toInt() ?? 8,
                  min: 3,
                  max: 60,
                  onChanged: (v) => _set('banner', 'rotateSeconds', v),
                ),
              ],
            ),
            _format(
              name: 'popup',
              title: 'Opening popup',
              hint: 'A card when the app opens or the site loads. '
                  'Recommended image 1080×1350.',
              extra: [
                _number(
                  label: 'Show after (seconds)',
                  value: (_sec('popup')['delaySeconds'] as num?)?.toInt() ?? 2,
                  min: 0,
                  max: 30,
                  onChanged: (v) => _set('popup', 'delaySeconds', v),
                ),
                _number(
                  label: 'Close button appears after (seconds)',
                  value:
                      (_sec('popup')['closeAfterSeconds'] as num?)?.toInt() ?? 1,
                  min: 0,
                  max: 5,
                  onChanged: (v) => _set('popup', 'closeAfterSeconds', v),
                ),
                _choice(
                  label: 'How often',
                  value: (_sec('popup')['frequency'] ?? 'session').toString(),
                  options: const {
                    'session': 'Once per session',
                    'daily': 'Once a day',
                    'hours': 'Every N hours',
                  },
                  onChanged: (v) => _set('popup', 'frequency', v),
                ),
                if ((_sec('popup')['frequency'] ?? '') == 'hours')
                  _number(
                    label: 'N hours',
                    value: (_sec('popup')['everyHours'] as num?)?.toInt() ?? 6,
                    min: 1,
                    max: 168,
                    onChanged: (v) => _set('popup', 'everyHours', v),
                  ),
              ],
            ),
            _format(
              name: 'corner',
              title: 'Corner reel',
              hint: 'A small floating 9:16 card. Recommended 540×960.',
              extra: [
                _choice(
                  label: 'Side',
                  value: (_sec('corner')['side'] ?? 'right').toString(),
                  options: const {'left': 'Bottom left', 'right': 'Bottom right'},
                  onChanged: (v) => _set('corner', 'side', v),
                ),
              ],
            ),
            _format(
              name: 'listCard',
              title: 'Sponsored row in lists',
              hint: 'A card between rows. Recommended 1200×400.',
              extra: [
                _screens('listCard'),
                _web('listCard'),
                _number(
                  label: 'After every N rows',
                  value: (_sec('listCard')['everyRows'] as num?)?.toInt() ?? 6,
                  min: 2,
                  max: 50,
                  onChanged: (v) => _set('listCard', 'everyRows', v),
                ),
              ],
            ),
            _format(
              name: 'playerStrip',
              title: 'Player strip',
              hint: 'A thin strip under the artwork on the full player. '
                  'Recommended 1200×150.',
            ),
            _format(
              name: 'searchEmpty',
              title: 'Search promo',
              hint: 'Shown on the search screen before anything is typed. '
                  'Recommended 1200×600.',
            ),
            _format(
              name: 'reels',
              title: 'Spotlight feed (its own tab)',
              hint: 'A full-screen vertical feed, swiped like Instagram. '
                  'Each item is a video or an image with words over it. '
                  'Recommended 1080×1920 (9:16), video up to 5 MB.',
              extra: [
                _text(
                  label: 'Tab name',
                  value: (_sec('reels')['label'] ?? kDefaultReelsLabel).toString(),
                  hint: kDefaultReelsLabel,
                  help: 'What the fourth tab is called. Keep it to one short '
                      'word — four tabs share the bar.',
                  onChanged: (v) => _set('reels', 'label', v),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 4),
                  child: _check(
                    label: 'Start with the sound off',
                    value: _sec('reels')['startMuted'] == true,
                    onChanged: (v) => _set('reels', 'startMuted', v),
                  ),
                ),
                _note(
                  'The tab only appears once this is on AND has at least one '
                  'video or image in it.',
                ),
              ],
            ),
            _format(
              name: 'announce',
              title: 'Website announcement bar',
              hint: 'A dismissible strip across the top of the website only.',
            ),
            _audio(),
            const SizedBox(height: 24),
            _note(
              'Paste an https link to an image or video. Image png/jpg/webp up '
              'to 1 MB; video mp4/webm up to 5 MB and 15 s, always muted.',
            ),
          ],
        ),
      ),
    );
  }

  // ── building blocks ──────────────────────────────────────────────────────

  Widget _card(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: GlassPanel(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
      );

  Widget _chip(String text, bool on) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: (on ? const Color(0xFF4F46E5) : Colors.white)
              .withValues(alpha: on ? 0.9 : 0.1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text,
            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
      );

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(text,
            style: TextStyle(color: Cream.c400, fontSize: 12, height: 1.4)),
      );

  Widget _format({
    required String name,
    required String title,
    required String hint,
    List<Widget> extra = const [],
  }) {
    final section = _sec(name);
    final on = section['enabled'] == true;
    return _card([
      SwitchListTile(
        value: on,
        onChanged: (v) => _set(name, 'enabled', v),
        title: Row(children: [
          Flexible(child: Text(title)),
          const SizedBox(width: 8),
          _chip(on
              ? '${_items(name).length} creative${_items(name).length == 1 ? '' : 's'}'
              : 'Off', on),
        ]),
        subtitle: Text(hint),
      ),
      if (on) ...[
        // Where it runs. Both to begin with; either can be turned off so a
        // format runs on the phone only, or the website only.
        if (name != 'announce')
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 4),
            child: Row(
              children: [
                Expanded(
                  child: _check(
                    label: 'In the app',
                    value: section['app'] != false,
                    onChanged: (v) => _set(name, 'app', v),
                  ),
                ),
                Expanded(
                  child: _check(
                    label: 'On the website',
                    value: section['web'] != false,
                    onChanged: (v) => _set(name, 'web', v),
                  ),
                ),
              ],
            ),
          ),
        ...extra,
        const SizedBox(height: 8),
        _itemsEditor(name),
      ],
    ]);
  }

  /// A plain labelled checkbox — the admin screen's smallest control.
  Widget _check({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Checkbox(value: value, onChanged: (v) => onChanged(v ?? false)),
          Flexible(
            child: Text(label,
                style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }

  Widget _screens(String section) {
    final ticked = ((_sec(section)['appScreens'] as List?) ?? []).cast<String>();
    return _ticks(
      label: 'App screens',
      options: _appScreens,
      ticked: ticked,
      onChanged: (v) => _set(section, 'appScreens', v),
    );
  }

  Widget _web(String section) {
    final ticked = ((_sec(section)['webPages'] as List?) ?? []).cast<String>();
    return _ticks(
      label: 'Website pages',
      options: _webPages,
      ticked: ticked,
      onChanged: (v) => _set(section, 'webPages', v),
    );
  }

  Widget _ticks({
    required String label,
    required Map<String, String> options,
    required List<String> ticked,
    required ValueChanged<List<String>> onChanged,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: Cream.c400, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final e in options.entries)
                  FilterChip(
                    label: Text(e.value),
                    selected: ticked.contains(e.key),
                    onSelected: (sel) {
                      final next = [...ticked];
                      sel ? next.add(e.key) : next.remove(e.key);
                      onChanged(next);
                    },
                  ),
              ],
            ),
          ],
        ),
      );

  Widget _choice({
    required String label,
    required String value,
    required Map<String, String> options,
    required ValueChanged<String> onChanged,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
                child: Text(label,
                    style: TextStyle(color: Cream.c400, fontSize: 12))),
            DropdownButton<String>(
              value: options.containsKey(value) ? value : options.keys.first,
              dropdownColor: AppInk.c700,
              items: [
                for (final e in options.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => v == null ? null : onChanged(v),
            ),
          ],
        ),
      );

  Widget _number({
    required String label,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
                child: Text('$label ($min–$max)',
                    style: TextStyle(color: Cream.c400, fontSize: 12))),
            IconButton(
              onPressed: value > min ? () => onChanged(value - 1) : null,
              icon: const Icon(Icons.remove_circle_outline),
            ),
            Text('$value'),
            IconButton(
              onPressed: value < max ? () => onChanged(value + 1) : null,
              icon: const Icon(Icons.add_circle_outline),
            ),
          ],
        ),
      );

  Widget _text({
    required String label,
    required String value,
    required ValueChanged<String> onChanged,
    String? hint,
    String? help,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              initialValue: value,
              onChanged: onChanged,
              maxLength: kMaxAdString,
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                labelText: label,
                hintText: hint,
                counterText: '',
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
            if (help != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(help,
                    style: TextStyle(color: Cream.c400, fontSize: 11.5)),
              ),
          ],
        ),
      );

  /// Backup links for the SAME picture/clip above — tried in order if it
  /// (then each one before it) fails to load, up to [kMaxFallbackUrls].
  Widget _fallbackLinksEditor(Map<String, dynamic> item) {
    final links =
        ((item['fallbackUrls'] as List?) ?? const []).map((e) => e.toString()).toList();
    void set(List<String> next) => setState(() => item['fallbackUrls'] = next);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Backup links (tried in order if the one above fails)',
              style: TextStyle(color: Cream.c400, fontSize: 12)),
          for (var i = 0; i < links.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      key: ValueKey('fallback-$i-${links.length}'),
                      initialValue: links[i],
                      maxLength: kMaxAdString,
                      style: const TextStyle(fontSize: 14),
                      decoration: const InputDecoration(
                        counterText: '',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) {
                        final next = [...links];
                        next[i] = v;
                        set(next);
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove backup link',
                    onPressed: () {
                      final next = [...links]..removeAt(i);
                      set(next);
                    },
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
          if (links.length < kMaxFallbackUrls)
            TextButton(
              onPressed: () => set([...links, '']),
              child: Text('+ Add a backup link (${links.length}/$kMaxFallbackUrls)'),
            ),
        ],
      ),
    );
  }

  Widget _itemsEditor(String section, {bool audio = false}) {
    final items = _items(section);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          items.isEmpty
              ? (audio
                  ? 'No spots of your own — only the built-in NirmaanAI one plays.'
                  : 'No creatives — the built-in NirmaanAI card is shown.')
              : audio
                  ? 'Spots (${items.length}) — they play in turn, '
                      'one per break'
                  : 'Creatives (${items.length})',
          style: TextStyle(color: Cream.c400, fontSize: 12),
        ),
        // Drag a row by its handle to put the reels (or creatives) in the order
        // they run: the first one is the first shown.
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorder: (from, to) => setState(() {
            if (to > from) to -= 1;
            items.insert(to, items.removeAt(from));
          }),
          children: [
            for (var i = 0; i < items.length; i++)
              _itemEditor(section, i, items[i], audio: audio),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => setState(() {
                      final fresh = <String, Object?>{'kind': 'builtin'};
                      // The newest goes FIRST: the latest reel is seen first.
                      items.insert(0, fresh);
                      _open[section] = fresh; // opens it, folds the rest
                    }),
            icon: const Icon(Icons.add),
            label: Text(audio ? 'Add a spot' : 'Add creative'),
          ),
        ),
        if (items.length > 1)
          Center(
            child: TextButton(
              onPressed: () => setState(() {
                final r = items.reversed.toList();
                items
                  ..clear()
                  ..addAll(r);
                _open[section] = null;
              }),
              child: const Text('Reverse the order (oldest ↔ newest)'),
            ),
          ),
        if (items.isNotEmpty)
          Center(
            child: TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text('Delete all ${items.length} here?'),
                    content: const Text(
                        'Switch them off instead to keep them for later.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Keep')),
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Delete all')),
                    ],
                  ),
                );
                if (ok != true || !mounted) return;
                setState(() {
                  items.clear();
                  _open[section] = null;
                });
              },
              child: Text('Delete all',
                  style: TextStyle(color: Colors.red.shade300)),
            ),
          ),
      ],
    );
  }

  /// A reel as the Spotlight feed shows it: a 9:16 card with the words over the
  /// picture (a clip shows its first frame), not the banner strip the other
  /// formats use.
  Widget _reelPreview(AdItem item) {
    var poster = item.url;
    final u = Uri.tryParse(item.url);
    if (item.isVideo && u != null && u.host == 'res.cloudinary.com') {
      poster = item.url.replaceFirst(RegExp(r'\.[A-Za-z0-9]+(\?.*)?$'), '.jpg');
    }
    const white = TextStyle(color: Colors.white, fontWeight: FontWeight.w700);
    return Center(
      child: SizedBox(
        width: 130,
        child: AspectRatio(
          aspectRatio: 9 / 16,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.black),
                if (item.url.isNotEmpty && !item.isBuiltin)
                  Image.network(poster,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                if (item.isBuiltin || item.url.isEmpty)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(10),
                      child: Text('Add a picture or video link',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white54, fontSize: 11)),
                    ),
                  ),
                if (item.isVideo)
                  const Center(
                      child: Icon(Icons.play_circle_outline,
                          color: Colors.white70, size: 36)),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x73000000), Colors.transparent, Color(0xBF000000)],
                    ),
                  ),
                ),
                if (item.overlay)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item.title.isNotEmpty)
                          Text(item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: white.copyWith(fontSize: 12)),
                        if (item.subtitle.isNotEmpty)
                          Text(item.subtitle,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70, fontSize: 9.5)),
                        if (item.showCta)
                          Container(
                            margin: const EdgeInsets.only(top: 5),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(10)),
                            child: Text(item.cta.isEmpty ? 'Get started' : item.cta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.black, fontSize: 9, fontWeight: FontWeight.w700)),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _itemEditor(String section, int index, Map<String, Object?> item,
      {bool audio = false}) {
    final kind = (item['kind'] ?? 'builtin').toString();
    final preview = AdItem.parse(item) ?? const AdItem();
    final open = identical(_open[section], item);
    final title = (item['title'] ?? '').toString();
    final url = (item['url'] ?? '').toString();
    final summary = title.isNotEmpty
        ? title
        : url.isNotEmpty
            ? url.split('/').last
            : 'Built-in card';
    final icon = kind == 'video'
        ? Icons.play_circle_outline
        : kind == 'image'
            ? Icons.image_outlined
            : Icons.view_agenda_outlined;
    return Padding(
      key: ObjectKey(item),
      padding: const EdgeInsets.only(top: 8),
      child: GlassPanel(
        padding: const EdgeInsets.all(4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () =>
                  setState(() => _open[section] = open ? null : item),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
                child: Row(children: [
                  CircleAvatar(
                    radius: 11,
                    backgroundColor: const Color(0xFF4F46E5),
                    child: Text('${index + 1}',
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.white)),
                  ),
                  const SizedBox(width: 8),
                  Icon(icon, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(summary + (item['active'] == false ? ' (off)' : ''),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                  Switch(
                    value: item['active'] != false,
                    onChanged: (v) => setState(() => item['active'] = v),
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Delete this creative?'),
                          content: const Text(
                              'Switch it off instead to keep it for later.'),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('Keep')),
                            TextButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('Delete')),
                          ],
                        ),
                      );
                      if (ok != true || !mounted) return;
                      setState(() {
                        _items(section).remove(item);
                        _open[section] = null;
                      });
                    },
                    icon: const Icon(Icons.delete_outline, size: 18),
                  ),
                  // Press and drag to reorder.
                  ReorderableDragStartListener(
                    index: index,
                    child: const Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(Icons.drag_indicator, size: 22),
                    ),
                  ),
                  Icon(open ? Icons.expand_less : Icons.expand_more),
                  const SizedBox(width: 4),
                ]),
              ),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _choice(
                    label: 'Type',
                    value: kind,
                    options: const {
                      'builtin': 'Built-in card',
                      'image': 'Image',
                      'video': 'Video (muted)',
                    },
                    onChanged: (v) => setState(() => item['kind'] = v),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  onPressed: () =>
                      setState(() {
                    _items(section).removeAt(index);
                    _open[section] = null;
                  }),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            if (audio)
              _text(
                label: 'Sound file (https, mp3/m4a/ogg — blank = the built-in '
                    'NirmaanAI clip)',
                value: (item['clipUrl'] ?? '').toString(),
                onChanged: (v) => setState(() => item['clipUrl'] = v),
              ),
            if (kind != 'builtin')
              _text(
                label: kind == 'video'
                    ? 'Video URL (https, mp4/webm, ≤5 MB, ≤15 s)'
                    : 'Image URL (https, png/jpg/webp, ≤1 MB)',
                value: (item['url'] ?? '').toString(),
                onChanged: (v) => setState(() => item['url'] = v),
              ),
            if (kind != 'builtin') _fallbackLinksEditor(item),
            _text(
              label: 'Title',
              value: (item['title'] ?? '').toString(),
              onChanged: (v) => setState(() => item['title'] = v),
            ),
            _text(
              label: 'Subtitle',
              value: (item['subtitle'] ?? '').toString(),
              onChanged: (v) => setState(() => item['subtitle'] = v),
            ),
            _check(
              label: 'Show a button on the ad',
              value: item['showCta'] != false,
              onChanged: (v) => setState(() => item['showCta'] = v),
            ),
            if (item['showCta'] != false)
              _text(
                label: 'Button label (blank = "Get started")',
                value: (item['cta'] ?? '').toString(),
                onChanged: (v) => setState(() => item['cta'] = v),
              ),
            _check(
              label: 'This one opens nothing (a plain message)',
              value: item['noLink'] == true,
              onChanged: (v) => setState(() => item['noLink'] = v),
            ),
            if (item['noLink'] != true)
              _text(
                label: 'Link (https, blank = the default link)',
                value: (item['link'] ?? '').toString(),
                onChanged: (v) => setState(() => item['link'] = v),
              ),
            // Your own picture AND the wording, rather than one or the other.
            if (kind != 'builtin')
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: item['overlay'] != false,
                onChanged: (v) => setState(() => item['overlay'] = v),
                title: const Text('Show the words over the picture'),
                subtitle: Text(
                  'Off = the picture on its own, for artwork that already '
                  'has the message in it.',
                  style: TextStyle(color: Cream.c400, fontSize: 11.5),
                ),
              ),
            const SizedBox(height: 8),
            Text('Preview', style: TextStyle(color: Cream.c400, fontSize: 12)),
            const SizedBox(height: 6),
            // A reel is a tall phone-shaped card, not a banner strip.
            if (section == 'reels')
              _reelPreview(preview)
            else
              AdCreative(
                item: preview,
                format: 'preview',
                height: 72,
                radius: 10,
              ),
          ],
        ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _audio() {
    final a = _sec('audio');
    final on = a['enabled'] == true;
    return _card([
      SwitchListTile(
        value: on,
        onChanged: (v) => _set('audio', 'enabled', v),
        title: const Text('Audio ad between songs'),
        subtitle: const Text(
            'Plays only at a track boundary, never cutting a song. '
            'Audio mp3/m4a/ogg, up to 30 s and 1 MB.'),
      ),
      if (on) ...[
        _number(
          label: 'After every N songs (0 = off)',
          value: (a['everySongs'] as num?)?.toInt() ?? 0,
          min: 0,
          max: 50,
          onChanged: (v) => _set('audio', 'everySongs', v),
        ),
        _number(
          label: 'Or after M minutes (0 = off)',
          value: (a['everyMinutes'] as num?)?.toInt() ?? 0,
          min: 0,
          max: 240,
          onChanged: (v) => _set('audio', 'everyMinutes', v),
        ),
        _number(
          label: 'Minimum gap between ads (minutes)',
          value: (a['minGapMinutes'] as num?)?.toInt() ?? 15,
          min: 0,
          max: 240,
          onChanged: (v) => _set('audio', 'minGapMinutes', v),
        ),
        _number(
          label: 'Most per hour (0 = no cap)',
          value: (a['maxPerHour'] as num?)?.toInt() ?? 2,
          min: 0,
          max: 20,
          onChanged: (v) => _set('audio', 'maxPerHour', v),
        ),
        _number(
          label: 'Most per day (0 = no cap)',
          value: (a['maxPerDay'] as num?)?.toInt() ?? 8,
          min: 0,
          max: 100,
          onChanged: (v) => _set('audio', 'maxPerDay', v),
        ),
        _number(
          label: 'Not before the first K songs',
          value: (a['notBeforeSongs'] as num?)?.toInt() ?? 2,
          min: 0,
          max: 20,
          onChanged: (v) => _set('audio', 'notBeforeSongs', v),
        ),
        _number(
          label: 'Skippable after (seconds, 0 = not skippable)',
          value: (a['skipAfterSeconds'] as num?)?.toInt() ?? 5,
          min: 0,
          max: 30,
          onChanged: (v) => _set('audio', 'skipAfterSeconds', v),
        ),
        SwitchListTile(
          value: a['useBuiltin'] != false,
          onChanged: (v) => _set('audio', 'useBuiltin', v),
          title: const Text('Include the built-in NirmaanAI spot'),
          subtitle: const Text(
              'It plays in turn with your own spots below. Off = only yours.'),
        ),
        _itemsEditor('audio', audio: true),
      ],
    ]);
  }
}
