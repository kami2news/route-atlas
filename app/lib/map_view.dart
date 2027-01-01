import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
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
    required this.onBend,
  });

  final AtlasState state;
  final MapController controller;
  final ValueChanged<int> onStop; // 停留所を押したとき
  final void Function(int section, int index) onBend; // 曲がり角を押したとき

  @override
  State<AtlasMap> createState() => _AtlasMapState();
}

class _AtlasMapState extends State<AtlasMap> {
  (int, Offset)? _drag; // 動かしている停留所と、画面上の位置
  _BendDrag? _bend; // 動かしている曲がり角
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
        p == null ||
                state.now.stops[i].via.isNotEmpty ||
                _bend?.handle.section == i ||
                _drag?.$1 == i ||
                _drag?.$1 == i + 1
            ? [_pointOf(i), ..._viaOf(i), _pointOf(i + 1)]
            : [for (final q in p.points) toMap(q)]
    ];
  }

  /// 動かしている途中の位置を反映した曲がり角。
  List<ll.LatLng> _viaOf(int i) {
    final via = [for (final p in state.now.stops[i].via) toMap(p)];
    final b = _bend;
    if (b != null && b.handle.section == i) {
      final at = widget.controller.camera.screenOffsetToLatLng(b.at);
      b.handle.isNew
          ? via.insert(b.handle.index, at)
          : via[b.handle.index] = at;
    }
    return via;
  }

  void _dropBend() {
    final b = _bend;
    setState(() => _bend = null);
    if (b == null) return;
    final at = fromMap(widget.controller.camera.screenOffsetToLatLng(b.at));
    b.handle.isNew
        ? state.addBend(b.handle.section, at, slot: b.handle.index)
        : state.moveBend(b.handle.section, b.handle.index, at);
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

  /// 番号を出す停留所。両端と、前に番号を出した所から 28 px 以上離れた所。
  Set<int> _numbered(MapCamera camera, List<ll.LatLng> points) {
    if (points.isEmpty) return const {};
    final o = [for (final p in points) camera.latLngToScreenOffset(p)];
    const room = 28.0;
    final last = o.length - 1;
    final shown = {0, last};
    var before = o.first;
    for (var i = 1; i < last; i++) {
      final chosen = switch (state.placing) {
        Move(:final index) => index == i,
        _ => false,
      };
      if (chosen ||
          ((o[i] - before).distance >= room &&
              (o[i] - o[last]).distance >= room)) {
        shown.add(i);
        before = o[i];
      }
    }
    return shown;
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
            ..._lineOf(line, s.service.structureOf(i),
                // 人が多い区間ほど太くする
                top <= 0
                    ? 4
                    : 3 + 9 * math.sqrt(result!.sectionRiders[i] / top)),
        ]),
        if (s.mode != Mode.air && s.stops.length > 1)
          _BendLayer(
            state: state,
            drag: _bend,
            onTap: (h, at) => h.isNew
                ? state.press(
                    fromMap(at), _snapKm(widget.controller.camera), h.section)
                : widget.onBend(h.section, h.index),
            // 描き直す前に何度も届くことがあるので、いつも最新の位置に足す
            onDrag: (h, home, delta) => setState(() => _bend = _BendDrag(
                h, (_bend?.handle == h ? _bend!.at : home) + delta)),
            onDrop: _dropBend,
            onCancel: () => setState(() => _bend = null),
          ),
        Builder(builder: (context) {
          final numbered = _numbered(MapCamera.of(context), points);
          return MarkerLayer(markers: [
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
          // 小さな丸を先に描き、番号が隠れないようにする
          for (final (i, p) in [
            for (final e in points.indexed)
              if (!numbered.contains(e.$1)) e,
            for (final e in points.indexed)
              if (numbered.contains(e.$1)) e,
          ])
            Marker(
              key: ValueKey(i),
              point: p,
              width: 44,
              height: 44,
              child: Semantics(
                button: true,
                label: '停留所 ${i + 1} ${s.stops[i].name}',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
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
                    // 混み合う所は、番号が重なって読めないので小さな丸にする
                    child: !numbered.contains(i) ? const _Dot() : Container(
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
          ]);
        }),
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

/// 番号を出さない停留所。
class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: const Color(0xFFFFFFFF),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF10218B), width: 2),
        ),
      );
}

