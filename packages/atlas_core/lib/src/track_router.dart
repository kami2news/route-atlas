import 'dart:math' as math;

import 'geo.dart';

/// 停留所と停留所の間の道すじ。
class SectionPath {
  const SectionPath(this.points, this.km);
  final List<LatLon> points;
  final double km;
}

/// 今ある線路の形をたどる。
class TrackRouter {
  TrackRouter(this._shapes);

  /// 路線名ごとの線の集まり。
  final Map<String, List<List<LatLon>>> _shapes;

  static const _reachKm = 0.4; // 線路からこの距離までの場所を、その線路の上とみなす

  /// [a] から [b] まで、[line] の線路をたどる。たどれないか、遠回りすぎるときは null。
  SectionPath? along(String line, LatLon a, LatLon b) {
    final paths = _shapes[line];
    if (paths == null) return null;
    final from = _nearest(paths, a), to = _nearest(paths, b);
    if (from == null || to == null) return null;

    final graph = <LatLon, List<(LatLon, double)>>{};
    final byPlace = <(double, double), LatLon>{};
    LatLon node(LatLon p) => byPlace[(p.lat, p.lon)] ??= p;
    void link(LatLon p, LatLon q) {
      final u = node(p), v = node(q), km = p.kmTo(q);
      (graph[u] ??= []).add((v, km));
      (graph[v] ??= []).add((u, km));
    }

    for (final (i, path) in paths.indexed) {
      for (var j = 0; j < path.length - 1; j++) {
        final on = [
          for (final n in [from, to])
            if (n.path == i && n.segment == j) n.at
        ]..sort((p, q) => path[j].kmTo(p).compareTo(path[j].kmTo(q)));
        final points = [path[j], ...on, path[j + 1]];
        for (var k = 0; k < points.length - 1; k++) {
          link(points[k], points[k + 1]);
        }
      }
    }

    final start = node(from.at), goal = node(to.at);
    final dist = {start: 0.0};
    final before = <LatLon, LatLon>{};
    final open = {start};
    while (open.isNotEmpty) {
      final u = open.reduce((p, q) => dist[p]! <= dist[q]! ? p : q);
      if (u == goal) break;
      open.remove(u);
      for (final (v, km) in graph[u]!) {
        final d = dist[u]! + km;
        if (d < (dist[v] ?? double.infinity)) {
          dist[v] = d;
          before[v] = u;
          open.add(v);
        }
      }
    }
    final km = dist[goal];
    final straight = a.kmTo(b);
    if (km == null || km > math.max(3 * straight, straight + 1)) return null;
    final back = [goal];
    while (back.last != start) {
      back.add(before[back.last]!);
    }
    // 駅の点と線路の点は少しずれるので、両端は停留所の位置にそろえる
    return SectionPath([a, ...back.reversed, b], math.max(km, straight));
  }

  static ({int path, int segment, LatLon at})? _nearest(
      List<List<LatLon>> paths, LatLon p) {
    final kx = math.cos(p.lat * math.pi / 180);
    ({int path, int segment, LatLon at})? best;
    var least = double.infinity;
    for (final (i, path) in paths.indexed) {
      for (var j = 0; j < path.length - 1; j++) {
        final a = path[j], b = path[j + 1];
        final ax = (a.lon - p.lon) * kx, ay = a.lat - p.lat;
        final dx = (b.lon - a.lon) * kx, dy = b.lat - a.lat;
        final len = dx * dx + dy * dy;
        final t =
            len == 0 ? 0.0 : (-(ax * dx + ay * dy) / len).clamp(0.0, 1.0);
        final x = ax + dx * t, y = ay + dy * t;
        final d = x * x + y * y;
        if (d < least) {
          least = d;
          best = (
            path: i,
            segment: j,
            at: LatLon(
                a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t)
          );
        }
      }
    }
    return best != null && best.at.kmTo(p) <= _reachKm ? best : null;
  }
}
