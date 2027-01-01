import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

import 'helper.dart';

double sum(Iterable<double> v) => v.fold(0.0, (x, y) => x + y);

/// 合計が合う、負の数や数でない値が出ない、など、どんな路線でも成り立つこと。
void check(DemandModel model, Scenario s, String why) {
  final site = Site.of(model, s.mode, s.stops);
  final r = simulate(model, s.service, site: site);
  final near = closeTo;
  for (final v in [
    r.demand, r.riders, r.peakLoad, r.lengthKm, r.revenueYen,
    r.operatingCostYen, r.constructionOku, r.density, r.parallelRiders,
    ...r.sectionRiders, ...r.sectionKm, ...r.stopUse,
    ...r.sectionRevenueYen, ...r.sectionCostYen,
  ]) {
    expect(v.isFinite && v >= -1e-6, isTrue, reason: '$why: $v');
  }
  double slack(double v) => math.max(1e-3, v.abs() * 1e-9);
  expect(sum(r.stopUse), near(2 * r.riders, slack(r.riders)), reason: why);
  expect(sum(r.sectionCostYen),
      near(r.operatingCostYen, slack(r.operatingCostYen)), reason: why);
  expect(sum(r.sectionRevenueYen), near(r.revenueYen, slack(r.revenueYen)),
      reason: why);
  final pairs = pairRiders(site, s.service, r);
  expect(sum([for (final row in pairs) ...row]),
      near(r.riders, slack(r.riders)), reason: why);
  final back = Scenario.fromLink(s.toLink());
  expect(back?.toJson(), s.toJson(), reason: why);
}

