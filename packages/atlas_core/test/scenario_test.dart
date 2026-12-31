import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

import 'helper.dart';

void main() {
  final model = load();
  const stops = [Stop('西,"駅"', a), Stop('=東', b)];
  final scenario = Scenario.initial(Mode.rail, name: '試し', stops: stops)
      .copyWith(farePerKm: 12, structure: Structure.tunnel);

  test('保存した路線を読み戻すと同じになる', () {
    final back = Scenario.fromLink(scenario.toLink())!;
    expect(back.toJson(), scenario.toJson());
    expect(simulate(model, back.service).riders,
        closeTo(simulate(model, scenario.service).riders, 1e-6));
  });

  test('壊れた共有リンクや範囲外の値で落ちない', () {
    expect(Scenario.fromLink('%%%'), isNull);
    expect(Scenario.fromLink('e30'), isNull);
    final odd = Scenario.fromJson({
      'mode': 'rail', 'structure': 'air', 'stops': [], 'trips': -5,
      'speed': 0, 'fare': 1e9,
    });
    expect(odd.trips, 1);
    expect(odd.speed, 1);
    expect(odd.structure, Structure.elevated);
  });

  test('CSV は記号を含む名前を囲み、式として実行される名前を避ける', () {
    final csv = toCsv([(scenario, simulate(model, scenario.service))]);
    expect(csv, contains('"西,""駅"""'));
    expect(csv, contains("'=東"));
  });

  test('建設費は長さと単価の積、赤字なら回収年数は出ない', () {
    final r = simulate(model, scenario.service);
    expect(r.constructionOku, closeTo(r.lengthKm * 221, 1e-6));
    final free = simulate(model, scenario.copyWith(fare: 0, farePerKm: 0).service);
    expect(free.paybackYears, isNull);
  });

  test('距離で上がる運賃は、乗る距離のぶん収入に入る', () {
    final r = simulate(model, scenario.service);
    expect(r.revenueYen, closeTo(r.riders * (250 + 12 * r.lengthKm), 1));
  });

  test('輸送密度は、2 駅の路線では乗車人数と同じ', () {
    final r = simulate(model, scenario.service);
    expect(r.density, closeTo(r.riders, 1e-6));
  });

  test('見本はすべて計算でき、人が乗る', () {
    for (final j in (read('samples.json') as List).cast<Map<String, dynamic>>()) {
      final s = Scenario.fromJson(j);
      final r = simulate(model, s.service);
      printOnFailure('${s.name}: ${r.riders}');
      expect(r.riders, greaterThan(0), reason: s.name);
      expect(r.riders.isFinite, isTrue);
      expect(r.parallelRiders, lessThanOrEqualTo(r.riders + 1e-6));
      // ignore: avoid_print
      print('${s.name}: ${r.riders.round()} 人/日, 密度 ${r.density.round()}, '
          '並行 ${(r.parallelRiders / r.riders * 100).round()} %, '
          '混雑 ${(r.peakLoad * 100).round()} %, '
          '収支 ${(r.balanceYenPerYear / 1e8).toStringAsFixed(1)} 億円/年, '
          '建設 ${r.constructionOku.round()} 億円');
    }
  });

  test('実在の路線は駅の並びを読み、近い規模の路線を探せる', () {
    final lines = [
      for (final j in (read('existing.json') as List).cast<List<dynamic>>())
        ExistingLine.fromJson(j)
    ];
    expect(lines.length, 521);
    final green = lines.firstWhere((l) => l.name.startsWith('横浜市 4号'));
    expect(green.stops.length, 10);
    expect(green.known, 8);
    final near = similarLines(lines, 50000, 13);
    expect(near.length, 3);
    expect(near.first.riders, inInclusiveRange(30000, 80000));
  });

  test('今ある線路をたどると、直線より少し長い道のりになる', () {
    final shapes = <String, List<List<LatLon>>>{};
    for (final l in (read('lines.json') as List).cast<List<dynamic>>()) {
      for (final flat in (l[2] as List).cast<List<dynamic>>()) {
        var lat = 0, lon = 0;
        (shapes[l[0] as String] ??= []).add([
          for (var i = 0; i < flat.length; i += 2)
            LatLon((lat += flat[i] as int) / 1e5,
                (lon += flat[i + 1] as int) / 1e5),
        ]);
      }
    }
    final router = TrackRouter(shapes);
    final green = ExistingLine.fromJson((read('existing.json') as List)
        .cast<List<dynamic>>()
        .firstWhere((l) => (l[0] as String).startsWith('横浜市 4号')));
    var along = 0.0;
    for (var i = 0; i < green.stops.length - 1; i++) {
      final p = router.along(
          green.name, green.stops[i].at, green.stops[i + 1].at);
      expect(p, isNotNull, reason: green.stops[i].name);
      along += p!.km;
    }
    // 営業キロは 13.0 km
    expect(along, inInclusiveRange(12.5, 13.5));
    expect(router.along('ない路線', a, b), isNull);
    expect(router.along(green.name, a, b), isNull);
  });

  test('道のりを渡した区間は、それを路線の長さに使う', () {
    final r = simulate(model, scenario.serviceOn([10]));
    expect(r.lengthKm, 10);
  });
}
