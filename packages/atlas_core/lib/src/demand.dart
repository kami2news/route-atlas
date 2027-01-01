import 'dart:math' as math;

import 'assumptions.dart';
import 'geo.dart';
import 'population.dart';
import 'rail_demand.dart';

class Airport {
  const Airport(this.name, this.at, this.domestic, this.yearly);
  final String name;
  final LatLon at;
  final double domestic; // 国内線の年間の乗降客数（2025 年）
  final double yearly; // 国際線も含む
}

/// 新しく開業した路線で、その路線を学習から外して推計した結果。
class NewLine {
  const NewLine(this.year, this.name, this.actual, this.estimate);
  final int year; // 開業年
  final String name;
  final double actual, estimate; // 乗降客数のある駅の合計（人 / 日）
}

/// 検証で分かった推計の確かさ。学習に使っていない路線での値。
class Reliability {
  const Reliability(this.routes, this.medianFactor, this.low, this.high);
  final int routes; // 確かめた路線の数
  final double medianFactor; // 誤差の中央値（倍）
  final double low, high; // 実績 ÷ 推計 の 10 % と 90 %
}

/// 全国のデータと学習した係数をまとめたもの。
/// どの交通機関も、公表されている路線の実績に当てはめた式で人数を出す。
class DemandModel {
  DemandModel({
    required this.grid,
    required this.rail,
    required this.airports,
    required Map<String, dynamic> railModel,
    required Map<String, dynamic> busAir,
  })  : _bus = _coef(busAir['bus']),
        _air = _coef(busAir['air']),
        newLines = [
          for (final v in (railModel['validation']['new_lines'] as List)
              .cast<List<dynamic>>())
            NewLine(v[0] as int, v[1] as String, (v[3] as num).toDouble(),
                (v[4] as num).toDouble())
        ],
        reliability = {
          Mode.rail: _reliability(
              railModel['validation'], 'lines', 'line_median_factor',
              'line_actual_over_estimate'),
          Mode.bus: _reliability(busAir['bus']['validation'], 'routes',
              'median_factor', 'actual_over_estimate'),
          Mode.air: _reliability(busAir['air']['validation'], 'routes',
              'median_factor', 'actual_over_estimate'),
        };

  /// data/ の JSON を読み込んだ値から作る。
  factory DemandModel.fromJson({
    required PopulationGrid grid,
    required PopulationGrid jobs,
    required Map<String, dynamic> model,
    required Map<String, dynamic> rail,
    required Map<String, dynamic> busAir,
    required List<dynamic> airports,
  }) {
    final all = [
      for (final a in airports.cast<Map<String, dynamic>>())
        Airport(
            a['name'] as String,
            LatLon((a['lat'] as num).toDouble(), (a['lon'] as num).toDouble()),
            ((a['domestic'] as num?) ?? 0).toDouble(),
            ((a['yearly'] as num?) ?? 0).toDouble()),
    ];
    return DemandModel(
      grid: grid,
      rail: RailDemand(model, rail, jobs: jobs, airports: all),
      railModel: model,
      busAir: busAir,
      airports: [
        for (final a in all)
          if (a.domestic > 0) a
      ],
    );
  }

  final PopulationGrid grid;
  final RailDemand rail;
  final List<Airport> airports;
  final Map<Mode, Reliability> reliability;
  final List<NewLine> newLines;
  final List<double> _bus, _air;

  static List<double> _coef(dynamic part) =>
      [for (final v in (part['coef'] as List)) (v as num).toDouble()];

  static Reliability _reliability(
      dynamic v, String count, String median, String ratio) {
    final r = v[ratio] as Map<String, dynamic>;
    return Reliability((v[count] as num).toInt(),
        (v[median] as num).toDouble(), (r['10'] as num).toDouble(),
        (r['90'] as num).toDouble());
  }

  Airport nearestAirport(LatLon p) =>
      airports.reduce((a, b) => a.at.kmTo(p) <= b.at.kmTo(p) ? a : b);

