import 'dart:math' as math;

import 'assumptions.dart';
import 'model.dart';

/// 1 日の乗客のうち、その時刻に乗る人の割合（5 時台から 24 時台まで）。
/// 鉄道は、大都市交通センサスから推計された乗車中の人数（首都圏 8 時 208 万、
/// 13 時 43 万、18 時 109 万人）の比に合わせ、間はなめらかにつないだ。バスと航空は仮定。
const firstHour = 5;
List<double> demandByHour(Mode m) => switch (m) {
      Mode.rail => const [
          .008, .045, .12, .15, .085, .045, .035, .032, .03, .033,
          .04, .055, .075, .078, .06, .042, .03, .022, .013, .002,
        ],
      Mode.bus => const [
          0, .05, .11, .12, .085, .06, .055, .05, .05, .05,
          .055, .065, .075, .07, .05, .03, .02, .005, 0, 0,
        ],
      Mode.air => const [
          0, 0, .07, .07, .07, .07, .07, .07, .07, .07,
          .07, .07, .07, .07, .06, .05, .05, 0, 0, 0,
        ],
    };

/// 便の配り方。半分は 1 日に均等に、半分は乗客の数に合わせる。
List<double> tripsByHour(Mode m) {
  final demand = demandByHour(m);
  final open = demand.where((v) => v > 0.004).length;
  final raw = [for (final v in demand) v > 0.004 ? 0.5 / open + 0.5 * v : 0.0];
  final sum = raw.fold(0.0, (a, b) => a + b);
  return [for (final v in raw) v / sum];
}

/// いちばん混む 1 時間の、乗客の割合 ÷ 便の割合。
double peakRatio(Mode m) {
  final demand = demandByHour(m), trips = tripsByHour(m);
  var top = 0.0;
  for (var h = 0; h < demand.length; h++) {
    if (trips[h] > 0) top = math.max(top, demand[h] / trips[h]);
  }
  return top;
}

/// 1 本の列車・バス・飛行機。時刻は 0 時からの分で、24 時を過ぎると 1440 より大きい。
class Run {
  Run(this.down, this.express, this.arrive, this.depart);
  final bool down; // 停留所の番号が増える向き
  final bool express;
  final List<double> arrive, depart; // 停留所の番号の順
  int unit = 0; // 使う車両の番号

  int get from => down ? 0 : depart.length - 1;
  int get to => down ? depart.length - 1 : 0;
  double get start => depart[from];
  double get end => arrive[to];

  /// 時刻 [t] にいる場所。停留所の番号に、次までの進み具合（0〜1）を足した数。
  /// 走っていなければ null。
  double? placeAt(double t) {
    if (t < start || t > end) return null;
    final n = depart.length;
    // 止まっている間も含めて、向きの順に探す
    for (var k = 0; k < n - 1; k++) {
      final i = down ? k : n - 1 - k, j = down ? i + 1 : i - 1;
      if (t <= depart[i]) return i.toDouble();
      if (t < arrive[j]) {
        final part = (t - depart[i]) / (arrive[j] - depart[i]);
        return down ? i + part : i - part;
      }
    }
    return to.toDouble();
  }
}

class Timetable {
  const Timetable({
    required this.runs,
    required this.vehicles,
    required this.dropped,
    required this.slow,
    required this.slowExpress,
    required this.waitMinutes,
  });

  final List<Run> runs; // 発車の早い順
  final int vehicles; // 必要な車両（予備を含まない）
  final int dropped; // 線路が足りず、走らせられなかった本数（両方向の合計）
  final double slow, slowExpress; // 待ち合わせで延びた所要時間の倍率（1 なら延びない）
  final double waitMinutes; // 1 本あたりの、行き違い・追い越しの待ち時間の平均

  /// 走らせられた本数（片道の平均）。
  double get trips => runs.length / 2;

  /// 停留所 [i] を出る便の（時刻、急行か）。[passed] は、急行が通過する停留所か。
  List<(double, bool)> at(int i, {required bool down, bool passed = false}) => [
        for (final r in runs)
          if (r.down == down && i != r.to && !(passed && r.express))
            (r.depart[i], r.express)
      ]..sort((a, b) => a.$1.compareTo(b.$1));
}

