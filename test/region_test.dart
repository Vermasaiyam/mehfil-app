import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/market.dart';
import 'package:mehfil_app/services/region.dart';

void main() {
  test('Punjab leads with Punjabi, never repeats the main shelf language', () {
    const r = Region('IN', 'PB');
    expect(localLanguages(r, Market.india, 'hindi'), ['punjabi', 'english']);
    expect(localLanguages(r, Market.india, 'punjabi'), ['hindi', 'english']);
  });

  test('unknown region still fills the home; abroad gets English', () {
    expect(localLanguages(null, Market.india, 'hindi'), ['english']);
    expect(localLanguages(const Region('US', 'OH'), Market.global, 'english'), isEmpty);
    expect(localLanguages(const Region('US', 'OH'), Market.global, null), ['english']);
    expect(languageTitle('tamil'), 'Top Tamil songs');
  });

  test('themes come from the backend answer, anywhere in the world', () {
    const r = Region('JP', '13', 'Tokyo', [RegionTheme('Popular in Japan', ['YOASOBI'])]);
    expect(localThemes(r).single.title, 'Popular in Japan');
    expect(localThemes(null), isEmpty);
    expect(localThemes(const Region('IN', 'XX', 'Nowhere')), isEmpty);
  });

  test('the backend names the local language, down to the city', () {
    // Western Uttar Pradesh is Haryanvi, the east Bhojpuri; the state alone says nothing.
    const west = Region('IN', 'UP', 'Meerut', [], [], ['haryanvi']);
    const east = Region('IN', 'UP', 'Ballia', [], [], ['bhojpuri']);
    expect(localLanguages(west, Market.india, 'hindi'), ['haryanvi', 'english']);
    expect(localLanguages(east, Market.india, 'hindi'), ['bhojpuri', 'english']);
    // An older answer without languages falls back to the state's.
    expect(localLanguages(const Region('IN', 'PB', 'Amritsar'), Market.india, 'hindi'),
        ['punjabi', 'english']);
  });
}
