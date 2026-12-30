import 'dart:convert';
import 'dart:io';

import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

Map<String, dynamic> read(String name) =>
    jsonDecode(File('../../data/$name').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  late PopulationGrid grid;
  late RailDemand rail;
  late List<Stop> stops;
  final parity = read('parity.json');

  setUpAll(() {
    grid = PopulationGrid.fromBytes(
        File('../../data/population.bin').readAsBytesSync());
    rail = RailDemand(read('model.json'), read('rail.json'));
    stops = [
      for (final (i, p) in (parity['stops'] as List).indexed)
        Stop('$i', LatLon((p[0] as num).toDouble(), (p[1] as num).toDouble()))
    ];
  });

  Service service({double fare = 250, int trips = 100}) => Service(
      mode: Mode.rail,
      stops: stops,
      tripsPerDay: trips,
      seats: 380,
      fareYen: fare,
      speedKmh: 35);

  test('Python で学習したモデルと同じ値になる', () {
    final got = rail.estimate(grid, [for (final s in stops) s.at],
        exclude: parity['exclude'] as String);
    final want = (parity['daily'] as List).cast<num>();
    expect(got.length, want.length);
    for (var i = 0; i < got.length; i++) {
      expect(got[i], closeTo(want[i], want[i] * 0.001), reason: '駅 $i');
    }
  });

  test('学習した推計でも、極端な運賃では需要がほぼ 0 になる', () {
    final base = simulate(grid, service(), rail: rail);
    expect(base.calibrated, isTrue);
    expect(base.demand, greaterThan(1000));
    expect(simulate(grid, service(fare: 100000), rail: rail).demand,
        lessThan(1));
  });

  test('区間の人数は乗車数を超えない', () {
    final r = simulate(grid, service(), rail: rail);
    for (final section in r.sectionRiders) {
      expect(section, lessThanOrEqualTo(r.riders + 1e-6));
    }
    expect(r.stopUse.reduce((a, b) => a + b), closeTo(2 * r.riders, 1));
  });
}