const _dwell = {Mode.rail: 0.5, Mode.bus: 0.3, Mode.air: 0.0};

/// 急行が 1 か所通過するごとに縮まる時間（分、仮定）。
const passSaves = {Mode.rail: 1.0, Mode.bus: 0.5, Mode.air: 0.0};

const _headway = 2.0; // 鉄道の続行間隔（分）。1 時間に 30 本まで
const _clear = 0.5; // 行き違いで、線路が空いてから入るまで（分）

class _Hold {
  const _Hold(this.start, this.end, this.down);
  final double start, end;
  final bool down;
}

/// 線路の 1 まとまり。行き違い・追い越しのできる停留所の間。
class _Block {
  _Block(this.single);
  final bool single;
  final holds = <_Hold>[]; // 入る時刻の順
  var longest = 0.0;

  int _from(double t) {
    var lo = 0, hi = holds.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      holds[mid].start < t ? lo = mid + 1 : hi = mid;
    }
    return lo;
  }

  /// [t] 以降で、[minutes] 分かけて通り抜けられる、いちばん早い時刻。
  double earliest(double t, double minutes, bool down) {
    const tiny = 1e-9;
    for (var moved = true; moved;) {
      moved = false;
      for (var i = _from(t - longest - _headway - 1);
          i < holds.length && holds[i].start < t + minutes + _headway + 1;
          i++) {
        final h = holds[i];
        if (h.down != down) {
          if (!single) continue;
          if (t < h.end + _clear - tiny && t + minutes > h.start - _clear + tiny) {
            t = h.end + _clear;
            moved = true;
          }
          continue;
        }
        final after = t >= h.start + _headway - tiny &&
            t + minutes >= h.end + _headway - tiny;
        final before = t <= h.start - _headway + tiny &&
            t + minutes <= h.end - _headway + tiny;
        if (!after && !before) {
          t = math.max(h.start + _headway, h.end + _headway - minutes);
          moved = true;
        }
      }
    }
    return t;
  }

  void hold(double start, double end, bool down) {
    holds.insert(_from(start), _Hold(start, end, down));
    longest = math.max(longest, end - start);
  }
}

