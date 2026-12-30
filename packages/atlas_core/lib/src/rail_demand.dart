import 'dart:math' as math;

import 'geo.dart';
import 'population.dart';

/// 全国の駅の実績から学習した、鉄道の駅の乗降人数の推計。
/// 説明変数の作り方は tools/calibrate.py の features_for と同じにする。
class RailDemand {
  /// [model] は data/model.json、[rail] は data/rail.json を読み込んだもの。
  RailDemand(Map<String, dynamic> model, Map<String, dynamic> rail)
      : _base = (model['base'] as num).toDouble(),
        _trees = (model['trees'] as List).cast<List<dynamic>>() {
    final lines = (rail['lines'] as List).cast<String>();
    for (final s in (rail['stations'] as List).cast<List<dynamic>>()) {
      final at =
          LatLon((s[0] as num).toDouble(), (s[1] as num).toDouble());
      _stations.add(_Station(at, (s[2] as num).toDouble(), lines[s[3] as int]));
    }
    _index = PopulationGrid([
      for (var i = 0; i < _stations.length; i++)
        Cell(_stations[i].at, i.toDouble())
    ]);
  }

  final double _base;
  final List<List<dynamic>> _trees;
  final List<_Station> _stations = [];
  late final PopulationGrid _index; // 駅の番号を引くために流用する

  /// 停車する順の [stops] について、駅ごとの 1 日の乗降人数を推計する。
  /// [exclude] は周りの駅から除く路線名（実在の路線で確かめるときに使う）。
  List<double> estimate(PopulationGrid grid, List<LatLon> stops,
      {String? exclude}) {
    return [for (final row in _features(grid, stops, exclude)) _predict(row)];
  }

  /// [p] から 0.8 km 以内に駅がある路線の名前。
  Set<String> linesNear(LatLon p, {String? exclude}) => {
        for (final (cell, _) in _index.within(p, 0.8))
          if (_stations[cell.population.toInt()].line != exclude)
            _stations[cell.population.toInt()].line,
      };

  /// [p] から [km] 以内の駅の、1 日の乗降人数の合計。
  double usersNear(LatLon p, double km) => _index.within(p, km).fold(
      0.0, (sum, v) => sum + _stations[v.$1.population.toInt()].daily);

  double _predict(List<double> row) {
    var total = _base;
    for (final tree in _trees) {
      var node = tree[0];
      while (node is List) {
        final next = row[node[0] as int] <= (node[1] as num) ? 2 : 3;
        node = tree[node[next] as int];
      }
      total += node as num;
    }
    return math.exp(total);
  }

  List<List<double>> _features(
      PopulationGrid grid, List<LatLon> stops, String? exclude) {
    final n = stops.length;
    final best = <Cell, (int, double)>{};
    for (var i = 0; i < n; i++) {
      for (final (cell, d) in grid.within(stops[i], 3)) {
        final now = best[cell];
        if (now == null || d < now.$2) best[cell] = (i, d);
      }
    }
    final near = List<double>.filled(n, 0), wide = List<double>.filled(n, 0);
    best.forEach((cell, v) {
      wide[v.$1] += cell.population * math.exp(-v.$2);
      if (v.$2 <= 1) near[v.$1] += cell.population;
    });

    double log1p(double v) => math.log(1 + v);
    final rows = <List<double>>[];
    for (var i = 0; i < n; i++) {
      final ring = [0.0, 0.0, 0.0];
      var reach = 0.0, far = 0.0;
      for (final (cell, d) in _index.within(stops[i], 30)) {
        final s = _stations[cell.population.toInt()];
        if (s.line == exclude) continue;
        if (d <= 5) {
          ring[d <= 0.4 ? 0 : d <= 1.5 ? 1 : 2] += s.daily;
        }
        reach += s.daily * math.exp(-d / 3);
        far += s.daily * math.exp(-d / 10);
      }
      var city = 0.0;
      for (final (cell, d) in grid.within(stops[i], 15)) {
        city += cell.population * math.exp(-d / 5);
      }
      final ends = [
        if (i > 0) stops[i].kmTo(stops[i - 1]),
        if (i < n - 1) stops[i].kmTo(stops[i + 1]),
      ];
      final spacing = ends.fold(0.0, (a, b) => a + b) / ends.length;
      rows.add([
        log1p(near[i]), log1p(wide[i]), log1p(city),
        log1p(ring[0]), log1p(ring[1]), log1p(ring[2]),
        ring[0] > 0 ? 1 : 0,
        i == 0 || i == n - 1 ? 1 : 0,
        math.log(math.max(0.2, spacing)),
        log1p(reach), log1p(far),
      ]);
    }

    var length = 0.0;
    for (var i = 0; i < n - 1; i++) {
      length += stops[i].kmTo(stops[i + 1]);
    }
    final inter = [for (final r in rows) r[3]];
    final maxInter = inter.fold(0.0, math.max);
    final sumInter = math
        .pow(inter.fold(0.0, (a, v) => a + math.exp(v) - 1), 0.25)
        .toDouble();
    for (var i = 0; i < n; i++) {
      rows[i].addAll([
        maxInter, sumInter, math.log(length + 0.1), n.toDouble(), i / (n - 1),
      ]);
    }
    return rows;
  }
}

class _Station {
  const _Station(this.at, this.daily, this.line);
  final LatLon at;
  final double daily;
  final String line;
}
