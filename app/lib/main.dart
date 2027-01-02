// 設計メモ（KM1 AGENTS.md 2.3）
//   主役        = 引いた路線の 1 日の乗車人数（推計）。会社の画面では全路線の合計
//   主役の見せ方 = 大きな数字（Km1Figure）
//   次の一歩    = 地図を押して停留所を置く（空のときは「見本か実在の路線を開く」）
//   画面の型    = 地図 ＋ 詳細の列（スマホは上下）
//   まとまり    = 結果・条件・停留所・保存と比較
//   固定するもの = 人数・収支・建設費（条件を変えながら見えるように）
//   使う部品    = Km1Figure・Km1ListItem・Km1CompareTable・Km1Segmented・Km1Alert。
//                 地図と、運賃の線・区間の棒は KM1 にないので自作
import 'package:atlas_core/atlas_core.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter/services.dart';
import 'package:km1/km1.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:material_ui/material_ui.dart';

import 'atlas_data.dart';
import 'atlas_state.dart';
import 'clock_bar.dart';
import 'format.dart';
import 'map_view.dart';
import 'panel.dart';
import 'scene.dart';
import 'sheets.dart';

void main() => runApp(MaterialApp(
      title: '路線アトラス',
      debugShowCheckedModeBanner: false,
      theme: _readable(Km1Theme.light()),
      darkTheme: _readable(Km1Theme.dark()),
      home: const AtlasScreen(),
    ));

/// KM1 v1.7.0 では、キー操作で選んだタブや行の面が黒く塗られて字が読めない。
/// 直るまでは、薄い色にする。
ThemeData _readable(ThemeData theme) => theme.copyWith(
    focusColor: theme.extension<Km1Colors>()!.brandStroke.withValues(alpha: 0.24));

class AtlasScreen extends StatefulWidget {
  const AtlasScreen({super.key});

  @override
  State<AtlasScreen> createState() => _AtlasScreenState();
}

class _AtlasScreenState extends State<AtlasScreen> {
  late final Future<AtlasState> _state = _load();
  final _controller = MapController();
  final _query = Uri.base.queryParameters;

  Future<AtlasState> _load() async {
    final data = await AtlasData.load();
    final state = AtlasState(data);
    // ?r= 共有リンク、?demo=1 見本の路線、?company=1 見本の会社
    final shared = _query['r'];
    await state.restore(
        company: _query['company'] == '1' ? data.sampleCompany : null,
        opened: shared != null
            ? Scenario.fromLink(shared)
            : _query['demo'] == '1'
                ? data.samples.first
                : null);
    return state;
  }

  void _fit(AtlasState state) {
    final fit = fitOf(state.atCompany
        ? companyStops(state.company)
        : state.now.stops);
    if (fit != null) _controller.fitCamera(fit);
  }

  Future<void> _search(AtlasState state) async {
    final hit = await showStationSearch(context, state);
    if (hit == null) return;
    final (s, add) = hit;
    _controller.move(ll.LatLng(s.at.lat, s.at.lon), 13);
    if (!add) return;
    if (state.atCompany) state.showCompany(false);
    state.addStop(Stop(s.name, s.at));
  }

