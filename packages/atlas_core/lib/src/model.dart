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
    this.dwellMinutes = 0.5,
    this.operatingHours = 18,
  });

  final Mode mode;
  final List<Stop> stops;
  final int tripsPerDay; // 片道・1 日の便数
  final int seats;
  final double fareYen; // 1 乗車の運賃（均一）
  final double speedKmh;
  final double dwellMinutes;
  final double operatingHours;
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

/// 学習データの「ふつうの」運行に比べて、どれだけ使われるか（1 が同じ）。
/// 待ち時間・乗車時間・運賃の差を分に換算する。運賃を上げ続けると 0 に近づく。
double serviceFactor(Service s, double rideKm, Assumptions a) {
  const refTrips = 100, refSpeed = 35.0, refFare = 250.0;
  double wait(int trips) => math.min(s.operatingHours * 60 / trips / 2, 30.0);
  final delta = wait(s.tripsPerDay) -
      wait(refTrips) +
      rideKm / s.speedKmh * 60 -
      rideKm / refSpeed * 60 +
      (s.fareYen - refFare) / a.valueOfTimeYenPerMin;
  return 2 / (1 + math.exp(delta / a.logitScaleMinutes));
}

/// [rail] を渡すと、鉄道は駅の実績から学習した推計を使う。
/// バスと航空には照合できる実績がまだないため、仮の係数の式を使う。
Result simulate(PopulationGrid grid, Service s,
    {RailDemand? rail, Assumptions? override}) {
  final a = override ?? Assumptions.of(s.mode);
  final n = s.stops.length;
  if (n < 2 || s.tripsPerDay <= 0 || s.speedKmh <= 0) {
    throw ArgumentError('停留所は 2 か所以上、便数と速度は 0 より大きくしてください');
  }

  final section = [
    for (var i = 0; i < n - 1; i++)
      s.stops[i].at.kmTo(s.stops[i + 1].at) * a.detour
  ];
  final length = section.fold(0.0, (x, y) => x + y);
  final pop = catchments(grid, s.stops, a);
  final total = [for (final st in s.stops) _opportunities(grid, st.at, a)];
  final wait = math.min(s.operatingHours * 60 / s.tripsPerDay / 2, 30.0);

  final flow = List<double>.filled(n - 1, 0);
  final use = List<double>.filled(n, 0);
  var demand = 0.0;
  final learned = s.mode == Mode.rail && rail != null;
  if (learned) {
    final daily = rail.estimate(grid, [for (final st in s.stops) st.at]);
    final od = _pairs(daily);
    for (var i = 0; i < n; i++) {
      for (var j = 0; j < n; j++) {
        if (i == j) continue;
        final lo = math.min(i, j), hi = math.max(i, j);
        var along = 0.0;
        for (var k = lo; k < hi; k++) {
          along += section[k];
        }
        final d = od[i][j] * serviceFactor(s, along, a);
        demand += d;
        use[i] += d;
        use[j] += d;
        for (var k = lo; k < hi; k++) {
          flow[k] += d;
        }
      }
    }
  }
  for (var i = 0; !learned && i < n; i++) {
    for (var j = 0; j < n; j++) {
      if (i == j || total[i] <= 0) continue;
      final direct = s.stops[i].at.kmTo(s.stops[j].at);
      final lo = math.min(i, j), hi = math.max(i, j);
      var along = 0.0;
      for (var k = lo; k < hi; k++) {
        along += section[k];
      }

      // i の人の移動のうち j の利用圏へ向かう分
      final toJ = pop[j] * math.exp(-direct / a.destinationKm);
      final trips = pop[i] * a.tripsPerPersonDay * math.min(1.0, toJ / total[i]);
      if (trips <= 0) continue;

      final access = a.decayKm / a.accessSpeedKmh * 60;
      final ride = along / s.speedKmh * 60 + (hi - lo - 1) * s.dwellMinutes;
      final route = 2 * access + a.fixedMinutes + wait + ride +
          s.fareYen / a.valueOfTimeYenPerMin;
      final otherKm = direct * 1.3;
      final other = a.otherFixedMinutes + otherKm / a.otherSpeedKmh * 60 +
          otherKm * a.otherYenPerKm / a.valueOfTimeYenPerMin;

      final d = trips * modeShare(route, other, a.logitScaleMinutes);
      demand += d;
      use[i] += d;
      use[j] += d;
      for (var k = lo; k < hi; k++) {
        flow[k] += d;
      }
    }
  }

  // 片方向の最混雑区間をピーク 1 時間の定員と比べる
  final maxFlow = flow.fold(0.0, math.max);
  final perHour = math.max(1.0, s.tripsPerDay / s.operatingHours);
  final load = maxFlow / 2 * a.peakShare / (perHour * s.seats);
  final dayLoad = maxFlow / 2 / (s.tripsPerDay * s.seats);
  final fit = math.min(1.0, dayLoad <= 0 ? 1.0 : 1 / dayLoad);
  final riders = demand * fit;

  final oneWayMinutes =
      length / s.speedKmh * 60 + (n - 2) * s.dwellMinutes;
  final cycle = 2 * (oneWayMinutes + a.turnaroundMinutes);
  final vehicles =
      math.max(1, (cycle * s.tripsPerDay / (s.operatingHours * 60)).ceil());
  final vehicleKm = 2 * length * s.tripsPerDay;
  final vehicleHours = cycle * s.tripsPerDay / 60;

  return Result(
    demand: demand,
    riders: riders,
    peakLoad: load,
    stopPopulation: pop,
    sectionRiders: [for (final f in flow) f * fit],
    stopUse: [for (final u in use) u * fit],
    lengthKm: length,
    calibrated: learned,
    vehicles: vehicles,
    revenueYen: riders * s.fareYen,
    operatingCostYen: vehicleKm * a.costPerVehicleKm +
        vehicleHours * a.costPerVehicleHour,
  );
}
