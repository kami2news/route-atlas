import 'dart:math' as math;

class LatLon {
  const LatLon(this.lat, this.lon);
  final double lat;
  final double lon;

  /// 大圏距離（km）。
  double kmTo(LatLon other) {
    const r = 6371.0088;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(other.lat - lat);
    final dLon = rad(other.lon - lon);
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat)) * math.cos(rad(other.lat)) *
            math.pow(math.sin(dLon / 2), 2);
    return 2 * r * math.asin(math.min(1.0, math.sqrt(a)));
  }
}
