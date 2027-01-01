import 'dart:convert';
import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart' as ll;

class Station {
  const Station(this.name, this.at, this.daily, this.lines);
  final String name;
  final LatLon at;
  final double? daily; // 2024 年度の乗降客数（人 / 日）
  final List<String> lines;
}

/// 地図に描く今の路線の形。1 本の路線が複数の線に分かれることがある。
class TrackShape {
  const TrackShape(this.name, this.bulletTrain, this.points);
  final String name;
  final bool bulletTrain;
  final List<ll.LatLng> points;
}

/// アプリが読む全国のデータ。
class AtlasData {
  AtlasData._(this.model, this.stations, this.tracks, this.existing,
      this.samples, this.sampleCompany);

  final DemandModel model;
  final List<Station> stations;
  final List<TrackShape> tracks;
  final List<ExistingLine> existing;
  final List<Scenario> samples;
  final Company sampleCompany;

  late final router = TrackRouter(() {
    final shapes = <String, List<List<LatLon>>>{};
    for (final t in tracks) {
      (shapes[t.name] ??= []).add(
          [for (final p in t.points) LatLon(p.latitude, p.longitude)]);
    }
    return shapes;
  }());

  /// [km] 以内の駅のうち、いちばん近いもの。同じ場所なら利用者の多いほう。
  Station? stationNear(LatLon at, double km) {
    Station? best;
    var gap = km;
    for (final s in stations) {
      if ((s.at.lat - at.lat).abs() > km / 100) continue;
      final d = s.at.kmTo(at);
      if (d < gap ||
          (best != null &&
              d < gap + 0.05 &&
              (s.daily ?? 0) > (best.daily ?? 0))) {
        best = s;
        gap = math.min(gap, d);
      }
    }
    return best;
  }

  /// [at] の近くを通る路線の名前。
  Set<String> linesAt(LatLon at) => {
        for (final s in stations)
          if ((s.at.lat - at.lat).abs() < 0.006 && s.at.kmTo(at) < 0.5)
            ...s.lines,
      };

  static Future<AtlasData> load() async {
    Future<dynamic> json(String name) async =>
        jsonDecode(await rootBundle.loadString('assets/$name'));
    Future<PopulationGrid> mesh(String name) async {
      final b = await rootBundle.load('assets/$name');
      return PopulationGrid.fromBytes(
          b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
    }
    final (people, jobs) =
        await (mesh('population.bin'), mesh('jobs.bin')).wait;
    final parts = await Future.wait([
      json('model.json'), json('rail.json'), json('bus_air.json'),
      json('airports.json'), json('stations.json'), json('lines.json'),
      json('existing.json'), json('samples.json'),
      json('company.json'),
    ]);
    return AtlasData._(
      DemandModel.fromJson(
        grid: people,
        jobs: jobs,
        model: parts[0] as Map<String, dynamic>,
        rail: parts[1] as Map<String, dynamic>,
        busAir: parts[2] as Map<String, dynamic>,
        airports: parts[3] as List,
      ),
      [
        for (final s in (parts[4] as List).cast<Map<String, dynamic>>())
          Station(
            s['name'] as String,
            LatLon((s['lat'] as num).toDouble(), (s['lon'] as num).toDouble()),
            (s['daily'] as num?)?.toDouble(),
            (s['lines'] as List).cast<String>(),
          ),
      ],
      [
        for (final l in (parts[5] as List).cast<List<dynamic>>())
          for (final path in l[2] as List)
            TrackShape(l[0] as String, l[1] == 1, _path(path as List)),
      ],
      [
        for (final l in (parts[6] as List).cast<List<dynamic>>())
          ExistingLine.fromJson(l),
      ],
      [
        for (final s in (parts[7] as List).cast<Map<String, dynamic>>())
          Scenario.fromJson(s),
      ],
      Company.fromJson(parts[8] as Map<String, dynamic>),
    );
  }

  /// 前の点からの差で書かれた座標（1 = 0.00001 度）を戻す。
  static List<ll.LatLng> _path(List<dynamic> flat) {
    var lat = 0, lon = 0;
    return [
      for (var i = 0; i < flat.length; i += 2)
        ll.LatLng((lat += flat[i] as int) / 1e5,
            (lon += flat[i + 1] as int) / 1e5),
    ];
  }
}
