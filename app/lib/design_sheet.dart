import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'atlas_state.dart';
import 'format.dart';
import 'map_view.dart';

/// 車体に塗る色。null は路線の色。
const _colors = <(String, int?)>[
  ('路線の色', null),
  ('紺', 0x1B2F7A), ('青', 0x1976C8), ('水色', 0x3FB4D8), ('青緑', 0x0E8A80),
  ('緑', 0x2E8B3A), ('黄緑', 0x8DB92E), ('黄', 0xE8B90C), ('オレンジ', 0xE8761A),
  ('赤', 0xC9252D), ('桃', 0xD9588F), ('紫', 0x7A4EA3), ('茶', 0x7B4B2A),
  ('黒', 0x26282C), ('白', 0xF2F2EE),
];

Color designColor(Scenario s, int line) => s.design?.color == null
    ? lineColor(line)
    : Color(0xFF000000 | s.design!.color!);

String _unit(Mode m) =>
    switch (m) { Mode.rail => '両', Mode.bus => '台', Mode.air => '機' };

/// 条件の画面に出す、車両の要約と、つくる画面への入口。
class DesignCard extends StatelessWidget {
  const DesignCard(this.state, {super.key});
  final AtlasState state;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final s = state.now, d = s.design;
    return Km1Field(
      label: '車両',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (d != null) ...[
          DesignPicture(s, state.current),
          const SizedBox(height: Km1Space.sm),
          Text(
              [
                if (s.mode == Mode.rail) '${s.service.carsPerUnit}$nbsp両編成',
                '1 本の定員 ${comma(s.seats)}$nbsp人',
                d.seat.label,
              ].join('・'),
              style: Km1Text.body1.copyWith(color: c.ink)),
          const SizedBox(height: Km1Space.sm),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
              onPressed: () {
                if (d == null) {
                  state.edit(s.withDesign(_first(s)));
                }
                showDesign(context, state);
              },
              child: Text(d == null ? '車両をつくる' : '車両を変える')),
        ),
      ]),
    );
  }

  /// いまの定員にいちばん近い、よくある車両。
  static Design _first(Scenario s) {
    final all = [for (final (_, d) in Design.presets(s.mode)) d];
    if (s.mode == Mode.rail) return all.first;
    return all.reduce((a, b) => (a.capacity(s.mode) - s.seats).abs() <=
            (b.capacity(s.mode) - s.seats).abs()
        ? a
        : b);
  }
}

Future<void> showDesign(BuildContext context, AtlasState state) =>
    showKm1BottomSheet<void>(
      context: context,
      title: '車両をつくる',
      builder: (_) => ListenableBuilder(
          listenable: state, builder: (_, _) => _DesignSheet(state)),
    );

