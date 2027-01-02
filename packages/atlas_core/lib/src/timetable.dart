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

/// 手で引いたスジ。発車の時刻だけを決め、途中の時刻は [buildTimetable] が出す。
class Suji {
  const Suji(this.start, this.down, [this.express = false]);
  final double start; // 0 時からの分。30 秒単位
  final bool down, express;

  static const earliest = 300.0, latest = 1500.0;
  static const most = 2000; // 両方向の合計

  Suji moved(double minutes) => Suji(
      ((start + minutes) * 2).roundToDouble().clamp(earliest * 2, latest * 2) / 2,
      down, express);
  Suji get swapped => Suji(start, down, !express);

  int toJson() => (start * 2).round() * 4 + (down ? 2 : 0) + (express ? 1 : 0);
  static Suji fromJson(int v) =>
      Suji(((v ~/ 4) / 2).clamp(earliest, latest).toDouble(), v & 2 != 0, v & 1 != 0);

  @override
  bool operator ==(Object other) =>
      other is Suji && other.toJson() == toJson();
  @override
  int get hashCode => toJson();
}

/// 1 本の列車・バス・飛行機。時刻は 0 時からの分で、24 時を過ぎると 1440 より大きい。
class Run {
  Run(this.down, this.express, this.arrive, this.depart);
  final bool down; // 停留所の番号が増える向き
  final bool express;
  final List<double> arrive, depart; // 停留所の番号の順
  int unit = 0; // 使う車両の番号
  double asked = 0; // 頼まれた発車の時刻。[start] との差が、発車の遅れ
  double wait = 0; // 途中の待ち時間の合計
  int waitAt = 0; // いちばん長く待つ停留所

