import 'dart:math' as math;

import 'assumptions.dart';
import 'geo.dart';
import 'population.dart';
import 'rail_demand.dart';

class Stop {
  const Stop(this.name, this.at);
  final String name;
  final LatLon at;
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
    this.dwellMinutes = 0,
    this.operatingHours = 18,
  });

  final Mode mode;
  final List<Stop> stops;
  final int tripsPerDay; // 片道・1 日の便数
  final int seats;
  final double fareYen; // 1 乗車の運賃（初乗り。均一ならこれだけ）
  final double farePerKmYen; // 乗った距離で加わる運賃
  final Structure structure;
  final double? okuPerKm; // 建設費の単価を自分で決めるとき（億円 / km）
  final double speedKmh; // 停車時間を含む平均の速さ
  final double dwellMinutes;
  final double operatingHours;

  double fareFor(double km) => fareYen + farePerKmYen * km;
}

class Result {
  const Result({
    required this.demand,
    required this.riders,
    required this.peakLoad,
    required this.stopPopulation,
    required this.sectionRiders,
    required this.stopUse,
    required this.lengthKm,
    required this.vehicles,
    required this.revenueYen,
    required this.operatingCostYen,
    required this.sectionKm,
    required this.constructionOku,
    this.parallelRiders = 0,
    this.calibrated = false,
  });

  final bool calibrated; // 駅の実績で学習した推計かどうか

  final double demand; // 乗りたい人（人／日）
  final double riders; // 定員に収まる人（人／日）
  final double peakLoad; // ピーク時の最混雑区間の乗車率（1.0 = 満員）
  final List<double> stopPopulation; // 停留所ごとの利用圏人口
  final List<double> sectionRiders; // 区間ごとの乗車人数（両方向）
  final List<double> stopUse; // 停留所ごとの乗降人数（乗車＋降車）
  final double lengthKm;
  final int vehicles;
  final double revenueYen; // 1 日
  final double operatingCostYen; // 1 日（建設費は含まない）
  final List<double> sectionKm;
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
  const Site({
    required this.population,
    required this.opportunities,
    required this.daily,
    required this.parallel,
  });

  factory Site.of(PopulationGrid grid, Mode mode, List<Stop> stops,
      {RailDemand? rail, String? exclude, Assumptions? override}) {
    final a = override ?? Assumptions.of(mode);
    final at = [for (final s in stops) s.at];
    final learned = mode == Mode.rail && rail != null;
    return Site(
      population: catchments(grid, stops, a),
      opportunities:
          learned ? const [] : [for (final p in at) _opportunities(grid, p, a)],
      daily: learned ? rail.estimate(grid, at, exclude: exclude) : null,
      parallel: mode == Mode.air || rail == null
          ? const []
          : [for (final p in at) rail.linesNear(p, exclude: exclude)],
    );
  }

  final List<double> population;
  final List<double> opportunities;
  final List<double>? daily; // 学習した推計（鉄道だけ）
  final List<Set<String>> parallel; // 停留所の近くを通る今の路線
}

/// 停留所の利用圏人口。近い停留所が取り、遠い人ほど使わない。
List<double> catchments(
    PopulationGrid grid, List<Stop> stops, Assumptions a) {
  final best = <Cell, (int, double)>{};
  for (var i = 0; i < stops.length; i++) {
    for (final (cell, d) in grid.within(stops[i].at, a.catchmentKm)) {
      final now = best[cell];
      if (now == null || d < now.$2) best[cell] = (i, d);
    }
  }
  final result = List<double>.filled(stops.length, 0);
  best.forEach((cell, v) {
    result[v.$1] += cell.population * math.exp(-v.$2 / a.decayKm);
  });
  return result;
}

/// ある地点から見た「行き先全体」の大きさ。
double _opportunities(PopulationGrid grid, LatLon from, Assumptions a) {
  var sum = 0.0;
  for (final (cell, d) in grid.within(from, a.destinationRadiusKm)) {
    sum += cell.population * math.exp(-d / a.destinationKm);
  }
  return sum;
}

/// 路線を選ぶ割合（二項ロジット）。所要時間と運賃を分に換算して比べる。
double modeShare(double routeMinutes, double otherMinutes, double scale) =>
    1 / (1 + math.exp((routeMinutes - otherMinutes) / scale));

/// 乗降人数の比を保ったまま、停留所どうしの移動に割り振る。
List<List<double>> _pairs(List<double> use) {
  final n = use.length;
  final k = List<double>.filled(n, 1);
  for (var round = 0; round < 50; round++) {
    for (var i = 0; i < n; i++) {
      var sum = 0.0;
      for (var j = 0; j < n; j++) {
        if (j != i) sum += k[j] * use[j];
      }
      // 行き来は同じ数とし、i の乗降の半分が i を出発する
      k[i] = sum > 0 ? (k[i] + 1 / (2 * sum)) / 2 : 0;
    }
  }
  return [
    for (var i = 0; i < n; i++)
      [for (var j = 0; j < n; j++) i == j ? 0 : k[i] * use[i] * k[j] * use[j]]
  ];
}

/// 距離に応じたふつうの運賃。10 km まで 250 円、その先は 1 km 16 円を足す（仮定）。
double referenceFare(double km) => 250 + 16 * math.max(0.0, km - 10);

