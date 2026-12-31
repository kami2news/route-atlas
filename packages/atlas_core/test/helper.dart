import 'dart:convert';
import 'dart:io';

import 'package:atlas_core/atlas_core.dart';

dynamic read(String name) =>
    jsonDecode(File('../../data/$name').readAsStringSync());

/// 実データの推計。[grid] を渡すと人口だけを差し替える。
DemandModel load({PopulationGrid? grid}) => DemandModel.fromJson(
      grid: grid ??
          PopulationGrid.fromBytes(
              File('../../data/population.bin').readAsBytesSync()),
      jobs: PopulationGrid.fromBytes(
          File('../../data/jobs.bin').readAsBytesSync()),
      model: read('model.json') as Map<String, dynamic>,
      rail: read('rail.json') as Map<String, dynamic>,
      busAir: read('bus_air.json') as Map<String, dynamic>,
      airports: read('airports.json') as List,
    );

/// [center] の周りに約 1 km 間隔で人口を並べた試験用の町。
List<Cell> town(LatLon center, {int half = 3, double pop = 5000}) => [
      for (var y = -half; y <= half; y++)
        for (var x = -half; x <= half; x++)
          Cell(LatLon(center.lat + y * 0.009, center.lon + x * 0.011), pop),
    ];

const a = LatLon(34.70, 135.50);
const b = LatLon(34.70, 135.58);
