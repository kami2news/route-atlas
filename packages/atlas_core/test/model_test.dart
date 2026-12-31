import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

import 'helper.dart';

Service bus({double fare = 230, int trips = 50, int seats = 70}) => Service(
      mode: Mode.bus,
      structure: Structure.road,
      stops: const [Stop('西', a), Stop('東', b)],
      tripsPerDay: trips,
      seats: seats,
      fareYen: fare,
      speedKmh: 12,
    );

void main() {
  final model = load(grid: PopulationGrid([...town(a), ...town(b)]));

  test('人が住んでいない場所のバスの需要は 0', () {
    expect(simulate(load(grid: PopulationGrid(const [])), bus()).riders, 0);
  });

  test('運賃を上げるほど需要が減り、極端な運賃では 0 に近づく', () {
    double d(double fare) => simulate(model, bus(fare: fare)).demand;
    expect(d(0), greaterThan(d(230)));
    expect(d(230), greaterThan(d(1000)));
    expect(d(100000), lessThan(1));
    expect(simulate(model, bus(fare: 100000)).revenueYen, lessThan(100000));
  });

  test('定員が足りなければ乗車数は頭打ちになる', () {
    final r = simulate(model, bus(trips: 10, seats: 2));
    expect(r.riders, lessThan(r.demand));
    expect(r.riders, lessThanOrEqualTo(2 * 10 * 2 + 1e-6));
  });

  test('便数を増やすと需要と運行費が増える', () {
    final few = simulate(model, bus(trips: 20));
    final many = simulate(model, bus(trips: 120));
    expect(many.demand, greaterThan(few.demand));
    expect(many.operatingCostYen, greaterThan(few.operatingCostYen));
  });

  test('運賃・便数・速さの効き方が、調べられた弾力性の範囲に入る', () {
    // 運賃や便数を 1 % 変えたときに、人数が何 % 変わるか
    Service service(Mode m, {double fare = 1, double trips = 1, double fast = 1}) {
      final a = Assumptions.of(m);
      return Service(
          mode: m,
          stops: const [],
          tripsPerDay: (a.refTrips * trips).round(),
          seats: 100,
          fareYen: Assumptions.refFare(m, 8) * fare,
          speedKmh: a.refSpeed * fast);
    }

    double change(Mode m, Service s) =>
        serviceFactor(s, 8, Assumptions.of(m).refTrips) - 1;
    double fare(Mode m) => change(m, service(m, fare: 1.01)) / 0.01;
    double trips(Mode m) => change(m, service(m, trips: 1.1)) / 0.1;
    expect(fare(Mode.rail), inInclusiveRange(-0.6, -0.3));
    expect(fare(Mode.bus), inInclusiveRange(-0.6, -0.35));
    expect(trips(Mode.rail), inInclusiveRange(0.15, 0.6));
    expect(trips(Mode.bus), inInclusiveRange(0.3, 0.7));
  });

  test('距離の計算（東京駅から新大阪駅は約 400 km）', () {
    final km = const LatLon(35.6812, 139.7671)
        .kmTo(const LatLon(34.7335, 135.5002));
    expect(km, inInclusiveRange(390, 410));
  });
}
