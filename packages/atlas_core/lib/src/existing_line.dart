import 'geo.dart';
import 'model.dart';

/// 実在の路線の駅の並びと実績（data/existing.json の 1 件）。
class ExistingLine {
  ExistingLine(this.name, this.stops, this.daily)
      : lengthKm = _length(stops);

  factory ExistingLine.fromJson(List<dynamic> j) {
    final stops = (j[1] as List).cast<List<dynamic>>();
    return ExistingLine(
      j[0] as String,
      [
        for (final s in stops)
          Stop(s[0] as String,
              LatLon((s[1] as num).toDouble(), (s[2] as num).toDouble()))
      ],
      [for (final s in stops) (s[3] as num?)?.toDouble()],
    );
  }

  final String name; // 「事業者 路線」
  final List<Stop> stops;
  final List<double?> daily; // 乗降人数（人 / 日）。値がない駅は null
  final double lengthKm;

  int get known => daily.nonNulls.length;

  /// 1 日の乗車の目安。乗降の合計の半分。
  double get riders => daily.nonNulls.fold(0.0, (a, b) => a + b) / 2;

  /// 9 割以上の駅に実績があり、ほかの路線と比べられるか。
  bool get comparable => known >= stops.length * 0.9;

  static double _length(List<Stop> stops) {
    var sum = 0.0;
    for (var i = 0; i < stops.length - 1; i++) {
      sum += stops[i].at.kmTo(stops[i + 1].at);
    }
    return sum;
  }
}

/// 乗車人数が近い実在の路線。長さが半分から 2 倍のものを優先する。
List<ExistingLine> similarLines(
    List<ExistingLine> lines, double riders, double lengthKm,
    {int count = 3, String? exclude}) {
  if (riders <= 0) return const [];
  double gap(ExistingLine l) =>
      (l.riders > riders ? l.riders / riders : riders / l.riders);
  final pool = [
    for (final l in lines)
      if (l.comparable && l.riders > 0 && l.name != exclude) l
  ];
  final near = [
    for (final l in pool)
      if (l.lengthKm >= lengthKm / 2 && l.lengthKm <= lengthKm * 2) l
  ];
  final use = near.length >= count ? near : pool;
  use.sort((a, b) => gap(a).compareTo(gap(b)));
  return use.take(count).toList();
}
