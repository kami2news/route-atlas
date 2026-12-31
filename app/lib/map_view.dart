import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:km1/km1.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:material_ui/material_ui.dart';

import 'atlas_data.dart';
import 'atlas_state.dart';

ll.LatLng toMap(LatLon p) => ll.LatLng(p.lat, p.lon);
LatLon fromMap(ll.LatLng p) => LatLon(p.latitude, p.longitude);

/// 停留所がすべて入る表示位置。
CameraFit? fitOf(List<Stop> stops) => stops.isEmpty
    ? null
    : CameraFit.coordinates(
        coordinates: [for (final s in stops) toMap(s.at)],
        padding: const EdgeInsets.all(64),
        maxZoom: 13,
      );

class AtlasMap extends StatefulWidget {
  const AtlasMap({
    super.key,
    required this.state,
    required this.controller,
    required this.onStop,
  });

  final AtlasState state;
  final MapController controller;
  final ValueChanged<int> onStop; // 停留所を押したとき

  @override
  State<AtlasMap> createState() => _AtlasMapState();
}

class _AtlasMapState extends State<AtlasMap> {
  (int, Offset)? _drag; // 動かしている停留所と、画面上の位置
  List<Polyline<Object>>? _tracks;
  Color? _trackColor;

  AtlasState get state => widget.state;

  /// 指で押せる大きさ（24 px）を、いまの縮尺での距離にする。
  double _snapKm(MapCamera camera) {
    final a = camera.screenOffsetToLatLng(Offset.zero);
    final b = camera.screenOffsetToLatLng(const Offset(24, 0));
    return fromMap(a).kmTo(fromMap(b));
  }

  List<Polyline<Object>> _trackLines(Color color) {
    if (_tracks == null || _trackColor != color) {
      _trackColor = color;
      _tracks = [
        for (final t in state.data.tracks)
          Polyline(
              points: t.points,
              color: color,
              strokeWidth: t.bulletTrain ? 3 : 1.5),
      ];
    }
    return _tracks!;
  }

  /// 停留所を動かしている間は、線も一緒に動かす。
  ll.LatLng _pointOf(int i) => _drag?.$1 == i
      ? widget.controller.camera.screenOffsetToLatLng(_drag!.$2)
      : toMap(state.now.stops[i].at);

  /// 区間ごとの、地図に描く点。
  List<List<ll.LatLng>> _sections() {
    final paths = state.pathsOf(state.now);
    return [
      for (final (i, p) in paths.indexed)
        p == null || _drag?.$1 == i || _drag?.$1 == i + 1
            ? [_pointOf(i), _pointOf(i + 1)]
            : [for (final q in p.points) toMap(q)]
    ];
  }

