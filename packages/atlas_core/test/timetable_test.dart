import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

/// 2 km おきに [n] か所の停留所がある路線。
Service line(int n,
        {int trips = 100, bool single = false, int express = 0,
        Set<int> local = const {}, Set<int> siding = const {},
        Set<int> plain = const {}, double speed = 40, Mode mode = Mode.rail}) =>
    Service(
      mode: mode,
      stops: [
        for (var i = 0; i < n; i++)
          Stop('$i', LatLon(35 + i * 0.018, 139),
              local: local.contains(i),
              siding: siding.contains(i)
                  ? true
                  : plain.contains(i)
                      ? false
                      : null),
      ],
      tripsPerDay: trips, seats: 900, fareYen: 250, speedKmh: speed,
      single: single, express: express,
    );

Timetable make(Service s, {double km = 2}) =>
    buildTimetable(s, List.filled(s.stops.length - 1, km));

/// 決まりを破っていないか。時刻は進む、単線で正面から出会わない、駅の外で追い越さない。
void check(Service s, Timetable t, String why) {
  final n = s.stops.length;
  for (final r in t.runs) {
    var last = r.start;
    for (var k = 0; k < n; k++) {
      final i = r.down ? k : n - 1 - k;
      expect(r.arrive[i].isFinite && r.depart[i].isFinite, isTrue, reason: why);
      expect(r.arrive[i], greaterThanOrEqualTo(last - 1e-6), reason: why);
      expect(r.depart[i], greaterThanOrEqualTo(r.arrive[i] - 1e-6),
          reason: why);
      last = r.depart[i];
    }
  }
  if (s.mode != Mode.rail) return;
  for (var i = 0; i < n - 1; i++) {
    for (final down in [true, false]) {
      // 同じ向きは、入る順と出る順が同じ
      final a = down ? i : i + 1, b = down ? i + 1 : i;
      final same = [for (final r in t.runs) if (r.down == down) r]
        ..sort((x, y) => x.depart[a].compareTo(y.depart[a]));
      for (var k = 1; k < same.length; k++) {
        expect(same[k].arrive[b], greaterThan(same[k - 1].arrive[b]),
            reason: '$why 区間 $i で追い越している');
      }
    }
    if (!s.single) continue;
    final holds = [
      for (final r in t.runs)
        r.down
            ? (r.depart[i], r.arrive[i + 1], true)
            : (r.depart[i + 1], r.arrive[i], false)
    ]..sort((x, y) => x.$1.compareTo(y.$1));
    var end = {true: -1.0, false: -1.0};
    for (final (from, to, down) in holds) {
      expect(from, greaterThanOrEqualTo(end[!down]! - 1e-6),
          reason: '$why 区間 $i で正面から出会っている');
      end[down] = math.max(end[down]!, to);
    }
  }
}

