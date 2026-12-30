// 設計メモ（KM1 AGENTS.md 2.3）
//   主役        = 引いた路線の 1 日の乗車人数（推計）
//   主役の見せ方 = 大きな数字（Km1Figure）
//   次の一歩    = 地図を押して停留所を置く
//   画面の型    = 地図 ＋ 設定と結果の列
//   まとまり    = 路線の条件・結果・停留所ごと
import 'dart:convert';

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:km1/km1.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

void main() => runApp(MaterialApp(
      title: '路線アトラス',
      debugShowCheckedModeBanner: false,
      theme: Km1Theme.light(),
      darkTheme: Km1Theme.dark(),
      home: const AtlasScreen(),
    ));

/// 交通機関ごとの初期値と、つまみの範囲。
class Preset {
  const Preset(this.label, this.speed, this.fare, this.fareMax, this.trips,
      this.tripsMax, this.seats);
  final String label;
  final double speed, fare, fareMax;
  final int trips, tripsMax, seats;
}

const presets = {
  Mode.rail: Preset('鉄道', 35, 250, 2000, 150, 400, 1200),
  Mode.bus: Preset('バス', 15, 230, 1000, 60, 200, 70),
  Mode.air: Preset('航空', 600, 15000, 60000, 5, 40, 180),
};

/// `?demo=1` で開いたときと「見本を表示」で置く路線（大阪市内の東西）。
const demoStops = [
  LatLon(34.7025, 135.4959),
  LatLon(34.6937, 135.5023),
  LatLon(34.6766, 135.5015),
  LatLon(34.6660, 135.5011),
  LatLon(34.6459, 135.5133),
];

class Data {
  Data(this.grid, this.rail);
  final PopulationGrid grid;
  final RailDemand rail;

  static Future<Data> load() async {
    final population = await rootBundle.load('assets/population.bin');
    Future<Map<String, dynamic>> json(String name) async =>
        jsonDecode(await rootBundle.loadString('assets/$name'))
            as Map<String, dynamic>;
    return Data(
      PopulationGrid.fromBytes(population.buffer.asUint8List(
          population.offsetInBytes, population.lengthInBytes)),
      RailDemand(await json('model.json'), await json('rail.json')),
    );
  }
}

class AtlasScreen extends StatefulWidget {
  const AtlasScreen({super.key});

  @override
  State<AtlasScreen> createState() => _AtlasScreenState();
}

class _AtlasScreenState extends State<AtlasScreen> {
  final _data = Data.load();
  final _map = MapController();
  final _stops = <LatLon>[];
  var _mode = Mode.rail;
  late double _speed, _fare;
  late int _trips, _seats;
  var _demo = false;

  @override
  void initState() {
    super.initState();
    _reset(Mode.rail);
    _demo = Uri.base.queryParameters['demo'] == '1';
    if (_demo) _stops.addAll(demoStops);
  }

  void _reset(Mode mode) {
    final p = presets[mode]!;
    _mode = mode;
    _speed = p.speed;
    _fare = p.fare;
    _trips = p.trips;
    _seats = p.seats;
  }

  Result? _result(Data data) {
    if (_stops.length < 2) return null;
    return simulate(
      data.grid,
      Service(
        mode: _mode,
        stops: [for (final (i, p) in _stops.indexed) Stop('${i + 1}', p)],
        tripsPerDay: _trips,
        seats: _seats,
        fareYen: _fare,
        speedKmh: _speed,
      ),
      rail: data.rail,
    );
  }