/// 路線の 1 区間。地下は破線、既存線は細い線にして、色に頼らず見分けられるようにする。
List<Polyline<Object>> _lineOf(
    List<ll.LatLng> points, Structure structure, double width) {
  const brand = Color(0xFF10218B), paper = Color(0xFFFFFFFF);
  Polyline<Object> line(Color color, double width,
          {double border = 0,
          StrokePattern pattern = const StrokePattern.solid()}) =>
      Polyline(
          points: points,
          color: color,
          borderColor: paper,
          borderStrokeWidth: border,
          strokeWidth: width,
          // 破線の端を丸めると、太い線で切れ目が埋まる
          strokeCap: pattern == const StrokePattern.solid()
              ? StrokeCap.round
              : StrokeCap.butt,
          pattern: pattern);
  return switch (structure) {
    Structure.tunnel => [
        line(const Color(0xFFB8BFE4), width, border: 2),
        line(brand, width, pattern: StrokePattern.dashed(segments: const [16, 8])),
      ],
    Structure.existing => [
        line(brand, width, border: 2),
        line(paper, math.max(1, width * 0.4)),
      ],
    _ => [line(brand, width, border: 2)],
  };
}

/// 区間の途中の印。[isNew] は、動かすと曲がり角になる場所（まだ曲がり角ではない）。
class BendHandle {
  const BendHandle(this.section, this.index, this.isNew);
  final int section, index;
  final bool isNew;

  @override
  bool operator ==(Object other) =>
      other is BendHandle &&
      other.section == section &&
      other.index == index &&
      other.isNew == isNew;
  @override
  int get hashCode => Object.hash(section, index, isNew);
}

class _BendDrag {
  const _BendDrag(this.handle, this.at);
  final BendHandle handle;
  final Offset at; // 画面上の位置
}

/// 曲がり角の四角。「引く」のときは、辺の真ん中にも、動かすと曲がる小さな四角を出す。
class _BendLayer extends StatelessWidget {
  const _BendLayer({
    required this.state,
    required this.drag,
    required this.onTap,
    required this.onDrag,
    required this.onDrop,
    required this.onCancel,
  });
  final AtlasState state;
  final _BendDrag? drag;
  final void Function(BendHandle, ll.LatLng) onTap;
  final void Function(BendHandle, Offset home, Offset delta) onDrag;
  final VoidCallback onDrop, onCancel;

  static const _room = 90.0; // 辺が画面上でこれより短ければ、真ん中の印は出さない

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final view = (Offset.zero & camera.size).inflate(40);
    final handles = <(BendHandle, ll.LatLng)>[];
    final stops = state.now.stops;
    for (final (i, path) in state.pathsOf(state.now).indexed) {
      final via = stops[i].via;
      for (final (k, p) in via.indexed) {
        handles.add((BendHandle(i, k, false), toMap(p)));
      }
      if (!state.drawing || via.length >= Scenario.maxVia) continue;
      // 今ある線路に沿う区間は、道すじの真ん中に 1 つだけ出す
      final line = via.isEmpty && path != null
          ? null
          : [stops[i].at, ...via, stops[i + 1].at];
      if (line == null) {
        final ends = camera.latLngToScreenOffset(toMap(stops[i].at)) -
            camera.latLngToScreenOffset(toMap(stops[i + 1].at));
        if (ends.distance > _room) {
          handles.add((
            BendHandle(i, 0, true),
            toMap(path!.points[path.points.length ~/ 2])
          ));
        }
        continue;
      }
      for (var k = 0; k < line.length - 1; k++) {
        final a = camera.latLngToScreenOffset(toMap(line[k]));
        final b = camera.latLngToScreenOffset(toMap(line[k + 1]));
        if ((a - b).distance > _room) {
          handles.add((
            BendHandle(i, k, true),
            camera.screenOffsetToLatLng((a + b) / 2)
          ));
        }
      }
    }
    return MarkerLayer(markers: [
      for (final (h, home) in handles)
        if (drag?.handle == h ||
            view.contains(camera.latLngToScreenOffset(home)))
          _marker(camera, h, home),
    ]);
  }

  Marker _marker(MapCamera camera, BendHandle h, ll.LatLng home) {
    const brand = Color(0xFF10218B), paper = Color(0xFFFFFFFF);
    final moving = drag?.handle == h;
    final size = h.isNew && !moving ? 12.0 : 16.0;
    final box = h.isNew && !moving ? 36.0 : 44.0;
    final handle = GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onTap: () => onTap(h, home),
      onPanStart: (_) =>
          onDrag(h, camera.latLngToScreenOffset(home), Offset.zero),
      onPanUpdate: (d) =>
          onDrag(h, camera.latLngToScreenOffset(home), d.delta),
      onPanCancel: onCancel,
      onPanEnd: (_) => onDrop(),
      child: Center(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: paper,
            border: Border.all(color: brand, width: 2),
          ),
        ),
      ),
    );
    return Marker(
      key: ValueKey(h),
      point: moving ? camera.screenOffsetToLatLng(drag!.at) : home,
      width: box,
      height: box,
      child: h.isNew
          // 同じことが「見る」で線を押してもできるので、読み上げには出さない
          ? ExcludeSemantics(child: handle)
          : Semantics(
              button: true,
              label: '${state.now.stops[h.section].name} の先の曲がり角 ${h.index + 1}',
              child: handle),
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
