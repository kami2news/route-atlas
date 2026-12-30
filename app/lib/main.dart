// 設計メモ（KM1 AGENTS.md 2.3）
//   主役        = 引いた路線の 1 日の乗車人数（推計）
//   主役の見せ方 = 大きな数字（Km1Figure）
//   次の一歩    = 地図を押して停留所を置く（空のときは「見本か実在の路線を開く」）
//   画面の型    = 地図 ＋ 詳細の列（スマホは上下）
//   まとまり    = 結果・条件・停留所・保存と比較
//   使う部品    = Km1Page・Km1Figure・Km1ListItem・Km1CompareTable・Km1Segmented・Km1Alert。
//                 地図と、運賃の線・区間の棒は KM1 にないので自作
import 'package:atlas_core/atlas_core.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:km1/km1.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:material_ui/material_ui.dart';

import 'atlas_data.dart';
import 'atlas_state.dart';
import 'map_view.dart';
import 'panel.dart';
import 'sheets.dart';

void main() => runApp(MaterialApp(
      title: '路線アトラス',
      debugShowCheckedModeBanner: false,
      theme: Km1Theme.light(),
      darkTheme: Km1Theme.dark(),
      home: const AtlasScreen(),
    ));

class AtlasScreen extends StatefulWidget {
  const AtlasScreen({super.key});

  @override
  State<AtlasScreen> createState() => _AtlasScreenState();
}

class _AtlasScreenState extends State<AtlasScreen> {
  late final Future<AtlasState> _state = _load();
  final _map = MapController();
  final _query = Uri.base.queryParameters;

  Future<AtlasState> _load() async {
    final data = await AtlasData.load();
    final state = AtlasState(data);
    // ?r= 共有リンク、?demo=1 見本
    final shared = _query['r'];
    await state.restore(
        opened: shared != null
            ? Scenario.fromLink(shared)
            : _query['demo'] == '1'
                ? data.samples.first
                : null);
    return state;
  }

  void _fit(AtlasState state) {
    final fit = fitOf(state.now.stops);
    if (fit != null) _map.fitCamera(fit);
  }

  Future<void> _search(AtlasState state) async {
    final s = await showStationSearch(context, state.data);
    if (s != null) _map.move(ll.LatLng(s.at.lat, s.at.lon), 14);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: FutureBuilder<AtlasState>(
            future: _state,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Padding(
                  padding: const EdgeInsets.all(Km1Space.lg),
                  child: Km1Alert(
                    status: Km1AlertStatus.danger,
                    title: 'データを読み込めませんでした。通信を確かめて、開き直してください',
                    body: '${snapshot.error}',
                  ),
                );
              }
              final state = snapshot.data;
              if (state == null) {
                return const Center(child: Text('全国の人口・駅・線路を読み込んでいます'));
              }
              return ListenableBuilder(
                listenable: state,
                builder: (context, _) => _screen(context, state),
              );
            },
          ),
        ),
      );

  Widget _screen(BuildContext context, AtlasState state) =>
      LayoutBuilder(builder: (context, size) {
        final map = Stack(children: [
          AtlasMap(
            state: state,
            controller: _map,
            onStop: (i) => showStop(context, state, i),
          ),
          Positioned(
            top: Km1Space.md,
            left: Km1Space.md,
            child: _MapButtons(
              onSearch: () => _search(state),
              onLayers: () => showLayers(context, state),
              onFit: state.now.stops.isEmpty ? null : () => _fit(state),
            ),
          ),
        ]);
        final panel = AtlasPanel(
          state: state,
          onPicked: () => _fit(state),
          initialTab: PanelTab.values.asNameMap()[_query['tab']] ??
              PanelTab.result,
        );
        return size.maxWidth >= 900
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: map),
                SizedBox(width: 420, child: panel),
              ])
            : Column(children: [
                SizedBox(height: size.maxHeight * 0.45, child: map),
                Expanded(child: panel),
              ]);
      });
}

/// 地図の左上の操作。地図の上なので、面を塗って読めるようにする。
class _MapButtons extends StatelessWidget {
  const _MapButtons(
      {required this.onSearch, required this.onLayers, required this.onFit});
  final VoidCallback onSearch, onLayers;
  final VoidCallback? onFit;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    Widget button(Km1BIconName icon, String label, VoidCallback run) =>
        IconButton(
            tooltip: label,
            onPressed: run,
            icon: Km1BIcon(icon, inherit: true));
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Km1Radius.md),
        side: BorderSide(color: c.strokeStrong),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        button(Km1BIconName.search, '駅の場所へ移動', onSearch),
        button(Km1BIconName.map, '地図に重ねるもの', onLayers),
        if (onFit != null) button(Km1BIconName.expand, '路線の全体を表示', onFit!),
      ]),
    );
  }
}