  void _showDemo() {
    setState(() {
      _reset(Mode.rail);
      _stops
        ..clear()
        ..addAll(demoStops);
    });
    _map.move(const ll.LatLng(34.675, 135.505), 12);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: FutureBuilder<Data>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(child: Text('データを読み込めませんでした。${snapshot.error}'));
            }
            final data = snapshot.data;
            if (data == null) {
              return const Center(child: Text('全国の人口と駅のデータを読み込んでいます'));
            }
            return LayoutBuilder(builder: (context, size) {
              final panel = _panel(context, _result(data));
              return size.maxWidth >= 900
                  ? Row(children: [
                      Expanded(child: _mapView(context)),
                      SizedBox(width: 400, child: panel),
                    ])
                  : Column(children: [
                      SizedBox(
                          height: size.maxHeight * 0.5,
                          child: _mapView(context)),
                      Expanded(child: panel),
                    ]);
            });
          },
        ),
      ),
    );
  }

  Widget _mapView(BuildContext context) {
    final c = context.km1;
    final points = [for (final s in _stops) ll.LatLng(s.lat, s.lon)];
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: _demo
            ? const ll.LatLng(34.675, 135.505)
            : const ll.LatLng(35.68, 139.76),
        initialZoom: _demo ? 12 : 11,
        minZoom: 5,
        maxZoom: 17,
        onTap: (_, p) =>
            setState(() => _stops.add(LatLon(p.latitude, p.longitude))),
      ),
      children: [
        TileLayer(
          urlTemplate:
              'https://cyberjapandata.gsi.go.jp/xyz/pale/{z}/{x}/{y}.png',
          userAgentPackageName: 'route_atlas',
        ),
        PolylineLayer(polylines: [
          if (points.length > 1)
            Polyline(points: points, color: c.brandStroke, strokeWidth: 4),
        ]),
        MarkerLayer(markers: [
          for (final (i, p) in points.indexed)
            Marker(
              point: p,
              width: 28,
              height: 28,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.brandStroke, width: 2),
                ),
                child: Center(
                    child: Text('${i + 1}',
                        style: Km1Text.caption1.copyWith(color: c.ink))),
              ),
            ),
        ]),
        const SimpleAttributionWidget(source: Text('地理院タイル')),
      ],
    );
  }

  Widget _slider(String label, String text, double value, double min,
      double max, double step, ValueChanged<double> onChanged) {
    return Km1Field(
      label: '$label  $text',
      child: Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        divisions: ((max - min) / step).round(),
        onChanged: (v) => setState(() => onChanged(v)),
      ),
    );
  }

  Widget _panel(BuildContext context, Result? r) {
    final p = presets[_mode]!;
    return Km1Page(
      title: '路線アトラス',
      subtitle: _stops.isEmpty ? '地図を押して停留所を置きます' : '停留所 ${_stops.length} か所',
      children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (r == null)
          const Text('停留所を 2 か所以上置くと、推計が出ます。')
        else
          Km1Figure(
            label: '1 日の乗車（推計）',
            value: _comma(r.riders),
            unit: '人',
            caption: r.calibrated
                ? '未学習の路線での誤差は中央値 1.64 倍'
                : '実績と照合していない仮の式',
          ),
        const SizedBox(height: Km1Space.md),
        Wrap(spacing: Km1Space.sm, runSpacing: Km1Space.sm, children: [
          OutlinedButton(
            onPressed: _stops.isEmpty
                ? null
                : () => setState(() => _stops.removeLast()),
            child: const Text('1 つ戻す'),
          ),
          OutlinedButton(
            onPressed:
                _stops.isEmpty ? null : () => setState(() => _stops.clear()),
            child: const Text('すべて消す'),
          ),
          TextButton(onPressed: _showDemo, child: const Text('見本を表示')),
        ]),
        const SizedBox(height: Km1Space.lg),
        Align(
          alignment: Alignment.centerLeft,
          child: IntrinsicWidth(
            child: Km1Segmented<Mode>(
              label: '交通機関',
              value: _mode,
              options: [
                for (final e in presets.entries)
                  Km1SegmentOption(e.key, e.value.label),
              ],
              onChanged: (m) => setState(() => _reset(m)),
            ),
          ),
        ),
        const SizedBox(height: Km1Space.md),
        _slider('運賃', '${_comma(_fare)} 円', _fare, 0, p.fareMax,
            p.fareMax / 200, (v) => _fare = v),
        _slider('便数（片道・1 日）', '$_trips 本', _trips.toDouble(), 1,
            p.tripsMax.toDouble(), 1, (v) => _trips = v.round()),
        _slider('定員（1 本）', '${_comma(_seats.toDouble())} 人', _seats.toDouble(),
            10, _mode == Mode.rail ? 3000 : _mode == Mode.air ? 500 : 200, 10,
            (v) => _seats = v.round()),
        _slider('平均の速さ', '${_speed.round()} km/h', _speed, 8,
            _mode == Mode.air ? 900 : 120, 1, (v) => _speed = v),
        if (r != null) ..._results(r),
        ]),
      ],
    );
  }

  List<Widget> _results(Result r) => [
        const SizedBox(height: Km1Space.xxl),
        Wrap(spacing: Km1Space.xxl, runSpacing: Km1Space.lg, children: [
          Km1Figure(label: '路線の長さ', value: r.lengthKm.toStringAsFixed(1), unit: 'km'),
          Km1Figure(label: '必要な車両', value: '${r.vehicles}', unit: _mode == Mode.air ? '機' : '編成・台'),
          Km1Figure(label: '混雑する区間の乗車率', value: _comma(r.peakLoad * 100), unit: '%'),
          Km1Figure(label: '運賃収入（1 日）', value: _comma(r.revenueYen / 10000), unit: '万円'),
          Km1Figure(label: '運行費（1 日）', value: _comma(r.operatingCostYen / 10000), unit: '万円'),
        ]),
        const SizedBox(height: Km1Space.lg),
        const Km1Alert(
          status: Km1AlertStatus.warning,
          title: '目安として使ってください',
          body: '運行費の単価は仮置きで、建設費は含みません。'
              '運賃・便数・速さを変えたときの増減も実績で確かめていません。',
        ),
        const SizedBox(height: Km1Space.xxxl),
        const Text('停留所ごとの乗り降り（1 日）', style: Km1Text.subtitle2),
        const Divider(),
        for (final (i, use) in r.stopUse.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Km1Space.xs),
            child: Row(children: [
              Expanded(child: Text('停留所 ${i + 1}')),
              Text('${_comma(use)} 人'),
            ]),
          ),
        const SizedBox(height: Km1Space.xxl),
        const Text(
          '出典：総務省統計局「令和2年国勢調査」、国土交通省「国土数値情報」を加工して作成',
          style: Km1Text.caption1,
        ),
      ];
}

String _comma(double v) => v.round().toString().replaceAllMapped(
    RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');
