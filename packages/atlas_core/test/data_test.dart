import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:atlas_core/atlas_core.dart';
import 'package:test/test.dart';

void main() {
  late PopulationGrid grid;
  late List<dynamic> stations;

  setUpAll(() {
    grid = PopulationGrid.fromBytes(
        File('../../data/population.bin').readAsBytesSync());
    stations = jsonDecode(File('../../data/stations.json').readAsStringSync())
        as List<dynamic>;
  });

  test('メッシュ番号から中心の位置が出る（新宿駅を含む区画）', () {
    final c = meshCenter(53394525);
    expect(c.kmTo(const LatLon(35.6896, 139.7006)), lessThan(1.0));
  });

  test('全国どこでも人口が引ける', () {
    for (final p in const [
      LatLon(43.0687, 141.3508), // 札幌
      LatLon(34.7025, 135.4959), // 大阪
      LatLon(33.5902, 130.4207), // 博多
      LatLon(26.2124, 127.6809), // 那覇
    ]) {
      final sum = grid.within(p, 3).fold(0.0, (x, c) => x + c.$1.population);
      expect(sum, greaterThan(50000));
    }
  });

  test('従業者数は全国の合計が公表値と合う', () {
    final bytes = File('../../data/jobs.bin').readAsBytesSync();
    final data = bytes.buffer.asByteData(bytes.offsetInBytes);
    var sum = 0;
    for (var i = 4; i < bytes.length; i += 8) {
      sum += data.getUint32(i, Endian.little);
    }
    expect(sum, 62427908);
  });

  test('駅データは全国分ある', () {
    expect(stations.length, greaterThan(9000));
  });
}