  /// 入力欄に文字を打っているときは、入力欄の取り消しを優先する（Flutter が先に受け取る）。
  Map<ShortcutActivator, VoidCallback> _keys(AtlasState state) => {
        for (final mac in [true, false]) ...{
          SingleActivator(LogicalKeyboardKey.keyZ, meta: mac, control: !mac):
              state.undo,
          SingleActivator(LogicalKeyboardKey.keyZ,
              meta: mac, control: !mac, shift: true): state.redo,
          SingleActivator(LogicalKeyboardKey.keyY, meta: mac, control: !mac):
              state.redo,
        },
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            state.setDrawing(false),
      };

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
                builder: (context, _) => CallbackShortcuts(
                  bindings: _keys(state),
                  child: Focus(autofocus: true, child: _screen(context, state)),
                ),
              );
            },
          ),
        ),
      );

  var _mapShare = 0.42; // スマホで地図が占める割合

  Widget _screen(BuildContext context, AtlasState state) =>
      LayoutBuilder(builder: (context, size) {
        final map = Column(children: [
          Expanded(child: _map(context, state)),
          ClockBar(state),
        ]);
        final panel = AtlasPanel(
          state: state,
          onPicked: () => _fit(state),
          initialTab: PanelTab.values.asNameMap()[_query['tab']] ??
              PanelTab.result,
        );
        if (size.maxWidth >= 900) {
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: map),
            SizedBox(width: 420, child: panel),
          ]);
        }
        return Column(children: [
          SizedBox(height: size.maxHeight * _mapShare, child: map),
          _SplitHandle(
            onDrag: (dy) => setState(() => _mapShare =
                (_mapShare + dy / size.maxHeight).clamp(0.2, 0.8)),
            // 押すだけでも、地図を広げたり戻したりできる
            onTap: () =>
                setState(() => _mapShare = _mapShare > 0.55 ? 0.42 : 0.7),
          ),
          Expanded(child: panel),
        ]);
      });

  Widget _map(BuildContext context, AtlasState state) => Stack(children: [
          AtlasMap(
            state: state,
            controller: _controller,
            onStop: (i) => showStop(context, state, i),
            onBend: (section, i) => showBend(context, state, section, i),
          ),
          Positioned(
            top: Km1Space.md,
            left: Km1Space.md,
            right: Km1Space.md,
            child: Wrap(
                spacing: Km1Space.sm,
                runSpacing: Km1Space.sm,
                children: [
                  if (!state.atCompany) _OnMap(
                    child: Km1Segmented<bool>(
                      label: '地図を押したときの働き',
                      value: state.drawing,
                      options: const [
                        Km1SegmentOption(false, '見る'),
                        Km1SegmentOption(true, '引く'),
                      ],
                      onChanged: state.setDrawing,
                    ),
                  ),
                  if (state.operating.isNotEmpty)
                    _OnMap(
                      child: TextButton(
                          onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                  builder: (_) => ScenePage(sceneOf(state)!))),
                          child: const Text('3D で見る')),
                    ),
                  _MapButtons(
                    onSearch: () => _search(state),
                    onLayers: () => showLayers(context, state),
                    onFit: state.atCompany || state.now.stops.isNotEmpty
                        ? () => _fit(state)
                        : null,
                    onUndo: !state.atCompany && state.canUndo ? state.undo : null,
                    onRedo: !state.atCompany && state.canRedo ? state.redo : null,
                  ),
                ]),
          ),
          if (state.placing is! Append)
            Positioned(
              left: Km1Space.md,
              right: Km1Space.md,
              bottom: Km1Space.xxxl,
              child: _PlacingCard(state),
            )
          else if (state.spot != null)
            Positioned(
              left: Km1Space.md,
              right: Km1Space.md,
              bottom: Km1Space.xxxl,
              child: _SpotCard(state),
            ),
        ]);
}

/// スマホで、地図と列の境目を動かすつまみ。
class _SplitHandle extends StatelessWidget {
  const _SplitHandle({required this.onDrag, required this.onTap});
  final ValueChanged<double> onDrag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    return Semantics(
      button: true,
      label: '地図の広さを変える',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onVerticalDragUpdate: (d) => onDrag(d.delta.dy),
        child: Container(
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(top: BorderSide(color: c.strokeStrong)),
          ),
          child: Container(
            width: 40,
            height: Km1Space.xs,
            decoration: BoxDecoration(
              color: c.strokeStrong,
              borderRadius: BorderRadius.circular(Km1Space.xxs),
            ),
          ),
        ),
      ),
    );
  }
}

/// 地図に重ねる部品の面。地図の上でも読めるように塗る。
class _OnMap extends StatelessWidget {
  const _OnMap({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Km1Radius.md),
        side: BorderSide(color: c.strokeStrong),
      ),
      // KM1 v1.7.0 の Km1Segmented の、マウスを乗せると字が消える件を避ける
      child: Theme(
        data: Theme.of(context).copyWith(hoverColor: Colors.transparent),
        child: child,
      ),
    );
  }
}

