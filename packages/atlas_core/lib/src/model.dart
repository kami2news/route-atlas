import 'dart:math' as math;

import 'assumptions.dart';
import 'demand.dart';
import 'geo.dart';

/// 停留所。[via] と [structure] は、ここから次の停留所までの区間の性質。
class Stop {
  const Stop(this.name, this.at, {this.via = const [], this.structure});
  final String name;
  final LatLon at;
  final List<LatLon> via; // 途中の曲がり角
  final Structure? structure; // null なら路線全体と同じ造り

  Stop copyWith({String? name, LatLon? at, List<LatLon>? via,
          Structure? Function()? structure}) =>
      Stop(name ?? this.name, at ?? this.at,
          via: via ?? this.via,
          structure: structure == null ? this.structure : structure());
}

/// 区間の道のり。曲がり角があれば折れ線の長さ。直線に一定の倍率を掛けた値より短くはしない。
double sectionLength(Mode mode, Stop from, LatLon to) {
  final straight = from.at.kmTo(to) * Assumptions.of(mode).detour;
  if (from.via.isEmpty) return straight;
  var sum = 0.0;
  var last = from.at;
  for (final p in [...from.via, to]) {
    sum += last.kmTo(p);
    last = p;
  }
  return math.max(sum, straight);
}

class Service {
  const Service({
    required this.mode,
    required this.stops,
    required this.tripsPerDay,
    required this.seats,
    required this.fareYen,
    required this.speedKmh,
    this.farePerKmYen = 0,
    this.structure = Structure.elevated,
    this.okuPerKm,
    this.operatingHours = 18,
    this.sectionKm,
  });

  final Mode mode;
  final List<Stop> stops;
  final int tripsPerDay; // 片道・1 日の便数
  final int seats;
  final double fareYen; // 1 乗車の運賃（均一ならこれだけ）
  final double farePerKmYen; // 乗った距離で加わる運賃
  final Structure structure;
  final double? okuPerKm; // 建設費の単価を自分で決めるとき（億円 / km）
  final double speedKmh; // 停車時間を含む平均の速さ
  final double operatingHours;

  /// 区間ごとの道のり。null の区間は、直線距離に一定の倍率を掛ける。
  final List<double?>? sectionKm;

  double fareFor(double km) => fareYen + farePerKmYen * km;

  /// [i] 番目の区間の造りと、1 km あたりの建設費（億円）。
  Structure structureOf(int i) => stops[i].structure ?? structure;
  double okuPerKmOf(int i) =>
      stops[i].structure?.okuPerKm ?? okuPerKm ?? structure.okuPerKm;
}

class Result {
  const Result({
    required this.demand,
    required this.riders,
    required this.peakLoad,
    required this.sectionRiders,
    required this.sectionKm,
    required this.sectionRevenueYen,
    required this.sectionCostYen,
    required this.stopUse,
    required this.lengthKm,
    required this.vehicles,
    required this.revenueYen,
    required this.operatingCostYen,
    required this.constructionOku,
    required this.parallelRiders,
  });

  final double demand; // 乗りたい人（人／日）
  final double riders; // 定員に収まる人（人／日）
  final double peakLoad; // ピーク時の最混雑区間の乗車率（1.0 = 満員）
  final List<double> sectionRiders; // 区間ごとの乗車人数（両方向）
  final List<double> sectionKm;
  final List<double> sectionRevenueYen; // 1 日。運賃を乗った距離で区間に分けたもの
  final List<double> sectionCostYen; // 1 日
  final List<double> stopUse; // 停留所ごとの乗降人数（乗車＋降車）
  final double lengthKm;
  final int vehicles;
  final double revenueYen; // 1 日
  final double operatingCostYen; // 1 日（建設費は含まない）
  final double constructionOku; // 億円
  final double parallelRiders; // 今ある 1 本の路線でも行ける移動の人数

  double get balanceYenPerYear => (revenueYen - operatingCostYen) * 365;

  /// 建設費を毎年の収支で返し終えるまでの年数。赤字なら null。
  double? get paybackYears => balanceYenPerYear <= 0
      ? null
      : constructionOku * 1e8 / balanceYenPerYear;

