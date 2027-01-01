import 'dart:convert';
import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

import 'helper.dart';

void main() {
  final model = load();
  final samples = Company.fromJson(read('company.json') as Map<String, dynamic>);
  final results = [
    for (final l in samples.lines) simulate(model, l.draft.service)
  ];

  /// 見本の [pick] 番の路線を、はじめから走らせている会社。
  Company running(Difficulty d, List<int> pick,
          {double cash = 3e11, int seed = 1}) =>
      Company(
        name: '試し', managed: true, cash: cash, startCash: cash, seed: seed,
        difficulty: d, month: 0,
        lines: [
          for (final i in pick)
            CompanyLine(
                draft: samples.lines[i].draft, open: samples.lines[i].draft,
                cars: results[i].vehicles *
                    samples.lines[i].draft.service.carsPerUnit),
        ],
      ).identified();

  test('50 年を、どの難しさ・選び方でも最後まで計算でき、お金が合う', () {
    final seen = <String>{};
    for (final d in Difficulty.values) {
      for (var seed = 0; seed < 12; seed++) {
        final random = math.Random(seed);
        var c = running(d, [0, 1, 2, 3, 4, 5], seed: seed * 777);
        var cash = c.cash;
        while (c.month < 600 && !c.bankrupt) {
          final month = c.month;
          c = c.advance(results);
          expect(c.month, month + 1);
          final h = c.history.last;
          expect(h.cash, closeTo(cash + h.profit - h.invested, 1));
          cash = h.cash;
          if (c.pending case final e?) {
            seen.add(e.kind.name);
            expect(c.advance(results).month, c.month); // 選ぶまで進まない
            expect(c.describe(e), isNot(contains('null')));
            c = c.resolve(random.nextInt(2));
          }
          if (month % 60 == 0) {
            final text = jsonEncode(c.toJson());
            expect(jsonEncode(Company.fromJson(jsonDecode(text)).toJson()), text);
          }
          for (final (i, l) in c.lines.indexed) {
            expect(c.ridersRate(l), inInclusiveRange(0.2, 1.8));
            expect(c.costRate(l), inInclusiveRange(0.5, 1.8));
            final (kinds, _) = c.offersFor(l, results[i]);
            if (kinds.isNotEmpty) {
              c = c.talk(i, kinds[random.nextInt(kinds.length)]);
            }
          }
          for (final (_, text) in c.news) {
            seen.add(text.split(RegExp('[：。]')).first);
          }
        }
        expect(c.news.length, lessThanOrEqualTo(Company.maxNews));
      }
    }
    for (final k in EventKind.values) {
      expect(seen.contains(k.name) || seen.contains(k.title), isTrue,
          reason: k.title);
    }
  });

  test('出来事は、同じ記録から同じ順に起きる', () {
    Company run() {
      var c = running(Difficulty.hard, [1, 3], seed: 42);
      while (c.month < 240 && !c.bankrupt) {
        c = c.advance([results[1], results[3]]);
        if (c.pending != null) c = c.resolve(0);
      }
      return c;
    }
    expect(jsonEncode(run().toJson()), jsonEncode(run().toJson()));
  });

  test('台風は夏から秋、大雪は雪の降る所の冬だけに起きる', () {
    LineState line(double lat) => LineState(1, Mode.rail, lat, 1e8, 1e8, 1e10);
    for (var seed = 0; seed < 4000; seed++) {
      for (final lat in [34.0, 43.0]) {
        final m = seed % 12 + 1;
        final e = drawIncident(seed, seed, m, 1, [line(lat)])!;
        if (e.kind == EventKind.typhoon) expect(m, inInclusiveRange(8, 10));
        if (e.kind == EventKind.snow) {
          expect(lat, 43);
          expect([12, 1, 2], contains(m));
        }
      }
    }
    expect(drawIncident(1, 1, 1, 1, const []), isNull);
  });

  test('借り入れの上限を 1 年超え続けると倒産し、そのあとは進まない', () {
    var c = running(Difficulty.hard, [3], cash: 1e8);
    c = c.copyWith(cash: -6e9 * 2);
    expect(c.canPay(1), isFalse);
    while (c.month < 40 && !c.bankrupt) {
      c = c.advance([results[3]]);
      if (c.pending != null) c = c.resolve(1);
    }
    expect(c.month, lessThanOrEqualTo(12));
    expect(c.bankrupt, isTrue);
    expect(c.news.last.$2, contains('倒産'));
    expect(c.advance([results[3]]).month, c.month);
  });

  test('支援：鉄道は輸送密度 4,000 人未満の赤字だけ、航空は対象外', () {
    final quiet = Scenario.initial(Mode.rail, stops: const [
      Stop('1', LatLon(43.0, 143.9)), Stop('2', LatLon(43.0, 144.1)),
    ]);
    final r = simulate(model, quiet.service);
    expect(r.density, lessThan(4000));
    Company of(Scenario s, int month) => Company(
        managed: true, startCash: 1e12, cash: 1e12, month: month,
        lines: [CompanyLine(draft: s, open: s)]).identified();
    expect(of(quiet, 5).offersFor(of(quiet, 5).lines[0], r).$1, isEmpty);
    var c = of(quiet, 20);
    expect(c.offersFor(c.lines[0], r).$1, SupportKind.values);
    final before = c.moneyOf(c.lines[0], r);
    c = c.talk(0, SupportKind.split);
    for (var i = 0; i < talkMonths; i++) {
      c = c.advance([r]);
      if (c.pending != null) c = c.resolve(0);
    }
    expect(c.hasSupport(c.lines[0], SupportKind.split), isTrue);
    expect(c.copyWith(effects: const []).moneyOf(c.lines[0], r).$2,
        closeTo(before.$2 * 0.7, 1));
    final air = samples.lines[4].draft;
    final a = of(air, 20);
    expect(a.offersFor(a.lines[0], results[4]).$1, isEmpty);
  });

  test('前の版の記録は、同じ条件のまま続けられる', () {
    final c = Company.fromJson({
      'name': '昔の会社', 'managed': true, 'cash': 1e11, 'month': 30,
      'lines': [
        {'draft': samples.lines[1].draft.toJson(),
         'open': samples.lines[1].draft.toJson(), 'cars': 60},
      ],
    });
    expect(c.difficulty, Difficulty.easy);
    expect(c.lines[0].id, 1);
    expect(c.ridersRate(c.lines[0]), c.settled(c.lines[0]));
    expect(c.creditLimit, 3e11);
  });

  test('乗り継ぎ：相手が多いほど増え、割合の上限を超えない', () {
    const at = LatLon(35, 139);
    StopUse rail(double use) => StopUse(Mode.rail, const [at], [use]);
    StopUse bus(double use) => StopUse(Mode.bus, const [at], [use]);
    List<double> gain(StopUse a, List<StopUse> b, [bool served = false]) =>
        transferGains(a, b, (_, _) => served);
    expect(gain(rail(10000), [bus(400)]).single, 100); // 400 × 0.5 × 0.5
    expect(gain(rail(10000), [bus(9000)]).single, 400); // 8 % の半分まで
    expect(gain(rail(10000), [bus(9000), bus(9000)]).single, 400);
    expect(gain(rail(10000), [bus(9000)], true).single, 80);
    expect(gain(bus(1000), [rail(10000)]).single, 250);
    expect(gain(rail(10000), [rail(10000)]).single, 0); // 鉄道どうしは別の式
    expect(gain(rail(10000), const []).single, 0);
    // 離れていれば 0。空港は 1.5 km まで
    const far = LatLon(35.01, 139);
    expect(transferGains(rail(1e4), [const StopUse(Mode.bus, [far], [1e4])],
        (_, _) => false).single, 0);
    expect(transferGains(rail(1e4), [const StopUse(Mode.air, [far], [1e4])],
        (_, _) => false).single, greaterThan(0));
    final site = Site.of(model, Mode.rail, samples.lines[1].draft.stops);
    final more = site.withGains(
        List.filled(site.typical.length, 1e12), site.use);
    for (final (i, u) in more.use.indexed) {
      expect(u, lessThanOrEqualTo(site.use[i] * 3.001));
    }
  });

  test('難しさの目安を印字する', () {
    // 空港線（見本の 2 番目）を、ふつうの借り入れで建てたときの 30 年
    for (final d in Difficulty.values) {
      for (final (name, pick) in [('空港線', 1), ('堺・臨海線', 2), ('平野バス', 3)]) {
        final ends = <double>[];
        var broke = 0;
        late double first;
        for (var seed = 0; seed < 20; seed++) {
          final draft = samples.lines[pick].draft;
          var c = Company(
              managed: true, cash: 3e11, startCash: 3e11, seed: seed * 31 + 1,
              difficulty: d, publicShare: 1 / 3,
              lines: [CompanyLine(draft: draft)]).identified();
          final q = quoteFor(c, c.lines[0], results[pick], null);
          first = q.total;
          c = c.build(0, q);
          while (c.month < 360 && !c.bankrupt) {
            c = c.advance([results[pick]]);
            if (c.pending != null) c = c.resolve(0);
          }
          if (c.bankrupt) broke++;
          ends.add(c.cash / 1e8);
        }
        ends.sort();
        print('${d.label} $name: 建設 ${(first / 1e8).round()} 億円、30 年後の資金 '
            '${ends.first.round()}〜${ends[10].round()}〜${ends.last.round()} 億円、倒産 $broke/20');
      }
    }
  });
}
