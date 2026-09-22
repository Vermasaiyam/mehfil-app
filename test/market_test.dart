import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/market.dart';

/// Getting this wrong is not a small thing in either direction: a Bollywood
/// picker in Ohio, or — far worse — Taylor Swift as "Popular right now" for the
/// audience Mehfil actually has. The order of the signals is what protects the
/// second case, so that is what these check. Same cases as the website's
/// lib/market.test.mts.
void main() {
  const ist = 330;
  const est = -300;

  test('the clock decides where somebody is', () {
    expect(marketFor(ist, 'en-US'), Market.india); // India; the phone says en-US
    expect(marketFor(est, 'en-US'), Market.global);
    expect(marketFor(0, 'en-GB'), Market.global);
    expect(marketFor(240, 'en-GB'), Market.india); // Dubai
    expect(marketFor(345, 'en'), Market.india); // Kathmandu
    expect(marketFor(540, 'ja-JP'), Market.global); // Tokyo
  });

  test('an Indian-language phone is Indian wherever it is', () {
    expect(marketFor(est, 'hi-IN'), Market.india);
    expect(marketFor(est, 'ta'), Market.india);
    expect(marketFor(-480, 'pa-Guru-IN'), Market.india);
  });

  test('an en-GB phone in India is not British', () {
    // Plenty of phones in India are set to en-US or en-GB. Reading the region
    // literally would move the entire home audience onto the global shelves.
    expect(marketFor(ist, 'en-GB'), Market.india);
  });

  test('the region only speaks when there is no clock', () {
    expect(marketFor(null, 'en-IN'), Market.india);
    expect(marketFor(null, 'en-AE'), Market.india);
    expect(marketFor(null, 'en-US'), Market.global);
    expect(marketFor(null, 'sr-Latn'), Market.india); // a script is not a place
  });

  test('knowing nothing leaves Mehfil exactly as it was', () {
    expect(marketFor(null, null), Market.india);
    expect(marketFor(null, ''), Market.india);
  });

  test('each market has one catalogue language for the chart', () {
    // One, not a list: a chart mixed out of five languages is nobody's chart.
    expect(catalogueLanguage(Market.india), 'hindi');
    expect(catalogueLanguage(Market.global), 'english');
  });
}