  /// 輸送密度（人 / 日）。どの 1 km も平均で何人が通るか。
  double get density {
    var sum = 0.0;
    for (var i = 0; i < sectionKm.length; i++) {
      sum += sectionRiders[i] * sectionKm[i];
    }
    return lengthKm > 0 ? sum / lengthKm : 0;
  }
}

/// 停留所の場所だけで決まる計算の結果。運賃や便数を変えるときに使い回す。
class Site {
  const Site({required this.typical, this.parallel = const []});

  /// [exclude] は、実在の路線を試すときに周りの路線から除く、その路線の名前。
  factory Site.of(DemandModel model, Mode mode, List<Stop> stops,
      {String? exclude}) {
    final at = [for (final s in stops) s.at];
    return Site(
      typical: model.typical(mode, at, exclude: exclude, via: [
        for (final s in stops) s.via,
      ]),
      parallel: mode == Mode.air
          ? const []
          : [for (final p in at) model.rail.linesNear(p, exclude: exclude)],
    );
  }

  final List<List<double>> typical; // ふつうの運行での移動（人 / 日）
  final List<Set<String>> parallel; // 停留所の近くを通る今の鉄道
}

/// 「ふつうの運行」に比べて、どれだけ使われるか（1 が同じ、最大で 2）。
/// 待ち時間・乗車時間・運賃の差を分に換算する。運賃を上げ続けると 0 に近づく。
/// [refKm] は、遠回りをしないときの道のり。省くと [rideKm] と同じ。
double serviceFactor(Service s, double rideKm, double refTrips,
    {double? refKm}) {
  final plain = refKm ?? rideKm;
  final a = Assumptions.of(s.mode);
  double wait(double trips) =>
      math.min(s.operatingHours * 60 / trips / 2, a.maxWaitMinutes);
  final delta = wait(s.tripsPerDay.toDouble()) -
      wait(refTrips) +
      (rideKm / s.speedKmh - plain / a.refSpeed) * 60 +
      (s.fareFor(rideKm) - Assumptions.refFare(s.mode, plain)) /
          a.valueOfTimeYenPerMin;
  return 2 / (1 + math.exp(delta / a.logitScaleMinutes));
}

