import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/network_quality.dart';

void main() {
  test('offline dominates every other signal', () {
    expect(classifyQuality(online: false, recentLatenciesMs: const [50], recentFailures: 0),
        NetworkQuality.offline);
  });
  test('quiet/fast network is GOOD', () {
    expect(classifyQuality(online: true, recentLatenciesMs: const [], recentFailures: 0),
        NetworkQuality.good);
    expect(classifyQuality(online: true, recentLatenciesMs: const [200, 300], recentFailures: 0),
        NetworkQuality.good);
  });
  test('elevated latency or a failure → POOR', () {
    expect(classifyQuality(online: true, recentLatenciesMs: const [1500], recentFailures: 0),
        NetworkQuality.poor);
    expect(classifyQuality(online: true, recentLatenciesMs: const [200], recentFailures: 1),
        NetworkQuality.poor);
  });
  test('very high latency or many failures → VERY_POOR', () {
    expect(classifyQuality(online: true, recentLatenciesMs: const [3000], recentFailures: 0),
        NetworkQuality.veryPoor);
    expect(classifyQuality(online: true, recentLatenciesMs: const [200], recentFailures: 3),
        NetworkQuality.veryPoor);
  });
}