  /// ふつうの運行をしたときの、停留所どうしの移動（人 / 日、片方向ずつ）。
  /// [via] は、停留所ごとの、次の停留所までの曲がり角。バスの沿線の人口に使う。
  List<List<double>> typical(Mode mode, List<LatLon> stops,
          {String? exclude, List<List<LatLon>>? via,
          List<OwnStation> linked = const []}) =>
      switch (mode) {
        Mode.rail =>
          _pairs(rail.estimate(grid, stops, exclude: exclude, linked: linked)),
        Mode.bus => _pairs(_busUse(stops, via)),
        Mode.air => _airPairs(stops),
      };

  /// 沿線の人口から出した、バス 1 路線の 1 日の乗車人数。
  /// 置いた停留所の間にも、ふつうの間隔で停留所があるものとみなす。
  double busRiders(List<LatLon> stops, [List<List<LatLon>>? via]) {
    final parts = _corridor(stops, via);
    final sum = parts.fold(0.0, (a, b) => a + b);
    return sum <= 0 ? 0 : math.exp(_bus[0] + _bus[1] * math.log(sum));
  }

  List<double> _busUse(List<LatLon> stops, List<List<LatLon>>? via) {
    final total = busRiders(stops, via);
    final part = _corridor(stops, via);
    final sum = part.fold(0.0, (a, b) => a + b);
    if (sum <= 0) return List.filled(stops.length, 0);
    // 沿線の人口に比例して割り振り、駅前には乗り換えの分を足す（仮定）
    final weight = [
      for (var i = 0; i < stops.length; i++)
        part[i] / sum +
            0.3 * math.min(1.0, rail.usersNear(stops[i], 0.3) / 100000)
    ];
    final all = weight.fold(0.0, (a, b) => a + b);
    return [for (final w in weight) 2 * total * w / all];
  }

  /// 沿線の人口密度の平均 × 長さを、近い停留所に分けたもの。
  /// tools/calibrate_bus_air.py の corridor と同じ数え方にする。
  List<double> _corridor(List<LatLon> stops, List<List<LatLon>>? via) {
    final part = List<double>.filled(stops.length, 0);
    var length = 0.0;
    var count = 0;
    for (var s = 0; s < stops.length - 1; s++) {
      final line = [stops[s], ...?via?[s], stops[s + 1]];
      var whole = 0.0;
      for (var k = 0; k < line.length - 1; k++) {
        whole += line[k].kmTo(line[k + 1]);
      }
      length += whole;
      var done = 0.0;
      for (var k = 0; k < line.length - 1; k++) {
        final a = line[k], b = line[k + 1];
        final km = a.kmTo(b);
        final n = math.max(1, (km / 0.3).round());
        for (var i = 0; i <= n; i++) {
          final p = LatLon(a.lat + (b.lat - a.lat) * i / n,
              a.lon + (b.lon - a.lon) * i / n);
          part[(done + km * i / n) * 2 <= whole + 1e-9 ? s : s + 1] +=
              _density(p);
          count++;
        }
        done += km;
      }
    }
    return [for (final v in part) count == 0 ? 0 : v / count * length];
  }

  double _density(LatLon p) {
    var weight = 0.0, people = 0.0;
    // 海などで人口のない区画は一覧にないので、残りの区画の平均になる
    for (final (cell, d) in grid.within(p, 1.5)) {
      final k = math.exp(-math.pow(d / 0.6, 2));
      weight += k;
      people += k * cell.population;
    }
    return weight > 0 ? people / weight : 0;
  }

  /// 空港どうしの年間の旅客数（往復の合計）。
  double airPassengers(Airport a, Airport b) {
    final km = a.at.kmTo(b.at);
    if (km < 1) return 0;
    final sameLand = _land(a.at) == _land(b.at) && _land(a.at) != 2;
    return math.exp(_air[0] +
        _air[1] * math.log(a.domestic * b.domestic) +
        _air[2] * math.log(km) +
        (sameLand ? _air[3] * math.max(0.0, math.log(700 / km)) : 0));
  }

  static int _land(LatLon p) => p.lat > 41.35 && p.lon > 139.3
      ? 0
      : p.lat < 30.95
          ? 2
          : 1;

  List<List<double>> _airPairs(List<LatLon> stops) {
    final near = [for (final p in stops) nearestAirport(p)];
    return [
      for (var i = 0; i < stops.length; i++)
        [
          for (var j = 0; j < stops.length; j++)
            i == j ? 0 : airPassengers(near[i], near[j]) / 365 / 2
        ]
    ];
  }
}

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
