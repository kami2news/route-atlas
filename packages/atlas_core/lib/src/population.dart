import 'dart:typed_data';

import 'geo.dart';

/// 人口を持つ 1 区画（1 km メッシュの中心点）。
class Cell {
  const Cell(this.center, this.population);
  final LatLon center;
  final double population;
}

/// 全国のメッシュ人口を緯度経度の升目で引けるようにしたもの。
class PopulationGrid {
  PopulationGrid(Iterable<Cell> cells) {
    for (final c in cells) {
      (_buckets[_key(_row(c.center.lat), _col(c.center.lon))] ??= []).add(c);
    }
  }

  /// data/population.bin（メッシュ番号と人口を 4 バイトずつ）から作る。
  factory PopulationGrid.fromBytes(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    return PopulationGrid([
      for (var i = 0; i < bytes.length; i += 8)
        Cell(meshCenter(data.getUint32(i, Endian.little)),
            data.getUint32(i + 4, Endian.little).toDouble()),
    ]);
  }

  static const _size = 0.25; // 度
  final Map<int, List<Cell>> _buckets = {};

  static int _row(double lat) => (lat / _size).floor();
  static int _col(double lon) => (lon / _size).floor();
  static int _key(int row, int col) => row * 10000 + col;

  /// [p] から [km] 以内の区画と距離。
  Iterable<(Cell, double)> within(LatLon p, double km) sync* {
    final dLat = km / 110.0;
    final dLon = km / 85.0; // 日本の緯度では 1 度が 85 km 以上
    for (var r = _row(p.lat - dLat); r <= _row(p.lat + dLat); r++) {
      for (var c = _col(p.lon - dLon); c <= _col(p.lon + dLon); c++) {
        for (final cell in _buckets[_key(r, c)] ?? const <Cell>[]) {
          final d = p.kmTo(cell.center);
          if (d <= km) yield (cell, d);
        }
      }
    }
  }
}

/// 8 桁の基準地域メッシュ（約 1 km）の中心。
LatLon meshCenter(int code) {
  final d = code.toString().padLeft(8, '0').split('').map(int.parse).toList();
  final lat = (d[0] * 10 + d[1]) / 1.5 + d[4] / 12 + d[6] / 120 + 1 / 240;
  final lon = (d[2] * 10 + d[3]) + 100 + d[5] / 8 + d[7] / 80 + 1 / 160;
  return LatLon(lat, lon);
}
