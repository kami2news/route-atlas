import 'dart:math' as math;

import 'demand.dart' show Airport;
import 'geo.dart';
import 'population.dart';

/// 自分の会社の、ほかの鉄道路線の駅。実在の駅と同じように、乗り継ぎの相手として数える。
class OwnStation {
  const OwnStation(this.at, this.daily, this.line);
  final LatLon at;
  final double daily; // 1 日の乗降人数
  final String line;
}

/// 全国の駅の実績から学習した、鉄道の駅の乗降人数の推計。
/// 説明変数の作り方は tools/calibrate.py の features_for と同じにする。
class RailDemand {
  /// [model] は data/model.json、[rail] は data/rail.json を読み込んだもの。
  /// [jobs] は 1 km メッシュの従業者数。
  RailDemand(Map<String, dynamic> model, Map<String, dynamic> rail,
      {required this.jobs, required this.airports})
      : _airport = model['airport'] as Map<String, dynamic>,
        _base = (model['base'] as num).toDouble(),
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

  final PopulationGrid jobs;
  final List<Airport> airports;
  final Map<String, dynamic> _airport;
  final double _base;
  final List<List<dynamic>> _trees;
  final List<_Station> _stations = [];
  late final PopulationGrid _index; // 駅の番号を引くために流用する

  /// 停車する順の [stops] について、駅ごとの 1 日の乗降人数を推計する。
  /// [exclude] は周りの駅から除く路線名（実在の路線で確かめるときに使う）。
  List<double> estimate(PopulationGrid grid, List<LatLon> stops,
      {String? exclude, List<OwnStation> linked = const []}) {
    final daily = [
      for (final row in _features(grid, stops, exclude, const []))
        _predict(row)
    ];
    if (linked.isNotEmpty) {
      // 式の誤差で、つながったのに減ることがある。つながる前を下回らないようにする
      for (final (i, row)
          in _features(grid, stops, exclude, linked).indexed) {
        daily[i] = math.max(daily[i], _predict(row));
      }
    }
    _addAirports(daily, stops, exclude, linked);
    return daily;
  }

  /// 大きな空港のいちばん近くの駅に、空港の旅客の一定割合を足す。
  /// 空港に来ている鉄道が他にもあれば、その数で等分する。
  void _addAirports(List<double> daily, List<LatLon> stops, String? exclude,
      List<OwnStation> linked) {
    final reach = (_airport['km'] as num).toDouble();
    for (final a in airports) {
      if (a.yearly < (_airport['min'] as num)) continue;
      var best = 0;
      for (var i = 1; i < stops.length; i++) {
        if (a.at.kmTo(stops[i]) < a.at.kmTo(stops[best])) best = i;
      }
      if (a.at.kmTo(stops[best]) > reach) continue;
      final lines = {
        for (final (cell, _) in _index.within(a.at, reach))
          _stations[cell.population.toInt()].line,
        for (final o in linked)
          if (o.at.kmTo(a.at) <= reach) o.line,
      }..removeWhere((l) => l == exclude || l.contains('新幹線'));
      daily[best] += (_airport['share'] as num) *
          a.yearly / 365 / (lines.length + 1);
    }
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

  /// 区画をいちばん近い駅に割り当て、1 km 以内の合計と、遠いほど軽くした合計を出す。
  static (List<double>, List<double>) _catchment(
      PopulationGrid grid, List<LatLon> stops) {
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
    return (near, wide);
  }

  List<List<double>> _features(
      PopulationGrid grid, List<LatLon> stops, String? exclude,
      List<OwnStation> linked) {
    final n = stops.length;
    final (near, wide) = _catchment(grid, stops);
    final (jobNear, jobWide) = _catchment(jobs, stops);

    double log1p(double v) => math.log(1 + v);
    final rows = <List<double>>[];
    for (var i = 0; i < n; i++) {
      final ring = [0.0, 0.0, 0.0];
      var reach = 0.0, far = 0.0;
      void count(double daily, double d) {
        if (d <= 5) ring[d <= 0.4 ? 0 : d <= 1.5 ? 1 : 2] += daily;
        reach += daily * math.exp(-d / 3);
        far += daily * math.exp(-d / 10);
      }

      for (final (cell, d) in _index.within(stops[i], 30)) {
        final s = _stations[cell.population.toInt()];
        if (s.line != exclude) count(s.daily, d);
      }
      for (final o in linked) {
        final d = o.at.kmTo(stops[i]);
        if (d <= 30) count(o.daily, d);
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
        log1p(jobNear[i]), log1p(jobWide[i]),
        log1p(jobs.within(stops[i], 2).fold(0.0,
            (a, v) => a + v.$1.population * math.exp(-math.pow(v.$2 / 0.5, 2)))),
        log1p(jobs.within(stops[i], 15).fold(
            0.0, (a, v) => a + v.$1.population * math.exp(-v.$2 / 5))),
        log1p(jobWide.fold(0.0, (a, v) => a + v)),
        log1p(jobWide.fold(0.0, math.max)),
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
