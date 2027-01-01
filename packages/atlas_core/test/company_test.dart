import 'dart:convert';
import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

import 'helper.dart';

/// 出来事が起きなかったものとして進める。出来事は fortune_test で確かめる。
Company calm(Company c, List<Result?> results) => c
    .advance(results)
    .copyWith(pending: () => null, effects: const []);

void main() {
  final model = load();
  // 大阪から天王寺（縦）と、本町で交わる横の線
  const north = LatLon(34.70252, 135.49466), mid = LatLon(34.68278, 135.49889);
  const south = LatLon(34.64704, 135.51501);
  const west = LatLon(34.6827, 135.46), east = LatLon(34.6827, 135.545);
  Scenario rail({bool single = false, List<Stop>? stops}) =>
      Scenario.initial(Mode.rail, name: '縦', stops: stops ??
          const [Stop('北', north), Stop('中', mid), Stop('南', south)])
          .copyWith(single: single);
  final cross = Scenario.initial(Mode.rail, name: '横',
      stops: const [Stop('西', west), Stop('中', mid), Stop('東', east)]);

  Result run(Scenario s) => simulate(model, s.service);
  Company start({double cash = 1e12, double public = 0}) => Company(
      name: '試し', managed: true, cash: cash, publicShare: public,
      lines: [CompanyLine(draft: rail())]);

  test('自分のほかの路線と交わると、乗る人が増える', () {
    final alone = Site.of(model, Mode.rail, rail().stops);
    final other = Site.of(model, Mode.rail, cross.stops).use;
    final linked = Site.of(model, Mode.rail, rail().stops, linked: [
      for (final (i, s) in cross.stops.indexed)
        OwnStation(s.at, other[i], '横'),
    ]);
    double sum(Site s) => s.use.fold(0.0, (a, b) => a + b);
    expect(sum(linked), greaterThanOrEqualTo(sum(alone)));
    // 鉄道の少ない所（つくば市の北）では、はっきり増える
    final rural = Site.of(model, Mode.rail, const [
      Stop('1', LatLon(36.12, 140.05)), Stop('2', LatLon(36.15, 140.08)),
      Stop('3', LatLon(36.18, 140.11)),
    ].toList());
    final joined = Site.of(model, Mode.rail, const [
      Stop('1', LatLon(36.12, 140.05)), Stop('2', LatLon(36.15, 140.08)),
      Stop('3', LatLon(36.18, 140.11)),
    ], linked: const [
      OwnStation(LatLon(36.15, 140.08), 20000, '別の線'),
    ]);
    print('つながりの効果 都心 ${(sum(linked) / sum(alone)).toStringAsFixed(3)} 倍、'
        '郊外 ${(sum(joined) / sum(rural)).toStringAsFixed(3)} 倍');
    expect(sum(joined), greaterThan(sum(rural) * 1.05));
  });

  test('着工すると代金が引かれ、工期が過ぎるまで収入がない', () {
    var c = start();
    final r = run(c.lines[0].draft);
    final q = quoteFor(c, c.lines[0], r, null);
    expect(q.construction, closeTo(r.constructionOku * 1e8, 1));
    expect(q.cars, r.vehicles * 6);
    expect(q.months, 36);
    c = c.build(0, q);
    expect(c.cash, closeTo(1e12 - q.total, 1));
    for (var k = 0; k < q.months; k++) {
      expect(c.runs(c.lines[0]), isFalse);
      c = calm(c, [r]);
      expect(c.history.last.revenue, 0);
    }
    expect(c.runs(c.lines[0]), isTrue);
    final first = c.advance([r]);
    expect(first.history.last.revenue,
        closeTo(r.revenueYen * 0.6 * 365 / 12, 1));
    var later = first;
    for (var k = 0; k < 120; k++) {
      later = calm(later, [r]);
    }
    expect(later.history.last.revenue,
        closeTo(r.revenueYen * 365 / 12, r.revenueYen * 0.2));
    // 資金の動きが、決算の合計と合う
    final sum = later.history.fold(0.0, (a, h) => a + h.profit - h.invested);
    expect(later.cash, closeTo(1e12 + sum, 1));
  });

  test('変えていない区間には払わず、単線を複線にすると差額を払う', () {
    var c = start(public: 1 / 3);
    c = c.withLine(0, CompanyLine(draft: rail(single: true)));
    final single = run(rail(single: true)), double = run(rail());
    final first = quoteFor(c, c.lines[0], single, null);
    expect(first.publicPart, closeTo(first.construction / 3, 1));
    c = c.build(0, first);
    expect(quoteFor(c, c.lines[0], single, single).total, 0);
    c = c.withLine(0, c.lines[0].copyWith(draft: rail()));
    expect(c.lines[0].changed, isTrue);
    final more = quoteFor(c, c.lines[0], double, single);
    expect(more.construction,
        closeTo((double.constructionOku - single.constructionOku) * 1e8, 1));
    // 1 区間だけ延ばすと、その区間の分だけ
    final longer = rail(single: true, stops: const [
      Stop('北', north), Stop('中', mid), Stop('南', south), Stop('東', east),
    ]);
    c = c.withLine(0, c.lines[0].copyWith(draft: longer));
    final r = run(longer);
    expect(quoteFor(c, c.lines[0], r, single).construction,
        closeTo(r.sectionKm.last * 139 * 0.85 * 1e8, 1));
  });

  test('資金が足りなければ借り入れになり、利子がかかる', () {
    final c = start(cash: -12e9).advance([null]);
    expect(c.history.last.interest, closeTo(12e9 * 0.015 / 12, 1));
    expect(c.cash, lessThan(-12e9));
  });

  test('年月は 2027 年 4 月から数える', () {
    expect((const Company().year, const Company().monthOfYear), (2027, 4));
    expect((const Company(month: 8).year, const Company(month: 8).monthOfYear),
        (2027, 12));
    expect((const Company(month: 9).year, const Company(month: 9).monthOfYear),
        (2028, 1));
    expect(
        (const Company(month: 600).year, const Company(month: 600).monthOfYear),
        (2077, 4));
  });

  test('保存して読み直しても同じ。壊れた値では落ちるか、直して読む', () {
    var c = start(public: 0.5);
    c = c.build(0, quoteFor(c, c.lines[0], run(c.lines[0].draft), null));
    c = c.withLine(
        0, c.lines[0].copyWith(draft: rail(single: true).copyWith(fare: 300)));
    c = c.copyWith(lines: [...c.lines, CompanyLine(draft: cross)]);
    c = c.advance([null, null]).advance([null, null]);
    final text = jsonEncode(c.toJson());
    final back = Company.fromJson(jsonDecode(text) as Map<String, dynamic>);
    expect(jsonEncode(back.toJson()), text);
    expect(back.lines[0].changed, isTrue);
    expect(back.lines[1].open, isNull);
    for (final bad in ['{}', '{"lines":3}', '{"lines":[{"draft":{}}]}']) {
      expect(() => Company.fromJson(jsonDecode(bad) as Map<String, dynamic>),
          throwsA(anything), reason: bad);
    }
    final odd = Company.fromJson({
      'managed': true, 'cash': 'x', 'month': -5, 'publicShare': 9,
      'lines': <dynamic>[],
    });
    expect((odd.cash, odd.month, odd.publicShare), (0, 0, 1));
  });

  test('50 年進めても、記録は上限までで、数が壊れない', () {
    var c = start(cash: 3e11);
    final r = run(c.lines[0].draft);
    c = c.build(0, quoteFor(c, c.lines[0], r, null));
    for (var k = 0; k < 1000; k++) {
      c = calm(c, [r]);
    }
    expect(c.history.length, Company.maxHistory);
    expect(c.cash.isFinite, isTrue);
    expect(c.history.every((h) => h.cash.isFinite), isTrue);
  });

  test('空港と駅、駅とバス停の乗り継ぎを見つけ、1 か所にまとめる', () {
    final a = Scenario.initial(Mode.air, stops: const [
      Stop('大阪国際空港', LatLon(34.7855, 135.4382)),
      Stop('新千歳空港', LatLon(42.775, 141.692)),
    ]);
    final m = Scenario.initial(Mode.rail, stops: const [
      Stop('大阪空港', LatLon(34.7909, 135.4416)), Stop('北', north),
    ]);
    final b = Scenario.initial(Mode.bus, stops: const [
      Stop('北口', LatLon(34.7040, 135.4950)), Stop('東', east),
    ]);
    final t = transfersOf([rail(), cross, a, m, b, null]);
    expect(t.length, 4);
    expect(t.map((v) => v.lines), containsAll([
      {0, 1}, {2, 3}, {0, 3, 4}, {1, 4},
    ]));
    expect(transfersOf([rail()]), isEmpty);
  });

  test('単線と急行が、人数とお金に反映される', () {
    final plain = run(rail()), single = run(rail(single: true));
    expect(single.constructionOku, closeTo(plain.constructionOku * 0.85, 1e-6));
    expect(single.riders, lessThanOrEqualTo(plain.riders));
    final stops = [
      for (var i = 0; i < 9; i++)
        Stop('$i', LatLon(34.6 + i * 0.015, 135.5), local: i % 4 != 0)
    ];
    final local = Scenario.initial(Mode.rail, stops: stops);
    final fast = local.copyWith(express: 60);
    final a = pairRiders(Site.of(model, Mode.rail, stops), local.service,
        run(local));
    final b = pairRiders(
        Site.of(model, Mode.rail, stops), fast.service, run(fast));
    expect(b[0][8], greaterThan(a[0][8]), reason: '急行の止まる駅どうし');
    expect(b[1][2], lessThan(a[1][2]), reason: '急行の通過する駅どうし');
    expect(math.max(run(fast).riders, 0).isFinite, isTrue);
  });
}
