import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/config.dart';
import 'package:mehfil_app/services/deep_link_service.dart';

void main() {
  test('both of our hosts are ours, with or without www and in any case', () {
    expect(AppConfig.isOwnHost('mehfilmusic.vercel.app'), isTrue);
    expect(AppConfig.isOwnHost('mehfil-mu.vercel.app'), isTrue);
    expect(AppConfig.isOwnHost('WWW.Mehfilmusic.Vercel.App'), isTrue);
    expect(AppConfig.isOwnHost('mehfilmusic.vercel.app.evil.test'), isFalse);
    expect(AppConfig.isOwnHost('evil.test'), isFalse);
    expect(AppConfig.isOwnHost(''), isFalse);
    expect(AppConfig.isOwnHost(null), isFalse);
  });

  test('a page of our second host is an own-site page too', () {
    expect(isOwnSitePage('https://mehfil-mu.vercel.app/faq', 'mehfil-mu.vercel.app'), isTrue);
    expect(isOwnSitePage('https://mehfil-mu.vercel.app/', 'mehfil-mu.vercel.app'), isFalse);
  });
}
