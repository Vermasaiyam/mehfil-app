import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/reel_notice.dart';

Map<String, Object?> r(String url, [Map<String, Object?> extra = const {}]) =>
    {'kind': 'video', 'url': url, ...extra};

void main() {
  test('only a file the feed never had counts as a new reel', () {
    final prev = {'reels': {'enabled': true, 'items': [r('a'), r('b', {'active': false})]}};
    final next = {
      'reels': {
        'enabled': true,
        'items': [r('c'), r('a'), r('b'), r('d', {'active': false}), {'kind': 'builtin', 'url': ''}],
      }
    };
    expect(newReels(prev, next).map((i) => i['url']), ['c']);
  });

  test('nothing is announced while the feed is off or when nothing was added', () {
    final items = [r('a')];
    expect(newReels({'reels': {'items': items}}, {'reels': {'enabled': false, 'items': [r('z')]}}), isEmpty);
    expect(newReels({'reels': {'items': items}}, {'reels': {'enabled': true, 'items': items}}), isEmpty);
    expect(newReels(null, {'reels': {'enabled': true, 'items': [r('q')]}}), hasLength(1));
  });

  test('the notice names one reel, counts several, and opens Spotlight', () {
    final one = reelNotice([r('a', {'title': 'Diwali offer', 'subtitle': 'Ends Sunday'})], 'Spotlight');
    expect(one.title, 'Diwali offer');
    expect(one.body, 'Ends Sunday');
    expect(one.link, endsWith('/spotlight'));
    expect(reelNotice([r('a'), r('b')], 'Spotlight').title, '2 new reels in Spotlight');
    expect(reelNotice([r('a')], '').title, 'New in Spotlight');
  });
}