/// 1 日の人数と費用を推計する。[site] を渡すと、場所の計算を省く。
Result simulate(DemandModel model, Service s, {String? exclude, Site? site}) {
  final a = Assumptions.of(s.mode);
  final n = s.stops.length;
  if (n < 2 || s.tripsPerDay <= 0 || s.speedKmh <= 0 || s.seats <= 0) {
    throw ArgumentError('停留所は 2 か所以上、便数・定員・速さは 0 より大きくしてください');
  }
  final base = site ?? Site.of(model, s.mode, s.stops, exclude: exclude);

  final section = [
    for (var i = 0; i < n - 1; i++)
      s.sectionKm?[i] ?? sectionLength(s.mode, s.stops[i], s.stops[i + 1].at)
  ];
  final at = _fromStart(section);
  final length = at.last;
  final refTrips = _refTrips(s.mode, base);
  final plain = _fromStart(_plainKm(s, section));

  final change = List<double>.filled(n + 1, 0); // 区間の人数の増減
  final fareChange = List<double>.filled(n + 1, 0); // 1 km あたりの運賃収入の増減
  final use = List<double>.filled(n, 0);
  var demand = 0.0, revenue = 0.0, parallel = 0.0;
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      if (i == j || _samePlace(s.stops[i], s.stops[j])) continue;
      final lo = math.min(i, j), hi = math.max(i, j);
      final along = at[hi] - at[lo];
      final d = base.typical[i][j] *
          serviceFactor(s, along, refTrips, refKm: plain[hi] - plain[lo]);
      if (d <= 0) continue;
      demand += d;
      final paid = d * s.fareFor(along);
      revenue += paid;
      fareChange[lo] += paid / along;
      fareChange[hi] -= paid / along;
      use[i] += d;
      use[j] += d;
      change[lo] += d;
      change[hi] -= d;
      if (base.parallel.isNotEmpty &&
          base.parallel[i].any(base.parallel[j].contains)) {
        parallel += d;
      }
    }
  }
  final flow = <double>[], sectionRevenue = <double>[];
  var on = 0.0, farePerKm = 0.0;
  for (var k = 0; k < n - 1; k++) {
    flow.add(on += change[k]);
    sectionRevenue.add((farePerKm += fareChange[k]) * section[k]);
  }

  // 片方向の最混雑区間をピーク 1 時間の定員と比べる
  final maxFlow = flow.fold(0.0, math.max);
  final perHour = math.max(1.0, s.tripsPerDay / s.operatingHours);
  final load = maxFlow / 2 * a.peakShare / (perHour * s.seats);
  final dayLoad = maxFlow / 2 / (s.tripsPerDay * s.seats);
  final fit = math.min(1.0, dayLoad <= 0 ? 1.0 : 1 / dayLoad);

  final cycle = 2 * (length / s.speedKmh * 60 + a.turnaroundMinutes);
  final units = switch (s.mode) {
    Mode.rail => math.max(1, (s.seats / Assumptions.seatsPerCar).round()),
    Mode.bus => 1,
    Mode.air => s.seats,
  };

  final sectionCost = [
    for (var i = 0; i < n - 1; i++)
      2 * section[i] * s.tripsPerDay * units *
          Assumptions.unitCost(s.mode, s.structureOf(i))
  ];

  return Result(
    demand: demand,
    riders: demand * fit,
    peakLoad: load,
    sectionRiders: [for (final f in flow) f * fit],
    sectionKm: section,
    sectionRevenueYen: [for (final v in sectionRevenue) v * fit],
    sectionCostYen: sectionCost,
    stopUse: [for (final u in use) u * fit],
    lengthKm: length,
    vehicles: math.max(
        1, (cycle * s.tripsPerDay / (s.operatingHours * 60)).ceil()),
    revenueYen: revenue * fit,
    operatingCostYen: sectionCost.fold(0.0, (x, y) => x + y),
    constructionOku: [
      for (var i = 0; i < n - 1; i++) section[i] * s.okuPerKmOf(i)
    ].fold(0.0, (x, y) => x + y),
    parallelRiders: parallel * fit,
  );
}

/// 環状の路線の始点と終点など、同じ場所どうしの移動は数えない。
bool _samePlace(Stop a, Stop b) => a.at.kmTo(b.at) < 0.01;

List<double> _fromStart(List<double> section) {
  final at = [0.0];
  for (final km in section) {
    at.add(at.last + km);
  }
  return at;
}

/// 自分で曲げた区間を、曲げていないとみなした道のり。遠回りの不便を測る基準にする。
List<double> _plainKm(Service s, List<double> section) => [
      for (var i = 0; i < section.length; i++)
        s.stops[i].via.isEmpty
            ? section[i]
            : sectionLength(
                s.mode, Stop('', s.stops[i].at), s.stops[i + 1].at)
    ];

/// ふつうとみなす便数。航空は客数で大きく違うので、1 便 120 人になる便数にする。
double _refTrips(Mode mode, Site site) {
  if (mode != Mode.air) return Assumptions.of(mode).refTrips;
  final daily = site.typical
      .fold(0.0, (sum, row) => sum + row.fold(0.0, (x, y) => x + y));
  return (daily / 2 / 120).clamp(1.0, 100.0);
}

/// 停留所の組ごとの 1 日の乗車人数（両方向の合計）。[i] < [j] の側だけに入る。
List<List<double>> pairRiders(Site site, Service s, Result r) {
  final at = _fromStart(r.sectionKm);
  final refTrips = _refTrips(s.mode, site);
  final plain = _fromStart(_plainKm(s, r.sectionKm));
  final fit = r.demand > 0 ? r.riders / r.demand : 0.0;
  return [
    for (var i = 0; i < s.stops.length; i++)
      [
        for (var j = 0; j < s.stops.length; j++)
          i < j && !_samePlace(s.stops[i], s.stops[j])
              ? (site.typical[i][j] + site.typical[j][i]) *
                  serviceFactor(s, at[j] - at[i], refTrips,
                      refKm: plain[j] - plain[i]) *
                  fit
              : 0.0
      ]
  ];
}
