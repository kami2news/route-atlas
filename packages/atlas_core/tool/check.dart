/// 実在の路線で推計と実績を並べて見る（合否は判定しない）。
/// この路線は学習にも含まれるので、精度の指標は model.json の validation を見る。
/// packages/atlas_core で `dart run tool/check.dart` を実行する。
library;

import 'dart:convert';
import 'dart:io';

import 'package:atlas_core/atlas_core.dart';

/// 横浜市営地下鉄グリーンライン。値は S12 の 2024 年度乗降客数（人／日）。
/// センター南・北は他線と合算のため比較から除く（null）。
const green = <(String, int?)>[
  ('中山', 14209),
  ('川和町', 4881),
  ('都筑ふれあいの丘', 10354),
  ('センター南', null),
  ('センター北', null),
  ('北山田', 12750),
  ('東山田', 5193),
  ('高田', 8132),
  ('日吉本町', 8297),
  ('日吉', 37876),
];

void main() {
  final grid = PopulationGrid.fromBytes(
      File('../../data/population.bin').readAsBytesSync());
  final all =
      (jsonDecode(File('../../data/stations.json').readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();
  final stops = [
    for (final (name, _) in green)
      () {
        final s = all.firstWhere((s) =>
            s['name'] == name &&
            (s['lines'] as List).any((l) => '$l'.startsWith('横浜市')));
        return Stop(name, LatLon(s['lat'] as double, s['lon'] as double));
      }()
  ];
  dynamic read(String name) =>
      jsonDecode(File('../../data/$name').readAsStringSync());
  final model = DemandModel.fromJson(
      grid: grid,
      jobs: PopulationGrid.fromBytes(
          File('../../data/jobs.bin').readAsBytesSync()),
      model: read('model.json') as Map<String, dynamic>,
      rail: read('rail.json') as Map<String, dynamic>,
      busAir: read('bus_air.json') as Map<String, dynamic>,
      airports: read('airports.json') as List);
  final r = simulate(
      model,
      Service(
          mode: Mode.rail,
          stops: stops,
          tripsPerDay: 150,
          seats: 380,
          fareYen: 280,
          speedKmh: 35));

  var estimated = 0.0, observed = 0;
  for (var i = 0; i < green.length; i++) {
    final o = green[i].$2;
    stdout.writeln('${green[i].$1}: 推計 ${r.stopUse[i].round()} / 実績 ${o ?? '-'}');
    if (o != null) {
      estimated += r.stopUse[i];
      observed += o;
    }
  }
  stdout.writeln('8 駅合計: 推計 ${estimated.round()} / 実績 $observed '
      '（${(estimated / observed * 100).round()} %）');
  stdout.writeln('路線の乗車 ${r.riders.round()} 人/日、'
      '収入 ${r.revenueYen.round()} 円、運行費 ${r.operatingCostYen.round()} 円');
}