  /// 押した場所から 10 px 以内を通る区間。
  int? _sectionAt(Offset at) {
    final camera = widget.controller.camera;
    int? best;
    var gap = 10.0;
    for (final (i, points) in _sections().indexed) {
      final o = [for (final p in points) camera.latLngToScreenOffset(p)];
      for (var k = 0; k < o.length - 1; k++) {
        final d = o[k + 1] - o[k];
        final len = d.distanceSquared;
        final t = len == 0
            ? 0.0
            : (((at - o[k]).dx * d.dx + (at - o[k]).dy * d.dy) / len)
                .clamp(0.0, 1.0);
        final far = (at - (o[k] + d * t)).distance;
        if (far < gap) {
          gap = far;
          best = i;
        }
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final s = state.now;
    final result = state.result;
    final points = [for (var i = 0; i < s.stops.length; i++) _pointOf(i)];
    final spot = state.spot;
    final top = result == null || result.sectionRiders.isEmpty
        ? 0.0
        : result.sectionRiders.reduce(math.max);
    // 地図は明るい色なので、線と丸はテーマによらず濃い色で描く
    const brand = Color(0xFF10218B);
    const paper = Color(0xFFFFFFFF);

    return FlutterMap(
      mapController: widget.controller,
      options: MapOptions(
        initialCenter: const ll.LatLng(35.68, 139.76),
        initialZoom: 11,
        initialCameraFit: fitOf(s.stops),
        minZoom: 5,
        maxZoom: 17,
        interactionOptions: const InteractionOptions(
            flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        onTap: (_, p) {
          final camera = widget.controller.camera;
          state.press(fromMap(p), _snapKm(camera),
              _sectionAt(camera.latLngToScreenOffset(p)));
        },
      ),
      children: [
        TileLayer(
          urlTemplate:
              'https://cyberjapandata.gsi.go.jp/xyz/pale/{z}/{x}/{y}.png',
          userAgentPackageName: 'route_atlas',
        ),
        if (state.layers.contains(MapLayer.population))
          _MeshLayer(state.data.model.grid, const Color(0xFF038387), 20000),
        if (state.layers.contains(MapLayer.jobs))
          _MeshLayer(state.data.model.rail.jobs, const Color(0xFF8E562E), 60000),
        if (state.layers.contains(MapLayer.tracks) && s.mode != Mode.air)
          PolylineLayer(polylines: _trackLines(const Color(0xFF5C6470))),
        if (state.layers.contains(MapLayer.stations) && s.mode != Mode.air)
          _StationLayer(state.data.stations),
        if (s.mode == Mode.air)
          CircleLayer(circles: [
            for (final a in state.data.model.airports)
              CircleMarker(
                point: toMap(a.at),
                radius: 4 + math.sqrt(a.domestic) / 1000,
                color: paper,
                borderColor: const Color(0xFF5C6470),
                borderStrokeWidth: 2,
              ),
          ]),
        if (state.layers.contains(MapLayer.reach) && s.mode != Mode.air)
          CircleLayer(circles: [
            for (final p in points)
              CircleMarker(
                point: p,
                radius: 1000,
                useRadiusInMeter: true,
                color: brand.withValues(alpha: 0.08),
                borderColor: brand.withValues(alpha: 0.5),
                borderStrokeWidth: 1,
              ),
          ]),
        PolylineLayer(polylines: [
          for (final (i, line) in _sections().indexed)
            Polyline(
              points: line,
              color: brand,
              borderColor: paper,
              borderStrokeWidth: 2,
              // 人が多い区間ほど太くする
              strokeWidth: top <= 0
                  ? 4
                  : 3 + 9 * math.sqrt(result!.sectionRiders[i] / top),
            ),
        ]),
        MarkerLayer(markers: [
          if (spot != null)
            Marker(
              point: toMap(spot.stop.at),
              width: 32,
              height: 32,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: brand, width: 4),
                  ),
                ),
              ),
            ),
          for (final (i, p) in points.indexed)
            Marker(
              point: p,
              width: 44,
              height: 44,
              child: Semantics(
                button: true,
                label: '停留所 ${i + 1} ${s.stops[i].name}',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onStop(i),
                  onPanStart: (_) => setState(() => _drag = (
                        i,
                        widget.controller.camera.latLngToScreenOffset(p)
                      )),
                  onPanUpdate: (d) => setState(
                      () => _drag = (i, (_drag?.$2 ?? Offset.zero) + d.delta)),
                  onPanCancel: () => setState(() => _drag = null),
                  onPanEnd: (_) {
                    final at = _drag;
                    setState(() => _drag = null);
                    if (at == null) return;
                    final camera = widget.controller.camera;
                    state.moveStop(
                        i,
                        fromMap(camera.screenOffsetToLatLng(at.$2)),
                        _snapKm(camera));
                  },
                  child: Center(
                    child: Container(
                      width: 26,
                      height: 26,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: switch (state.placing) {
                          Move(:final index) when index == i => brand,
                          _ => paper,
                        },
                        shape: BoxShape.circle,
                        border: Border.all(color: brand, width: 2),
                      ),
                      child: Text(
                        '${i + 1}',
                        style: Km1Text.caption1.copyWith(
                          color: switch (state.placing) {
                            Move(:final index) when index == i => paper,
                            _ => const Color(0xFF1B1F27),
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
        Align(
          alignment: Alignment.bottomLeft,
          child: ColoredBox(
            color: c.surface.withValues(alpha: 0.85),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: Km1Space.sm, vertical: Km1Space.xxs),
              child: Text('地理院タイル',
                  style: Km1Text.caption1.copyWith(color: c.ink)),
            ),
          ),
        ),
      ],
    );
  }
}

/// 駅。縮尺が小さいときは大きな駅だけを描く。
class _StationLayer extends StatelessWidget {
  const _StationLayer(this.stations);
  final List<Station> stations;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return MobileLayerTransformer(
      child: CustomPaint(
          size: camera.size, painter: _StationPainter(stations, camera)),
    );
  }
}

class _StationPainter extends CustomPainter {
  const _StationPainter(this.stations, this.camera);
  final List<Station> stations;
  final MapCamera camera;

  @override
  void paint(Canvas canvas, Size size) {
    final zoom = camera.zoom;
    if (zoom < 9) return;
    final least = zoom >= 12 ? 0 : zoom >= 11 ? 3000 : zoom >= 10 ? 20000 : 60000;
    final b = camera.visibleBounds;
    final fill = Paint()..color = const Color(0xFFFFFFFF);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFF5C6470);
    final named = <Rect>[];
    for (final s in stations) {
      final at = s.at;
      if (at.lat < b.south || at.lat > b.north ||
          at.lon < b.west || at.lon > b.east) {
        continue;
      }
      final daily = s.daily ?? 0;
      if (daily < least) continue;
      final o = camera.latLngToScreenOffset(toMap(at));
      final r = 2.5 + math.sqrt(daily) / 130 * math.min(1.6, zoom / 10);
      canvas
        ..drawCircle(o, r, fill)
        ..drawCircle(o, r, edge);
      // 13.5 以上は地図そのものに駅名がある
      if (zoom < 12.5 || zoom >= 13.5) continue;
      final text = TextPainter(
        text: TextSpan(
          text: s.name,
          style: Km1Text.caption1.copyWith(
            color: const Color(0xFF1B1F27),
            background: Paint()..color = const Color(0xCCFFFFFF),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final box = Rect.fromLTWH(
          o.dx + r + 3, o.dy - text.height / 2, text.width, text.height);
      if (named.any((n) => n.overlaps(box))) continue;
      named.add(box);
      text.paint(canvas, box.topLeft);
    }
  }

  @override
  bool shouldRepaint(_StationPainter old) => old.camera != camera;
}

/// 1 km ごとの人口。濃いほど多い。
class _MeshLayer extends StatelessWidget {
  const _MeshLayer(this.grid, this.color, this.full);
  final PopulationGrid grid;
  final Color color;
  final double full; // 1 km2 にこの人数でいちばん濃くする

  static const minZoom = 9.0;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    if (camera.zoom < minZoom) return const SizedBox.shrink();
    return MobileLayerTransformer(
      child: CustomPaint(
          size: camera.size, painter: _MeshPainter(grid, color, full, camera)),
    );
  }
}

class _MeshPainter extends CustomPainter {
  const _MeshPainter(this.grid, this.color, this.full, this.camera);
  final PopulationGrid grid;
  final Color color;
  final double full;
  final MapCamera camera;

  @override
  void paint(Canvas canvas, Size size) {
    final b = camera.visibleBounds;
    final center = LatLon((b.south + b.north) / 2, (b.west + b.east) / 2);
    final radius = center.kmTo(LatLon(b.north, b.east)) + 1;
    final paint = Paint();
    for (final (cell, _) in grid.within(center, radius)) {
      final p = cell.center;
      final a = camera.latLngToScreenOffset(
          ll.LatLng(p.lat + 1 / 240, p.lon - 1 / 160));
      final z = camera.latLngToScreenOffset(
          ll.LatLng(p.lat - 1 / 240, p.lon + 1 / 160));
      final share = math.sqrt(math.min(1.0, cell.population / full));
      paint.color = color.withValues(alpha: 0.08 + 0.6 * share);
      canvas.drawRect(Rect.fromPoints(a, z), paint);
    }
  }

  @override
  bool shouldRepaint(_MeshPainter old) =>
      old.camera != camera || old.grid != grid;
}