/// 地図の左上の操作。
class _MapButtons extends StatelessWidget {
  const _MapButtons({
    required this.onSearch,
    required this.onLayers,
    this.onFit,
    this.onUndo,
    this.onRedo,
  });
  final VoidCallback onSearch, onLayers;
  final VoidCallback? onFit, onUndo, onRedo;

  @override
  Widget build(BuildContext context) {
    Widget button(Km1BIconName icon, String label, VoidCallback run) =>
        IconButton(
            tooltip: label,
            onPressed: run,
            icon: Km1BIcon(icon, inherit: true));
    return _OnMap(
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        button(Km1BIconName.search, '駅を探す', onSearch),
        button(Km1BIconName.map, '地図に重ねるもの', onLayers),
        if (onFit != null) button(Km1BIconName.expand, '路線の全体を表示', onFit!),
        if (onUndo != null) button(Km1BIconName.undo, '元に戻す', onUndo!),
        if (onRedo != null) button(Km1BIconName.redo, 'やり直す', onRedo!),
      ]),
    );
  }
}

/// 停留所の置き直しや、途中に足すときの案内。
class _PlacingCard extends StatelessWidget {
  const _PlacingCard(this.state);
  final AtlasState state;

  @override
  Widget build(BuildContext context) => _MapCard(
        title: switch (state.placing) {
          Move(:final index) => '停留所 ${index + 1} の新しい場所を、地図で押してください',
          InsertAfter(:final index) =>
            '停留所 ${index + 1} の次に足す場所を、地図で押してください',
          Append() => '',
        },
        onClose: () => state.setPlacing(const Append()),
      );
}

/// 「見る」のときに押した場所の説明。ここから路線に足せる。
class _SpotCard extends StatelessWidget {
  const _SpotCard(this.state);
  final AtlasState state;

  @override
  Widget build(BuildContext context) {
    final spot = state.spot!;
    final station = spot.station;
    final i = spot.section;
    final stops = state.now.stops;
    return _MapCard(
      title: station?.name ??
          (state.now.mode == Mode.air ? spot.stop.name : '駅のない場所'),
      body: station == null
          ? null
          : [
              if (station.daily != null)
                '1 日の乗り降り ${comma(station.daily!)}$nbsp人（2024 年度）',
              station.lines.join('、'),
            ].join('\n'),
      onClose: () => state.setDrawing(false),
      actions: [
        if (i != null)
          FilledButton(
            onPressed: () => state.addSpot(between: true),
            child: Text('${stops[i].name} と ${stops[i + 1].name} の間に足す'),
          ),
        if (i != null && state.now.mode != Mode.air)
          OutlinedButton(
            onPressed: () => state.addBend(i, spot.stop.at),
            child: const Text('ここで線を曲げる'),
          ),
        OutlinedButton(
          onPressed: () => state.addSpot(between: false),
          child: const Text('終点の次に足す'),
        ),
      ],
    );
  }
}

class _MapCard extends StatelessWidget {
  const _MapCard(
      {required this.title,
      this.body,
      this.actions = const [],
      required this.onClose});
  final String title;
  final String? body;
  final List<Widget> actions;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    return Align(
      alignment: Alignment.bottomLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: _OnMap(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                Km1Space.lg, Km1Space.sm, Km1Space.sm, Km1Space.md),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(
                        child: Text(title,
                            style:
                                Km1Text.body1Strong.copyWith(color: c.ink))),
                    IconButton(
                      tooltip: '閉じる',
                      onPressed: onClose,
                      icon: const Km1BIcon(Km1BIconName.dismiss, inherit: true),
                    ),
                  ]),
                  if (body != null)
                    Text(body!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style:
                            Km1Text.caption1.copyWith(color: c.inkSecondary)),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: Km1Space.sm),
                    Wrap(
                        spacing: Km1Space.sm,
                        runSpacing: Km1Space.sm,
                        children: actions),
                  ],
                ]),
          ),
        ),
      ),
    );
  }
}
