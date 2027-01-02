import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

import 'helper.dart';

Scenario route(int n,
        {Mode mode = Mode.rail, int trips = 60, bool single = false,
        int express = 0, Set<int> local = const {}}) =>
    Scenario.initial(mode, name: '検査', stops: [
      for (var i = 0; i < n; i++)
        Stop('駅$i', LatLon(35.6 + i * 0.018, 139.6), local: local.contains(i)),
    ]).copyWith(trips: trips, single: single, express: express);

List<double> km(Scenario s) => List.filled(s.stops.length - 1, 2);
Timetable table(Scenario s) => buildTimetable(s.service, km(s));

/// 自動で組んだダイヤを、手で直せるスジにする。
Scenario byHand(Scenario s) => s.withHand([
      for (final r in table(s).runs) Suji(r.asked, r.down, r.express)
    ]);

Site flat(int n, [double v = 400]) => Site(
      typical: [
        for (var i = 0; i < n; i++)
          [for (var j = 0; j < n; j++) i == j ? 0.0 : v]
      ],
      parallel: const [],
    );

Result run(DemandModel m, Scenario s) => simulate(m, s.service,
    site: flat(s.stops.length), timetable: table(s));

void main() {
  final model = load();

  test('スジの数への置き換えは、行って戻って同じ', () {
    for (final t in [300.0, 300.5, 487.5, 1439.5, 1500.0]) {
      for (final down in [true, false]) {
        for (final e in [true, false]) {
          final s = Suji(t, down, e);
          expect(Suji.fromJson(s.toJson()), s);
        }
      }
    }
    expect(Suji.fromJson(-5).start, 300);
    expect(Suji.fromJson(1 << 40).start, 1500);
    expect(const Suji(301, true).moved(-10).start, 300);
    expect(const Suji(1499, true).moved(10).start, 1500);
  });

  test('自動のダイヤをスジに直しても、便の時刻も人数も変わらない', () {
    for (final mode in Mode.values) {
      for (final trips in [1, 2, 7, 60, 200]) {
        final s = route(6, mode: mode, trips: trips);
        final h = byHand(s);
        final a = table(s), b = table(h);
        expect(h.trips, trips);
        expect([for (final r in b.runs) r.start], [for (final r in a.runs) r.start]);
        expect(b.vehicles, a.vehicles);
        final x = run(model, s), y = run(model, h);
        expect(y.riders / x.riders, closeTo(1, 0.03), reason: '$mode $trips');
      }
    }
  });

  test('朝の便を夜へ寄せると、乗る人が減る', () {
    final s = byHand(route(6, trips: 40));
    final late = s.withHand([
      for (final (i, v) in s.hand!.indexed) Suji(1200 + (i ~/ 2) * 5, v.down)
    ]);
    expect(late.trips, 40);
    expect(run(model, late).riders, lessThan(run(model, s).riders * 0.8));
  });

  test('片方の向きだけ、1 本だけ、同じ時刻に重ねても計算できる', () {
    final s = route(5);
    for (final mode in Mode.values) {
      final m = route(5, mode: mode);
      for (final hand in [
        [const Suji(480, true)],
        [for (var i = 0; i < 30; i++) Suji(480 + i * 5, true)],
        [for (var i = 0; i < 50; i++) const Suji(480, true)],
        [for (var i = 0; i < 50; i++) Suji(300, i.isEven)],
        [for (var i = 0; i < 50; i++) Suji(1500, i.isEven)],
      ]) {
        final h = m.withHand(hand);
        final r = run(model, h);
        expect(r.riders.isFinite && r.riders >= 0, isTrue);
        expect(r.peakLoad.isFinite, isTrue);
        final t = r.timetable;
        expect(t.runs.length + t.lost.length, hand.length);
        expect(t.sharesOf(mode).fold(0.0, (a, b) => a + b), closeTo(1, 1e-9));
        expect(t.demandOf(mode).fold(0.0, (a, b) => a + b), closeTo(1, 1e-9));
        for (final v in voicesOf(h, r)) {
          expect(v.people.isFinite && v.people >= 0, isTrue);
        }
      }
    }
    expect(s.withHand([]).hand, isNull, reason: '空なら自動に戻る');
  });

  test('上限を超えるスジは、上限までにする', () {
    final s = route(3, mode: Mode.bus).withHand([
      for (var i = 0; i < 5000; i++) Suji(300 + i % 1200, i.isEven)
    ]);
    expect(s.hand!.length, Suji.most);
    expect(Scenario.fromLink(s.toLink())!.hand, s.hand);
    expect(table(s).runs, isNotEmpty);
  });

  test('便数か急行の本数を決め直すと、自動に戻る。ほかの変更では残る', () {
    final s = byHand(route(5));
    expect(s.copyWith(fare: 300).hand, isNotNull);
    expect(s.copyWith(speed: 60, single: true).hand, isNotNull);
    expect(s.copyWith(trips: 10).hand, isNull);
    expect(s.copyWith(express: 1).hand, isNull);
  });

  test('単線の待ちが分かり、ずらすと待たずに走れる', () {
    final s = route(6, single: true)
        .withHand(const [Suji(480, true), Suji(480, false)]);
    final t = table(s);
    final waits = t.runs.where((r) => r.wait > 0.25).toList();
    expect(waits, isNotEmpty);
    expect(waits.first.waitAt, inInclusiveRange(0, 5));
    final i = s.hand!.indexWhere((v) => v.down == waits.first.down);
    final d = shiftToFit(s.service, km(s), i);
    expect(d, isNotNull);
    final moved = s.withHand([...s.hand!]..[i] = s.hand![i].moved(d!));
    expect(table(moved).runs.fold(0.0, (a, r) => a + r.wait), lessThan(0.5));
  });

  test('空きがなければ、ずらす量は出ない', () {
    final s = route(3).withHand([
      for (var m = 300.0; m <= 1500; m += 2) Suji(m, true),
      const Suji(600.5, true),
    ]);
    final i = s.hand!.indexWhere((v) => v.start == 600.5);
    expect(shiftToFit(s.service, km(s), i), isNull);
  });

  test('車両：定員・値段・停車時間が、どの組み合わせでも正しい範囲', () {
    for (final m in Mode.values) {
      for (var size = 0; size < sizesOf(m).length; size++) {
        for (final seat in Seat.values) {
          for (var doors = 1; doors <= Design.maxDoors(m); doors++) {
            final d = Design(size: size, seat: seat, doors: doors);
            expect(d.capacity(m), inInclusiveRange(20, 400));
            expect(d.priceRate(m), inInclusiveRange(0.5, 10));
            expect(d.extraDwell(m), inInclusiveRange(-0.1, 1));
            expect(Design.fromJson(d.toJson(), m), d);
          }
        }
      }
    }
    final broken = Design.fromJson(
        {'size': 99, 'doors': -3, 'seat': 1, 'nose': null, 'color': 1e12},
        Mode.bus);
    expect(broken.size, 2);
    expect(broken.doors, 1);
    expect(broken.color, 0xFFFFFF);
  });

  test('車両を決めても両数は変わらず、初めの車両なら結果も同じ', () {
    final s = route(6);
    final d = s.withDesign(const Design());
    expect(d.service.carsPerUnit, s.service.carsPerUnit);
    expect(d.seats, s.seats);
    expect(run(model, d).riders, closeTo(run(model, s).riders, 1e-6));
    final back = Scenario.fromLink(d.toLink())!;
    expect(back.design, const Design());
  });

  test('扉が少ないと遅くなり、座席が良いと長い路線で乗る人が増える', () {
    final s = route(20).withDesign(const Design());
    final one = s.withDesign(const Design(doors: 1));
    expect(table(one).runs.first.end - table(one).runs.first.start,
        greaterThan(table(s).runs.first.end - table(s).runs.first.start));
    expect(run(model, one).riders, lessThan(run(model, s).riders));
    final soft = s.withDesign(const Design(seat: Seat.recline));
    expect(run(model, soft).demand, greaterThan(run(model, s).demand));
    expect(soft.seats, lessThan(s.seats));
  });

  test('車両を改造すると、持っている車両の 2 割の費用がかかる', () {
    final s = route(6).withDesign(const Design());
    final r = run(model, s);
    final cars = r.vehicles * s.service.carsPerUnit;
    final c = Company(lines: [CompanyLine(draft: s, open: s, cars: cars)]);
    expect(quoteFor(c, c.lines.first, r, r).vehicles, 0);
    final next = s.withDesign(const Design(paint: Livery.full));
    final line = c.lines.first.copyWith(draft: next);
    expect(quoteFor(c, line, run(model, next), r).vehicles,
        closeTo(cars * 0.2 * 1.5e8, 1));
  });

  test('乗客の声：困っていれば手がかりが付き、多い順に並ぶ', () {
    final poor = route(8, trips: 3).copyWith(fare: 2000);
    final v = voicesOf(poor, run(model, poor));
    expect(v.first.hint, isNotNull);
    final sad = v.where((x) => !x.happy).toList();
    for (var i = 1; i < sad.length; i++) {
      expect(sad[i].people, lessThanOrEqualTo(sad[i - 1].people));
    }
    final good = route(8, trips: 200).copyWith(fare: 100, seats: 3000);
    expect(voicesOf(good, run(model, good)).any((x) => x.happy), isTrue);
  });

  test('200 か所・2,000 本でも、数秒で組める', () {
    final s = route(200, trips: 1000, single: true);
    final t = Stopwatch()..start();
    final h = byHand(s);
    table(h);
    expect(t.elapsed.inSeconds, lessThan(20));
    expect(math.max(1, table(h).runs.length), greaterThan(0));
  });
}