class _DesignSheet extends StatelessWidget {
  const _DesignSheet(this.state);
  final AtlasState state;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final s = state.now, m = s.mode;
    final d = s.design;
    if (d == null) {
      return Text('車両は決めていません。「閉じる」を押すと、条件の画面に戻ります。',
          style: Km1Text.body1.copyWith(color: c.ink));
    }
    final cars = s.service.carsPerUnit;
    void put(Design next) => state.edit(s.withDesign(next));
    final price = Assumptions.vehiclePrice(m) *
        d.priceRate(m) *
        (m == Mode.rail ? cars : m == Mode.air ? s.seats : 1);
    final dwell = (d.extraDwell(m) * 60).round();
    final ease = ((1 - d.ease) * 100).round();
    Widget choice<T>(String label, T value, List<(T, String)> all,
            ValueChanged<T> run) =>
        Padding(
          padding: const EdgeInsets.only(bottom: Km1Space.md),
          child: Km1Field(
            label: label,
            child: Semantics(
              container: true,
              label: label,
              child: Wrap(
                  spacing: Km1Space.sm,
                  runSpacing: Km1Space.xs,
                  children: [
                    for (final (v, text) in all)
                      Km1FilterChip(
                          label: text,
                          selected: v == value,
                          onSelected: (_) => run(v)),
                  ]),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DesignPicture(s, state.current),
      const SizedBox(height: Km1Space.sm),
      Semantics(
        liveRegion: true,
        child: Text(
            [
              if (m == Mode.rail) '1 両 ${d.capacity(m)}$nbsp人',
              '1 本の定員 ${comma(s.seats)}$nbsp人',
              '1 ${m == Mode.rail ? '編成' : _unit(m)} ${yenText(price)}',
              if (m != Mode.air)
                dwell == 0
                    ? '停車時間はふつう'
                    : '1 駅ごとに $dwell 秒${dwell > 0 ? '長く' : '短く'}停車'.replaceAll('-', ''),
              if (ease > 0) '乗っている時間を $ease % 短く感じる',
            ].join('・'),
            style: Km1Text.body1Strong.copyWith(color: c.ink)),
      ),
      const SizedBox(height: Km1Space.xs),
      Text('定員・値段・停車時間・感じ方は目安の仮定です。形と色と動力は、見た目と音だけを変えます。',
          style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
      const SizedBox(height: Km1Space.lg),
      // 航空は、よくある機体と大きさが同じなので、大きさだけを選ぶ
      if (m != Mode.air) choice<Design?>(
          'よくある車両',
          Design.presets(m)
              .map((p) => p.$2)
              .where((p) => p == d.copyWith(color: () => null))
              .firstOrNull,
          [for (final (name, p) in Design.presets(m)) (p, name)],
          (p) => put(p!.copyWith(color: () => d.color))),
      choice<int>(m == Mode.air ? '機体' : '車体', d.size,
          [for (final (i, v) in sizesOf(m).indexed) (i, v.$1)],
          (v) => put(d.copyWith(size: v))),
      if (m == Mode.rail) ...[
        Km1Field(
          label: '両数  $cars$nbsp両',
          child: Slider(
            value: cars.clamp(1, 16).toDouble(),
            min: 1,
            max: 16,
            divisions: 15,
            semanticFormatterCallback: (v) => '${v.round()} 両',
            onChangeStart: (_) => state.checkpoint(),
            onChanged: (v) =>
                state.edit(s.withDesign(d, cars: v.round()), merge: true),
          ),
        ),
        const SizedBox(height: Km1Space.md),
        choice<Nose>('先頭の形', d.nose,
            [for (final v in Nose.values) (v, v.label)],
            (v) => put(d.copyWith(nose: v))),
      ],
      if (m != Mode.air)
        choice<int>('扉（片側）', d.doors, [
          for (var i = 1; i <= Design.maxDoors(m); i++) (i, '$i$nbsp枚')
        ], (v) => put(d.copyWith(doors: v))),
      choice<Seat>('座席', d.seat, [
        for (final v in m == Mode.air
            ? const [Seat.long, Seat.recline]
            : Seat.values)
          (v, m == Mode.air ? (v == Seat.long ? 'ふつうの席' : '広い席') : v.label)
      ], (v) => put(d.copyWith(seat: v))),
      if (m == Mode.rail)
        choice<Power>('動力', d.power,
            [for (final v in Power.values) (v, v.label)],
            (v) => put(d.copyWith(power: v))),
      choice<Livery>('塗り分け', d.paint,
          [for (final v in Livery.values) (v, v.label)],
          (v) => put(d.copyWith(paint: v))),
      Km1Field(
        label: '色',
        child: Wrap(spacing: Km1Space.xs, runSpacing: Km1Space.xs, children: [
          for (final (name, v) in _colors)
            _Swatch(
                name,
                v == null
                    ? lineColor(state.current)
                    : Color(0xFF000000 | v),
                d.color == v,
                () => put(d.copyWith(color: () => v))),
        ]),
      ),
      const SizedBox(height: Km1Space.lg),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
            onPressed: () {
              state.edit(s.withDesign(null));
              Navigator.of(context).pop();
            },
            child: const Text('車両を決めず、定員だけを自分で決める')),
      ),
    ]);
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.name, this.color, this.on, this.onTap);
  final String name;
  final Color color;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    return Tooltip(
      message: name,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: on,
        label: name,
        child: ExcludeSemantics(
          child: InkWell(
            onTap: onTap,
            child: Container(
              width: 44,
              height: 44,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                  border: Border.all(
                      color: on ? c.ink : Colors.transparent, width: 2),
                  borderRadius: BorderRadius.circular(Km1Radius.md)),
              child: DecoratedBox(
                decoration: BoxDecoration(
                    color: color,
                    border: Border.all(color: c.stroke),
                    borderRadius: BorderRadius.circular(Km1Radius.sm)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 車両の横からの絵。先頭の 1 両（1 台・1 機）だけを描く。
class DesignPicture extends StatelessWidget {
  const DesignPicture(this.s, this.line, {super.key});
  final Scenario s;
  final int line;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '車両の絵',
        image: true,
        child: AspectRatio(
          aspectRatio: s.mode == Mode.air ? 3.4 : 4.4,
          child: CustomPaint(
              painter: _Side(s, designColor(s, line), context.km1)),
        ),
      );
}

class _Side extends CustomPainter {
  const _Side(this.s, this.color, this.c);
  final Scenario s;
  final Color color;
  final Km1Colors c;

  static const _steel = Color(0xFFD3D7DB), _glass = Color(0xFF26313B),
      _under = Color(0xFF4A4E53), _roof = Color(0xFFB4BABF);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = c.surfaceSunken);
    final d = s.design!;
    switch (s.mode) {
      case Mode.rail:
        _rail(canvas, size, d);
      case Mode.bus:
        _bus(canvas, size, d);
      case Mode.air:
        _plane(canvas, size, d);
    }
  }

  void _fill(Canvas g, Path p, Color v) => g.drawPath(p, Paint()..color = v);

  /// 塗り分け。[body] の中だけに塗る。[z] は下から上への割合を縦の位置に直す。
  void _dress(Canvas g, Path body, Rect r, Design d) {
    double z(double v) => r.bottom - r.height * v;
    g.save();
    g.clipPath(body);
    final p = Paint()..color = color;
    void stripe(double a, double b) =>
        g.drawRect(Rect.fromLTRB(r.left, z(b), r.right, z(a)), p);
    switch (d.paint) {
      case Livery.band:
        stripe(0.2, 0.31);
        stripe(0.84, 0.89);
      case Livery.lower:
        stripe(0, 0.38);
      case Livery.window:
        stripe(0.38, 0.84);
      case Livery.full:
        stripe(0, 0.92);
    }
    g.restore();
  }

  void _rail(Canvas g, Size size, Design d) {
    final w = size.width, h = size.height;
    final body = Rect.fromLTRB(w * 0.03, h * 0.26, w * 0.965, h * 0.78);
    final lean = switch (d.nose) {
      Nose.flat => 0.008, Nose.slant => 0.05, Nose.round => 0.045,
      Nose.bullet => 0.17,
    } * w;
    final path = Path()..moveTo(body.left, body.bottom);
    path.lineTo(body.left, body.top + 6);
    path.quadraticBezierTo(body.left, body.top, body.left + 6, body.top);
    path.lineTo(body.right - lean - 4, body.top);
    switch (d.nose) {
      case Nose.flat || Nose.slant:
        path
          ..lineTo(body.right, body.top + body.height * 0.62)
          ..lineTo(body.right, body.bottom);
      case Nose.round:
        path.quadraticBezierTo(body.right + 2, body.top + 2, body.right,
            body.bottom);
      case Nose.bullet:
        path.cubicTo(body.right - lean * 0.5, body.top + 2, body.right,
            body.top + body.height * 0.55, body.right, body.bottom);
    }
    path.close();
    _fill(g, path, _steel);
    _dress(g, path, body, d);
    g.save();
    g.clipPath(path);
    g.drawRect(Rect.fromLTRB(body.left, body.top, body.right, body.top + 4),
        Paint()..color = _roof);
    final glass = Paint()..color = _glass;
    final wy = body.top + body.height * 0.2, wh = body.height * 0.36;
    final end = body.right - math.max(lean, w * 0.05) - w * 0.035;
    // 運転席の窓
    final cab = Path()
      ..moveTo(body.right - lean - w * 0.012, wy)
      ..lineTo(body.right + w * 0.02, wy)
      ..lineTo(body.right + w * 0.02, wy + wh)
      ..lineTo(body.right - lean * 0.35 - w * 0.012, wy + wh)
      ..close();
    g.drawPath(cab, glass);
    final room = end - body.left, door = w * 0.058;
    final at = [
      for (var i = 0; i < d.doors; i++)
        body.left + room * (i + 0.5) / d.doors - door / 2
    ];
    var x = body.left + w * 0.014;
    for (var i = 0; i <= at.length; i++) {
      final to = i < at.length ? at[i] - w * 0.01 : end;
      _windows(g, x, to, wy, wh, w * 0.06, glass);
      if (i < at.length) {
        final r = Rect.fromLTWH(at[i], wy - 3, door, body.bottom - wy + 1);
        g.drawRect(r, Paint()..color = _steel);
        g.drawRect(r, Paint()
          ..color = _under
          ..style = PaintingStyle.stroke);
        g.drawLine(r.topCenter, r.bottomCenter, Paint()..color = _under);
        for (final k in [0, 1]) {
          g.drawRect(
              Rect.fromLTWH(at[i] + door * (0.1 + k * 0.5), wy, door * 0.3, wh),
              glass);
        }
        x = at[i] + door + w * 0.01;
      }
    }
    g.restore();
    _wheels(g, [body.left + w * 0.14, end - w * 0.08], body.bottom, h * 0.055, w);
    final line = Paint()
      ..color = c.ink
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    for (final x in [0.3, 0.62]) {
      g.drawRect(Rect.fromLTWH(w * x, body.top - 5, w * 0.1, 5),
          Paint()..color = _roof);
    }
    if (d.power == Power.electric) {
      final px = w * 0.22;
      g.drawPath(
          Path()
            ..moveTo(px, body.top)
            ..lineTo(px + w * 0.03, body.top - h * 0.09)
            ..lineTo(px, body.top - h * 0.17)
            ..moveTo(px - w * 0.015, body.top - h * 0.17)
            ..lineTo(px + w * 0.015, body.top - h * 0.17),
          line);
    } else {
      g.drawRect(Rect.fromLTWH(w * 0.2, body.top - 8, w * 0.02, 8),
          Paint()..color = _under);
    }
    g.drawLine(Offset(0, h * 0.91), Offset(w, h * 0.91),
        Paint()
          ..color = c.strokeStrong
          ..strokeWidth = 2);
  }

  void _windows(Canvas g, double from, double to, double y, double h,
      double wide, Paint glass) {
    final n = ((to - from) / wide).floor();
    if (n < 1) return;
    final step = (to - from) / n;
    for (var i = 0; i < n; i++) {
      g.drawRect(Rect.fromLTWH(from + step * i + 1.5, y, step - 3, h), glass);
    }
  }

  void _wheels(Canvas g, List<double> at, double y, double r, double w) {
    for (final x in at) {
      g.drawRect(Rect.fromLTRB(x - w * 0.07, y, x + w * 0.07, y + r),
          Paint()..color = _under);
      for (final d in [-0.045, 0.045]) {
        g.drawCircle(
            Offset(x + w * d, y + r * 1.25), r, Paint()..color = _glass);
      }
    }
  }

  void _bus(Canvas g, Size size, Design d) {
    final h = size.height, long = [0.72, 0.94, 0.78][d.size] * size.width;
    final left = (size.width - long) / 2, tall = d.size == 2;
    final body =
        Rect.fromLTRB(left, h * (tall ? 0.16 : 0.24), left + long, h * 0.8);
    final path = Path()
      ..addRRect(RRect.fromRectAndCorners(body,
          topLeft: const Radius.circular(6), topRight: const Radius.circular(12)));
    _fill(g, path, const Color(0xFFF1F2F2));
    _dress(g, path, body, d);
    final glass = Paint()..color = _glass;
    final wy = body.top + body.height * 0.14, wh = body.height * 0.42;
    g.save();
    g.clipPath(path);
    final doors = [
      for (var i = 0; i < d.doors; i++)
        body.right - long * (0.13 + i * (d.size == 1 ? 0.3 : 0.38))
    ]..sort();
    var x = body.left + 6;
    for (final v in [...doors, body.right + 20]) {
      _windows(g, x, v - 4, wy, wh, size.width * 0.085, glass);
      if (v < body.right) {
        g.drawRect(Rect.fromLTRB(v, wy, v + long * 0.085, body.bottom - 4),
            glass);
        g.drawLine(Offset(v + long * 0.0425, wy),
            Offset(v + long * 0.0425, body.bottom - 4), Paint()..color = _steel);
      }
      x = v + long * 0.085 + 4;
    }
    if (d.size == 1) {
      final mid = body.left + long * 0.44;
      for (var i = 0; i < 5; i++) {
        g.drawRect(Rect.fromLTWH(mid + i * 5, body.top, 3, body.height),
            Paint()..color = _under);
      }
    }
    g.restore();
    for (final f in d.size == 1 ? [0.1, 0.56, 0.8] : [0.22, 0.78]) {
      final o = Offset(body.left + long * f, body.bottom);
      g.drawCircle(o, h * 0.09, Paint()..color = _glass);
      g.drawCircle(o, h * 0.045, Paint()..color = _roof);
    }
  }

  void _plane(Canvas g, Size size, Design d) {
    final w = size.width, h = size.height;
    final t = [0.15, 0.17, 0.2][d.size] * h; // 胴体の太さの半分
    final l = [0.14, 0.08, 0.04][d.size] * w, r = w - l, y = h * 0.56;
    final body = Path()
      ..moveTo(l, y - t * 0.7)
      ..lineTo(l + w * 0.2, y - t)
      ..lineTo(r - w * 0.12, y - t)
      ..quadraticBezierTo(r, y - t * 0.7, r, y + t * 0.2)
      ..quadraticBezierTo(r - w * 0.03, y + t, r - w * 0.14, y + t)
      ..lineTo(l + w * 0.25, y + t)
      ..close();
    _fill(
        g,
        Path()
          ..moveTo(l - w * 0.01, y - t * 0.7 - h * 0.34)
          ..lineTo(l + w * 0.06, y - t * 0.7 - h * 0.34)
          ..lineTo(l + w * 0.17, y - t * 0.95)
          ..lineTo(l + w * 0.02, y - t * 0.7)
          ..close(),
        color);
    _fill(g, body, const Color(0xFFF1F2F2));
    _dress(g, body, Rect.fromLTRB(l, y - t, r, y + t), d);
    final glass = Paint()..color = _glass;
    for (var x = l + w * 0.2; x < r - w * 0.13; x += w * 0.022) {
      g.drawRect(Rect.fromLTWH(x, y - t * 0.45, w * 0.011, t * 0.4), glass);
    }
    g.drawRect(
        Rect.fromLTWH(r - w * 0.085, y - t * 0.55, w * 0.045, t * 0.42), glass);
    _fill(
        g,
        Path()
          ..moveTo(w * 0.56, y + t * 0.35)
          ..lineTo(w * 0.4, y + t * 1.5)
          ..lineTo(w * 0.35, y + t * 1.5)
          ..lineTo(w * 0.44, y + t * 0.35)
          ..close(),
        _roof);
    final e = Rect.fromLTWH(w * 0.47, y + t * 0.75, w * 0.11, t * 0.75);
    g.drawRRect(RRect.fromRectAndRadius(e, Radius.circular(t * 0.35)),
        Paint()..color = _under);
    if (d.size == 0) {
      g.drawRect(
          Rect.fromLTWH(e.right, e.center.dy - t * 1.1, 2.5, t * 2.2), glass);
    }
  }

  @override
  bool shouldRepaint(_Side old) => true;
}