void main() {
  test('時間帯の割合は、足すと 1 になり、鉄道は朝がいちばん多い', () {
    for (final m in Mode.values) {
      expect(demandByHour(m).fold(0.0, (a, b) => a + b), closeTo(1, 1e-9));
      expect(tripsByHour(m).fold(0.0, (a, b) => a + b), closeTo(1, 1e-9));
      expect(demandByHour(m).length, 20);
      expect(peakRatio(m), inInclusiveRange(1, 2));
    }
    final rail = demandByHour(Mode.rail);
    expect(rail[3], rail.reduce(math.max));
    expect(rail[8] / rail[3], closeTo(425 / 2084, 0.02));
    expect(rail[13] / rail[3], closeTo(1090 / 2084, 0.02));
  });

  test('複線なら、頼んだ本数がそのまま走り、待ちがない', () {
    for (final trips in [1, 2, 10, 100, 250]) {
      final s = line(6, trips: trips), t = make(s);
      check(s, t, '$trips 本');
      expect(t.runs.length, trips * 2);
      expect(t.dropped, 0);
      expect(t.slow, closeTo(1, 0.03));
      expect(t.runs.first.start, greaterThanOrEqualTo(firstHour * 60));
    }
  });

  test('朝の 8 時台は、昼の 13 時台より多く走る', () {
    final t = make(line(4, trips: 200));
    int at(int h) => t.runs.where((r) => r.start ~/ 60 == h).length;
    expect(at(8), greaterThan(at(13) * 1.5));
  });

  test('単線では、行き違いの待ちで遅くなり、本数に限りがある', () {
    final few = line(6, trips: 30, single: true), a = make(few);
    check(few, a, '単線 30 本');
    expect(a.dropped, 0);
    expect(a.waitMinutes, greaterThan(0));
    expect(a.slow, greaterThan(1));
    final many = line(6, trips: 400, single: true), b = make(many);
    check(many, b, '単線 400 本');
    expect(b.dropped, greaterThan(0));
    expect(b.trips, lessThan(make(line(6, trips: 400)).trips));
  });

  test('行き違いのできる駅が少ないほど、走れる本数が減る', () {
    final all = line(6, trips: 200, single: true);
    final none = line(6, trips: 200, single: true, plain: {1, 2, 3, 4});
    final a = make(all), b = make(none);
    check(all, a, '全駅');
    check(none, b, '両端だけ');
    expect(b.trips, lessThan(a.trips * 0.7));
  });

  test('急行は各駅停車より早く着き、待避駅で追い越す', () {
    final pass = {1, 2, 3, 5, 6, 7};
    final s = line(9, trips: 200, express: 60, local: pass, siding: {2, 4, 6});
    final t = make(s);
    check(s, t, '急行');
    final express = t.runs.where((r) => r.express).toList();
    expect(express.length, inInclusiveRange(110, 120));
    double mean(Iterable<Run> v) =>
        v.fold(0.0, (a, r) => a + r.end - r.start) / v.length;
    expect(mean(express), lessThan(mean(t.runs.where((r) => !r.express)) - 4));
    // 発車の順と着く順が入れ替わる組がある
    final down = [for (final r in t.runs) if (r.down) r];
    var overtaken = 0;
    for (var i = 0; i < down.length; i++) {
      for (var j = i + 1; j < down.length && j < i + 10; j++) {
        if (down[j].end < down[i].end) overtaken++;
      }
    }
    expect(overtaken, greaterThan(0));
    expect(t.at(1, down: true, passed: true).every((v) => !v.$2), isTrue);
  });

  test('車両は、折り返しの時間を置いて使い回す', () {
    // 片道 15 分、折り返し 8 分なら、1 編成が 46 分で 1 往復する
    final t = make(line(6, trips: 100));
    final byUnit = <int, List<Run>>{};
    for (final r in t.runs) {
      (byUnit[r.unit] ??= []).add(r);
    }
    expect(byUnit.length, t.vehicles);
    for (final runs in byUnit.values) {
      for (var i = 1; i < runs.length; i++) {
        expect(runs[i].start, greaterThanOrEqualTo(runs[i - 1].end + 8 - 1e-6));
        expect(runs[i].down, isNot(runs[i - 1].down));
      }
    }
    expect(t.vehicles, inInclusiveRange(5, 12));
  });

  test('走っている場所は、両端の間をなめらかに進む', () {
    final t = make(line(5, trips: 20));
    for (final r in t.runs) {
      expect(r.placeAt(r.start - 1), isNull);
      expect(r.placeAt(r.end + 1), isNull);
      var last = r.placeAt(r.start)!;
      for (var m = r.start; m <= r.end; m += 0.1) {
        final now = r.placeAt(m)!;
        expect(now, inInclusiveRange(0, 4));
        expect(r.down ? now - last : last - now,
            inInclusiveRange(-1e-9, 0.1), reason: '$m 分');
        last = now;
      }
    }
  });

  test('両端の値やでたらめな条件でも、決まりを破らない', () {
    final random = math.Random(11);
    for (var k = 0; k < 120; k++) {
      final n = 2 + random.nextInt(12);
      Set<int> some() =>
          {for (var i = 1; i < n - 1; i++) if (random.nextBool()) i};
      final mode = k % 6 == 0 ? Mode.bus : k % 6 == 1 ? Mode.air : Mode.rail;
      final s = line(n,
          trips: [1, 3, 40, 150, 600][random.nextInt(5)],
          single: mode == Mode.rail && random.nextBool(),
          express: random.nextInt(200),
          local: some(), siding: some(), plain: some(),
          speed: [5.0, 40.0, 160.0][random.nextInt(3)], mode: mode);
      final km = [
        for (var i = 0; i < n - 1; i++) random.nextDouble() * 8
      ];
      final t = buildTimetable(s, km);
      check(s, t, '$k 回目');
      expect(t.runs.length + t.dropped, s.tripsPerDay * 2);
      expect(t.vehicles, greaterThan(0));
      expect(t.slow.isFinite && t.slow >= 1, isTrue);
    }
  });

  test('200 か所・1,000 本の単線でも、3 秒以内に組める', () {
    final s = line(200, trips: 1000, single: true, express: 300,
        local: {for (var i = 1; i < 199; i++) if (i % 3 != 0) i});
    final watch = Stopwatch()..start();
    final t = make(s, km: 1);
    expect(t.runs, isNotEmpty);
    expect(watch.elapsedMilliseconds, lessThan(3000));
  });
}