/// 便数から 1 日の時刻を組む。
/// 急行を先に置き、そのすき間に各駅停車を発車の早い順に置いていく。線路が空いていなければ、
/// 行き違い・追い越しのできる停留所で待つ。駅に止まれる本数には限りがないものとする。
Timetable buildTimetable(Service s, List<double> sectionKm) {
  final n = s.stops.length;
  final share = tripsByHour(s.mode);
  final dwell = _dwell[s.mode]!, saves = passSaves[s.mode]!;
  final expressTrips = s.expressPerDay;

  // 1 日の割合を逆にたどって、発車の時刻を決める
  double clock(double part) {
    var sum = 0.0;
    for (var h = 0; h < share.length; h++) {
      if (share[h] > 0 && part <= sum + share[h]) {
        return (firstHour + h + (part - sum) / share[h]) * 60;
      }
      sum += share[h];
    }
    return (firstHour + share.lastIndexWhere((v) => v > 0) + 1) * 60;
  }

  double tidy(double t) => (t * 2).roundToDouble() / 2; // 30 秒単位

  final plan = <(double, bool, bool)>[]; // 発車、向き、急行か
  for (final down in [true, false]) {
    for (var k = 0; k < s.tripsPerDay; k++) {
      // 急行を 1 日にむらなく混ぜる
      final express = (k + 1) * expressTrips ~/ s.tripsPerDay >
          k * expressTrips ~/ s.tripsPerDay;
      plan.add((
        tidy(clock((k + (down ? 0.25 : 0.75)) / s.tripsPerDay)),
        down,
        express
      ));
    }
  }
  plan.sort((a, b) => a.$3 != b.$3
      ? (a.$3 ? -1 : 1)
      : a.$1 != b.$1
          ? a.$1.compareTo(b.$1)
          : (a.$2 ? 0 : 1) - (b.$2 ? 0 : 1));

  // 待ち合わせのできる停留所で、線路を区切る
  final cuts = [
    for (var i = 0; i < n; i++)
      if (i == 0 || i == n - 1 || s.canPass(i)) i
  ];
  final blocks = [
    for (var k = 0; k < cuts.length - 1; k++) _Block(s.single)
  ];
  final limited = s.mode == Mode.rail; // バスと航空は、線路の奪い合いがない

  final runs = <Run>[];
  var dropped = 0;
  var waited = 0.0;
  final spent = {true: 0.0, false: 0.0}, plain = {true: 0.0, false: 0.0};
  for (final (start, down, express) in plan) {
    final arrive = List<double>.filled(n, double.nan);
    final depart = List<double>.filled(n, double.nan);
    final holds = <(int, double, double)>[];
    var t = start, wait = 0.0, nominal = 0.0;
    var late = false;
    bool passes(int i) =>
        express && i != 0 && i != n - 1 && s.stops[i].local;
    for (var k = 0; k < blocks.length && !late; k++) {
      final b = down ? k : blocks.length - 1 - k;
      final a = down ? cuts[b] : cuts[b + 1], z = down ? cuts[b + 1] : cuts[b];
      final step = down ? 1 : -1;
      // このまとまりの中の時刻を、入る時刻からの差で出しておく
      final into = <(int, double, double)>[];
      var at = 0.0;
      for (var i = a; i != z; i += step) {
        final j = i + step;
        final whole = sectionKm[math.min(i, j)] / s.speedKmh * 60;
        final skip = passes(j);
        final run = math.max(whole * 0.5, whole - dwell - (skip ? saves : 0));
        at += run;
        final stay = skip ? 0.0 : math.min(dwell, whole * 0.5);
        into.add((j, at, at + stay));
        at += stay;
      }
      final inside = into.last.$2; // 最後の停留所に着くまで
      final go = limited ? blocks[b].earliest(t, inside, down) : t;
      wait += go - t;
      nominal += at;
      depart[a] = go;
      for (final (j, arr, dep) in into) {
        arrive[j] = go + arr;
        depart[j] = go + dep;
      }
      holds.add((b, go, go + inside));
      t = go + at;
      // 待ちが長くなりすぎる便は、走らせられないとみなす
      late = k == 0 ? go - start > 30 : wait > 30 + nominal * 0.5;
    }
    if (late) {
      dropped++;
      continue;
    }
    arrive[down ? 0 : n - 1] = depart[down ? 0 : n - 1];
    depart[down ? n - 1 : 0] = arrive[down ? n - 1 : 0];
    if (limited) {
      for (final (b, from, to) in holds) {
        blocks[b].hold(from, to, down);
      }
    }
    final run = Run(down, express, arrive, depart);
    runs.add(run);
    final took = run.end - run.start, lag = run.start - start;
    spent[express] = spent[express]! + took;
    plain[express] = plain[express]! + took - (wait - lag);
    waited += wait - lag;
  }

  runs.sort((a, b) => a.start.compareTo(b.start));
  double rate(bool express) => plain[express]! <= 0
      ? 1
      : math.max(1, spent[express]! / plain[express]!);
  return Timetable(
    runs: runs,
    vehicles: _assign(runs, Assumptions.of(s.mode).turnaroundMinutes),
    dropped: dropped,
    slow: rate(false),
    slowExpress: rate(true),
    waitMinutes: runs.isEmpty ? 0 : waited / runs.length,
  );
}

/// 着いた車両を、折り返しの時間を置いて次の便に使う。足りなければ増やす。
int _assign(List<Run> runs, double turnaround) {
  final ready = {0: <(double, int)>[], 1: <(double, int)>[]};
  var units = 0;
  var busy = 0.0;
  for (final r in runs) {
    final here = ready[r.down ? 0 : 1]!, there = ready[r.down ? 1 : 0]!;
    var pick = -1;
    for (var i = 0; i < here.length; i++) {
      if (here[i].$1 <= r.start && (pick < 0 || here[i].$1 < here[pick].$1)) {
        pick = i;
      }
    }
    r.unit = pick < 0 ? units++ : here.removeAt(pick).$2;
    there.add((r.end + turnaround, r.unit));
    busy += r.end - r.start + turnaround;
  }
  // 1 日を超えて走る路線では、翌日の分も足りるようにする
  return math.max(1, math.max(units, (busy / 1440).ceil()));
}