  double get late => start - asked;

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
    this.hours,
    this.lost = const [],
    this.even = 1,
  });

  final List<Run> runs; // 発車の早い順
  final int vehicles; // 必要な車両（予備を含まない）
  final int dropped; // 線路が足りず、走らせられなかった本数（両方向の合計）
  final double slow, slowExpress; // 待ち合わせで延びた所要時間の倍率（1 なら延びない）
  final double waitMinutes; // 1 本あたりの、行き違い・追い越しの待ち時間の平均

  final List<double>? hours; // 手で引いたとき、時間ごとの便の割合
  final List<Suji> lost; // 走らせられなかったスジ
  /// 便の配り方の良さ。同じ本数の自動のダイヤと、待ち時間の平均で比べる。1 なら同じ。
  final double even;

  /// 時間ごとの便の割合。
  List<double> sharesOf(Mode m) => hours ?? tripsByHour(m);

  /// 時間ごとの乗客の割合。便のない時間の人は、いちばん近い便のある時間に乗る。
  List<double> demandOf(Mode m) {
    final demand = demandByHour(m), share = hours;
    if (share == null) return demand;
    final out = List.filled(demand.length, 0.0);
    for (final (h, d) in demand.indexed) {
      var best = -1;
      for (final (k, v) in share.indexed) {
        if (v > 0 && (best < 0 || (k - h).abs() < (best - h).abs())) best = k;
      }
      if (best >= 0) out[best] += d;
    }
    return out;
  }

  /// いちばん混む 1 時間の、乗客の割合 ÷ 便の割合。
  double peakOf(Mode m) {
    if (hours == null) return peakRatio(m);
    final demand = demandOf(m);
    var top = 0.0;
    for (final (h, v) in hours!.indexed) {
      if (v > 0) top = math.max(top, demand[h] / v);
    }
    return top;
  }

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
  final extra = s.design?.extraDwell(s.mode) ?? 0; // 扉の数などで延びる停車時間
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

  final plan = <(double, bool, bool)>[ // 発車、向き、急行か
    for (final v in s.hand ?? const <Suji>[])
      (v.start, v.down, v.express && s.stops.any((p) => p.local)),
  ];
  for (final down in [if (s.hand == null) ...[true, false]]) {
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
  final lost = <Suji>[];
  var waited = 0.0;
  final spent = {true: 0.0, false: 0.0}, plain = {true: 0.0, false: 0.0};
  for (final (start, down, express) in plan) {
    final arrive = List<double>.filled(n, double.nan);
    final depart = List<double>.filled(n, double.nan);
    final holds = <(int, double, double)>[];
    var t = start, wait = 0.0, nominal = 0.0;
    var late = false;
    var longest = 0.0, where = 0;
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
        final stay =
            skip ? 0.0 : math.max(0.0, math.min(dwell, whole * 0.5) + extra);
        into.add((j, at, at + stay));
        at += stay;
      }
      final inside = into.last.$2; // 最後の停留所に着くまで
      final go = limited ? blocks[b].earliest(t, inside, down) : t;
      wait += go - t;
      if (k > 0 && go - t > longest) (longest, where) = (go - t, a);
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
      lost.add(Suji(start, down, express));
      continue;
    }
    arrive[down ? 0 : n - 1] = depart[down ? 0 : n - 1];
    depart[down ? n - 1 : 0] = arrive[down ? n - 1 : 0];
    if (limited) {
      for (final (b, from, to) in holds) {
        blocks[b].hold(from, to, down);
      }
    }
    final run = Run(down, express, arrive, depart)..asked = start;
    runs.add(run);
    final took = run.end - run.start, lag = run.start - start;
    run
      ..wait = math.max(0, wait - lag)
      ..waitAt = where;
    spent[express] = spent[express]! + took;
    plain[express] = plain[express]! + took - (wait - lag);
    waited += wait - lag;
  }

  runs.sort((a, b) => a.start.compareTo(b.start));
  List<double>? hours;
  if (s.hand != null && runs.isNotEmpty) {
    hours = List.filled(share.length, 0.0);
    for (final r in runs) {
      final h = (r.start ~/ 60 - firstHour).clamp(0, share.length - 1);
      hours[h] += 1 / runs.length;
    }
  }
  double rate(bool express) => plain[express]! <= 0
      ? 1
      : math.max(1, spent[express]! / plain[express]!);
  return Timetable(
    runs: runs,
    vehicles: _assign(runs, Assumptions.of(s.mode).turnaroundMinutes),
    dropped: lost.length,
    lost: lost..sort((a, b) => a.start.compareTo(b.start)),
    hours: hours,
    even: hours == null ? 1 : _evenness(s.mode, runs, clock),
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

/// 乗りたい時刻から、いちばん近い便までの差（分）の平均を、自動で組んだときと比べる。
double _evenness(Mode mode, List<Run> runs, double Function(double) clock) {
  final demand = demandByHour(mode);
  double away(List<double> starts) {
    if (starts.isEmpty) return 1440;
    starts.sort();
    var sum = 0.0, all = 0.0;
    var k = 0;
    for (var m = 0; m < demand.length * 12; m++) {
      final t = firstHour * 60 + m * 5 + 2.5;
      while (k + 1 < starts.length &&
          (starts[k + 1] - t).abs() <= (starts[k] - t).abs()) {
        k++;
      }
      final d = demand[m ~/ 12];
      sum += d * (starts[k] - t).abs();
      all += d;
    }
    return sum / all;
  }

  final n = math.max(1, (runs.length / 2).round());
  final usual = away([for (var k = 0; k < n; k++) clock((k + 0.5) / n)]);
  final mine = (away([for (final r in runs) if (r.down) r.start]) +
          away([for (final r in runs) if (!r.down) r.start])) /
      2;
  // 5 分きざみで見るので、1 分より細かい差は比べない
  return ((usual + 1) / (mine + 1)).clamp(0.02, 1.2).toDouble();
}

/// [index] 番のスジを、待たずに走れる時刻までずらす量（分）。見つからなければ null。
/// 近い時刻から 1 分ずつ、前後 30 分までを試す。
double? shiftToFit(Service s, List<double> sectionKm, int index) {
  final hand = s.hand!;
  bool same(Run r, Suji v) =>
      r.asked == v.start && r.down == v.down && r.express == v.express;
  // ほかの便の待ちと、走れない本数を増やさないこと
  double others(Timetable t, Suji v) => t.runs.fold(
      t.dropped * 100.0, (a, r) => same(r, v) ? a : a + r.wait + r.late);
  final before = others(buildTimetable(s, sectionKm), hand[index]);
  for (var m = 1; m <= 30; m++) {
    for (final d in [m.toDouble(), -m.toDouble()]) {
      final next = hand[index].moved(d);
      if (next.start != hand[index].start + d || hand.contains(next)) continue;
      final t = buildTimetable(
          s.withHand([...hand]..[index] = next), sectionKm);
      final run = t.runs.where((r) => same(r, next)).firstOrNull;
      if (run != null &&
          run.wait < 0.25 &&
          run.late < 0.25 &&
          others(t, next) < before + 0.25) {
        return d;
      }
    }
  }
  return null;
}
