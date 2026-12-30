import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

/// [center] の周りに約 1 km 間隔で人口を並べた試験用の町。
List<Cell> town(LatLon center, {int half = 3, double pop = 5000}) => [
      for (var y = -half; y <= half; y++)
        for (var x = -half; x <= half; x++)
          Cell(LatLon(center.lat + y * 0.009, center.lon + x * 0.011), pop),
    ];

const a = LatLon(34.70, 135.50);
const b = LatLon(34.70, 135.58);

Service rail({double fare = 250, int trips = 100, int seats = 800}) => Service(
      mode: Mode.rail,
      stops: const [Stop('西', a), Stop('東', b)],
      tripsPerDay: trips,
      seats: seats,
      fareYen: fare,
      speedKmh: 40,
    );

void main() {
  final grid = PopulationGrid([...town(a), ...town(b)]);

  test('登録地点に頼らず、人が住む場所ならどこでも需要が出る', () {
    expect(simulate(grid, rail()).riders, greaterThan(0));
  });

  test('人が住んでいない場所では需要は 0', () {
    expect(simulate(PopulationGrid(const []), rail()).riders, 0);
  });

  test('運賃を上げるほど需要が減り、極端な運賃では 0 に近づく', () {
    double d(double fare) => simulate(grid, rail(fare: fare)).demand;
    expect(d(0), greaterThan(d(250)));
    expect(d(250), greaterThan(d(1000)));
    expect(d(100000), lessThan(1));
    expect(simulate(grid, rail(fare: 100000)).revenueYen, lessThan(100000));
  });

  test('定員が足りなければ乗車数は頭打ちになる', () {
    final r = simulate(grid, rail(trips: 10, seats: 2));
    expect(r.riders, lessThan(r.demand));
    expect(r.riders, lessThanOrEqualTo(2 * 10 * 2 + 1e-6));
  });

  test('便数を増やすと需要と運行費が増える', () {
    final few = simulate(grid, rail(trips: 20));
    final many = simulate(grid, rail(trips: 120));
    expect(many.demand, greaterThan(few.demand));
    expect(many.operatingCostYen, greaterThan(few.operatingCostYen));
  });

  test('利用圏の人口は停留所どうしで二重に数えない', () {
    final stops = const [Stop('1', a), Stop('2', a)];
    final two = catchments(grid, stops, Assumptions.rail);
    final one = catchments(grid, [stops.first], Assumptions.rail);
    expect(two.first + two.last, closeTo(one.single, 1e-6));
  });

  test('距離の計算（東京駅から新大阪駅は約 400 km）', () {
    final km = const LatLon(35.6812, 139.7671)
        .kmTo(const LatLon(34.7335, 135.5002));
    expect(km, inInclusiveRange(390, 410));
  });
}