void main() {
  final model = load();
  const c = LatLon(34.66, 135.54); // a と b の間を外した場所
  Scenario two(Mode m, {List<LatLon> via = const [], Structure? st}) =>
      Scenario.initial(m, name: '試し', stops: [
        Stop('西', a, via: via, structure: st),
        const Stop('東', b),
      ]);

  test('曲げると長くなり、少し曲げただけで短くなることはない', () {
    final straight = sectionLength(Mode.rail, const Stop('', a), b);
    expect(sectionLength(Mode.rail, const Stop('', a, via: [c]), b),
        greaterThan(straight));
    const little = LatLon(34.7001, 135.54);
    expect(sectionLength(Mode.rail, const Stop('', a, via: [little]), b),
        closeTo(straight, 1e-9));
  });

  test('鉄道は、遠回りするほど乗る人が減る', () {
    for (final perKm in [0.0, 20.0]) {
      var before = double.infinity;
      for (final south in [34.70, 34.68, 34.65, 34.60, 34.50, 34.20]) {
        final s = two(Mode.rail, via: [LatLon(south, 135.54)])
            .copyWith(farePerKm: perKm);
        final d = simulate(model, s.service).demand;
        expect(d, lessThanOrEqualTo(before), reason: '$perKm 円/km、緯度 $south');
        before = d;
      }
      final plain = two(Mode.rail).copyWith(farePerKm: perKm);
      expect(before, lessThan(simulate(model, plain.service).demand * 0.2));
    }
  });

  test('バスは、曲がり角を通る道の人口で人数が変わる', () {
    final plain = two(Mode.bus), bent = two(Mode.bus, via: const [c]);
    expect(simulate(model, bent.service).demand,
        isNot(closeTo(simulate(model, plain.service).demand, 1)));
  });

  test('区間ごとの造りで、その区間の建設費と走らせる費用だけが変わる', () {
    final stops = [
      const Stop('1', a), const Stop('2', c), const Stop('3', b),
    ];
    final s = Scenario.initial(Mode.rail, stops: stops);
    final mixed = s.copyWith(stops: [
      stops[0].copyWith(structure: () => Structure.tunnel),
      stops[1].copyWith(structure: () => Structure.existing),
      stops[2],
    ]);
    final r = simulate(model, s.service), m = simulate(model, mixed.service);
    expect(m.riders, closeTo(r.riders, 1e-6));
    expect(m.constructionOku, closeTo(m.sectionKm[0] * 221, 1e-6));
    expect(m.sectionCostYen[0], closeTo(r.sectionCostYen[0] * 1093 / 577, 1));
    expect(m.sectionCostYen[1], closeTo(r.sectionCostYen[1], 1e-6));
    // 自分で決めた単価は、造りを決めていない区間だけに効く
    final own = simulate(model, mixed.copyWith(okuPerKm: () => 500).service);
    expect(own.constructionOku, closeTo(m.constructionOku, 1e-6));
  });

  test('前の形式の路線が読め、終点に付いた区間の性質は消える', () {
    final old = Scenario.fromJson({
      'mode': 'rail',
      'stops': [
        ['西', 34.7, 135.5],
        ['東', 34.7, 135.58, {'via': [[34.6, 135.6]], 'structure': 'tunnel'}],
      ],
    });
    expect(old.stops[0].via, isEmpty);
    expect(old.stops[1].via, isEmpty);
    expect(old.stops[1].structure, isNull);
  });

  test('壊れた区間の性質や、範囲の外の場所で落ちない', () {
    Scenario read(Mode m, List<dynamic> first) => Scenario.fromJson({
          'mode': m.name,
          'stops': [first, ['東', 34.7, 135.58]],
        });
    final odd = read(Mode.rail, ['西', 34.7, 135.5, {'structure': 'air'}]);
    expect(odd.stops[0].structure, isNull);
    final air = read(Mode.air, ['西', 34.7, 135.5, {'via': [[35, 135]]}]);
    expect(air.stops[0].via, isEmpty);
    final many = read(Mode.rail, [
      '西', 34.7, 135.5,
      {'via': [for (var i = 0; i < 999; i++) [34.7, 135.5 + i / 1e4]]},
    ]);
    expect(many.stops[0].via.length, Scenario.maxVia);
    for (final bad in [
      ['西', 999, 135.5],
      ['西', 34.7, 135.5, {'via': [[999, 0]]}],
      ['西', 34.7, 135.5, {'via': ['x']}],
      ['西'],
    ]) {
      expect(() => read(Mode.rail, bad), throwsA(anything), reason: '$bad');
    }
  });

  test('条件を両端まで振っても、合計が合う', () {
    for (final m in Mode.values) {
      for (final trips in [1, 1000]) {
        for (final seats in [1, 5000]) {
          for (final fare in [0.0, 200000.0]) {
            for (final speed in [1.0, 1000.0]) {
              check(
                  model,
                  two(m, via: m == Mode.air ? const [] : const [c]).copyWith(
                      trips: trips, seats: seats, fare: fare, speed: speed,
                      farePerKm: fare == 0 ? 0 : 200),
                  '${m.name} $trips 本 $seats 人 $fare 円 $speed km/h');
            }
          }
        }
      }
    }
  });

  test('海の上・同じ場所・日本の端から端まで・200 か所でも、合計が合う', () {
    const sea = LatLon(30, 145), wakkanai = LatLon(45.41, 141.68);
    const naha = LatLon(26.21, 127.68);
    List<Stop> of(List<LatLon> p) =>
        [for (final (i, q) in p.indexed) Stop('$i', q)];
    final shapes = {
      '海': of([sea, const LatLon(30.1, 145.1)]),
      '同じ場所': of([a, a]),
      '同じ場所を含む': of([a, a, b]),
      '行って戻る': of([a, b, a]),
      '端から端': of([wakkanai, naha]),
    };
    for (final m in Mode.values) {
      shapes.forEach((name, stops) =>
          check(model, Scenario.initial(m, stops: stops), '${m.name} $name'));
    }
    final random = math.Random(1);
    final many = [
      for (var i = 0; i < Scenario.maxStops; i++)
        Stop('$i', LatLon(35.5 + i * 0.004, 139.5 + random.nextDouble() * 0.01),
            via: i % 3 == 0
                ? [LatLon(35.502 + i * 0.004, 139.52)]
                : const [],
            structure: i % 2 == 0 ? Structure.tunnel : null)
    ];
    for (final m in [Mode.rail, Mode.bus]) {
      final stops = m == Mode.rail
          ? many
          : [for (final s in many) s.copyWith(structure: () => null)];
      check(model, Scenario.initial(m, stops: Scenario.tidy(stops)),
          '${m.name} 200 か所');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('同じ場所に停留所が 2 つあっても、その間の移動は数えない', () {
    for (final m in Mode.values) {
      final s = Scenario.initial(m, stops: const [Stop('1', a), Stop('2', a)]);
      expect(simulate(model, s.service).riders, 0, reason: m.name);
    }
  });

  test('でたらめな路線 200 本でも、合計が合う', () {
    final random = math.Random(7);
    double at(double lo, double hi) => lo + (hi - lo) * random.nextDouble();
    for (var k = 0; k < 200; k++) {
      final m = Mode.values[random.nextInt(3)];
      LatLon near() => LatLon(at(34.5, 35.9), at(135.3, 139.9));
      final types = Scenario.structuresOf(m);
      final s = Scenario.initial(m, name: '$k', stops: Scenario.tidy([
        for (var i = 0; i < 2 + random.nextInt(8); i++)
          Stop('$i', near(),
              via: m == Mode.air
                  ? const []
                  : [for (var v = 0; v < random.nextInt(3); v++) near()],
              structure: types.length > 1 && random.nextBool()
                  ? types[random.nextInt(types.length)]
                  : null)
      ])).copyWith(
          trips: 1 + random.nextInt(400), fare: at(0, 3000).roundToDouble(),
          speed: at(5, 300).roundToDouble());
      // 共有リンクは 0.00001 度に丸めるので、丸めた後で比べる
      check(model, Scenario.fromLink(s.toLink())!, '$k 本目 ${m.name}');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