/// 学習データの「ふつうの」運行に比べて、どれだけ使われるか（1 が同じ）。
/// 待ち時間・乗車時間・運賃の差を分に換算する。運賃を上げ続けると 0 に近づく。
double serviceFactor(Service s, double rideKm, Assumptions a) {
  const refTrips = 100, refSpeed = 35.0;
  double wait(int trips) => math.min(s.operatingHours * 60 / trips / 2, 30.0);
  final delta = wait(s.tripsPerDay) -
      wait(refTrips) +
      rideKm / s.speedKmh * 60 -
      rideKm / refSpeed * 60 +
      (s.fareFor(rideKm) - referenceFare(rideKm)) / a.valueOfTimeYenPerMin;
  return 2 / (1 + math.exp(delta / a.logitScaleMinutes));
}

/// [rail] を渡すと、鉄道は駅の実績から学習した推計を使う。
/// バスと航空には照合できる実績がまだないため、仮の係数の式を使う。
/// [exclude] は、実在の路線を試すときに周りの路線から除く、その路線の名前。
Result simulate(PopulationGrid grid, Service s,
    {RailDemand? rail, Assumptions? override, String? exclude, Site? site}) {
  final a = override ?? Assumptions.of(s.mode);
  final n = s.stops.length;
  if (n < 2 || s.tripsPerDay <= 0 || s.speedKmh <= 0) {
    throw ArgumentError('停留所は 2 か所以上、便数と速度は 0 より大きくしてください');
  }
  final base = site ??
      Site.of(grid, s.mode, s.stops,
          rail: rail, exclude: exclude, override: override);

  final section = [
    for (var i = 0; i < n - 1; i++)
      s.stops[i].at.kmTo(s.stops[i + 1].at) * a.detour
  ];
  final at = [0.0]; // 始点からの道のり
  for (final km in section) {
    at.add(at.last + km);
  }
  final length = at.last;
  final daily = base.daily;
  final od = daily == null ? null : _pairs(daily);
  final pop = base.population;
  final wait = math.min(s.operatingHours * 60 / s.tripsPerDay / 2, 30.0);

  final change = List<double>.filled(n + 1, 0); // 区間の人数の増減
  final use = List<double>.filled(n, 0);
  var demand = 0.0, revenue = 0.0, parallel = 0.0;
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      if (i == j) continue;
      final lo = math.min(i, j), hi = math.max(i, j);
      final along = at[hi] - at[lo];
      final double d;
      if (od != null) {
        d = od[i][j] * serviceFactor(s, along, a);
      } else {
        final total = base.opportunities[i];
        if (total <= 0) continue;
        final direct = s.stops[i].at.kmTo(s.stops[j].at);
        // i の人の移動のうち j の利用圏へ向かう分
        final toJ = pop[j] * math.exp(-direct / a.destinationKm);
        final trips =
            pop[i] * a.tripsPerPersonDay * math.min(1.0, toJ / total);
        final access = a.decayKm / a.accessSpeedKmh * 60;
        final ride = along / s.speedKmh * 60 + (hi - lo - 1) * s.dwellMinutes;
        final route = 2 * access + a.fixedMinutes + wait + ride +
            s.fareFor(along) / a.valueOfTimeYenPerMin;
        final otherKm = direct * 1.3;
        final other = a.otherFixedMinutes + otherKm / a.otherSpeedKmh * 60 +
            otherKm * a.otherYenPerKm / a.valueOfTimeYenPerMin;
        d = trips * modeShare(route, other, a.logitScaleMinutes);
      }
      if (d <= 0) continue;
      demand += d;
      revenue += d * s.fareFor(along);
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
  final flow = <double>[];
  var on = 0.0;
  for (var k = 0; k < n - 1; k++) {
    flow.add(on += change[k]);
  }

  // 片方向の最混雑区間をピーク 1 時間の定員と比べる
  final maxFlow = flow.fold(0.0, math.max);
  final perHour = math.max(1.0, s.tripsPerDay / s.operatingHours);
  final load = maxFlow / 2 * a.peakShare / (perHour * s.seats);
  final dayLoad = maxFlow / 2 / (s.tripsPerDay * s.seats);
  final fit = math.min(1.0, dayLoad <= 0 ? 1.0 : 1 / dayLoad);

  final oneWayMinutes =
      length / s.speedKmh * 60 + (n - 2) * s.dwellMinutes;
  final cycle = 2 * (oneWayMinutes + a.turnaroundMinutes);
  final vehicles =
      math.max(1, (cycle * s.tripsPerDay / (s.operatingHours * 60)).ceil());
  final cars = s.mode == Mode.rail
      ? math.max(1, (s.seats / Assumptions.seatsPerCar).round())
      : 1;
  final perKm = s.mode == Mode.rail && s.structure == Structure.tunnel
      ? Assumptions.tunnelCostPerCarKm
      : a.costPerVehicleKm;
  final vehicleKm = 2 * length * s.tripsPerDay * cars;
  final vehicleHours = cycle * s.tripsPerDay / 60;

  return Result(
    demand: demand,
    riders: demand * fit,
    peakLoad: load,
    stopPopulation: pop,
    sectionRiders: [for (final f in flow) f * fit],
    stopUse: [for (final u in use) u * fit],
    lengthKm: length,
    sectionKm: section,
    calibrated: daily != null,
    vehicles: vehicles,
    revenueYen: revenue * fit,
    operatingCostYen:
        vehicleKm * perKm + vehicleHours * a.costPerVehicleHour,
    constructionOku: length * (s.okuPerKm ?? s.structure.okuPerKm),
    parallelRiders: parallel * fit,
  );
}
