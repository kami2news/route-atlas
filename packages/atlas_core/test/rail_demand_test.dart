import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

import 'helper.dart';

LatLon point(dynamic p) =>
    LatLon((p[0] as num).toDouble(), (p[1] as num).toDouble());

void main() {
  final model = load();
  final parities = (read('parity.json') as List).cast<Map<String, dynamic>>();
  final parity = parities.first;
  final stops = [
    for (final (i, p) in (parity['stops'] as List).indexed) Stop('$i', point(p))
  ];

  Service service({double fare = 250, int trips = 100}) => Service(
      mode: Mode.rail,
      stops: stops,
      tripsPerDay: trips,
      seats: 380,
      fareYen: fare,
      speedKmh: 35);

  test('鉄道は Python で学習したモデルと同じ値になる', () {
    for (final p in parities) {
      final got = model.rail.estimate(
          model.grid, [for (final s in p['stops'] as List) point(s)],
          exclude: p['exclude'] as String);
      final want = (p['daily'] as List).cast<num>();
      expect(got.length, want.length);
      for (var i = 0; i < got.length; i++) {
        expect(got[i], closeTo(want[i], want[i] * 0.001),
            reason: '${p['exclude']} 駅 $i');
      }
    }
  });

  test('バスは Python で当てはめた式と同じ値になる', () {
    for (final p in read('bus_air.json')['bus']['parity'] as List) {
      final want = (p[1] as num).toDouble();
      expect(model.busRiders([for (final q in p[0] as List) point(q)]),
          closeTo(want, want * 0.01));
    }
  });

  test('航空は Python で当てはめた式と同じ値になる', () {
    for (final p in read('bus_air.json')['air']['parity'] as List) {
      final want = (p[1] as num).toDouble();
      final ends = [
        for (final name in p[0] as List)
          model.airports.firstWhere((a) => a.name == name)
      ];
      expect(model.airPassengers(ends[0], ends[1]),
          closeTo(want, want * 0.01));
    }
  });

  test('大きな空港の駅は、空港の旅客のぶん多くなる', () {
    // 名鉄空港線。いちばん端の中部国際空港駅がほかの駅より多い
    final p = parities[1];
    final got = model.rail.estimate(
        model.grid, [for (final s in p['stops'] as List) point(s)],
        exclude: p['exclude'] as String);
    expect(got.reduce((a, b) => a > b ? a : b), greaterThan(10000));
  });

  test('新しく開業した路線の答え合わせが読める', () {
    expect(model.newLines.length, 16);
    for (final l in model.newLines) {
      expect(l.actual, greaterThan(0), reason: l.name);
      expect(l.estimate, greaterThan(0), reason: l.name);
    }
  });

  test('極端な運賃では鉄道の需要がほぼ 0 になる', () {
    expect(simulate(model, service()).demand, greaterThan(1000));
    expect(simulate(model, service(fare: 100000)).demand, lessThan(1));
  });

  test('区間の人数は乗車数を超えず、乗降の合計は乗車の 2 倍になる', () {
    final r = simulate(model, service());
    for (final section in r.sectionRiders) {
      expect(section, lessThanOrEqualTo(r.riders + 1e-6));
    }
    expect(r.stopUse.reduce((a, b) => a + b), closeTo(2 * r.riders, 1));
  });
}
