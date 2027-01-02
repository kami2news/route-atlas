import 'package:atlas_core/atlas_core.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'atlas_state.dart';
import 'design_sheet.dart';
import 'map_view.dart';
import 'scene_frame.dart' if (dart.library.js_interop) 'scene_frame_web.dart';

/// 3D の画面（web/scene/scene.js）に渡す場面。走っている路線だけが入る。
Map<String, dynamic> sceneOf(AtlasState state) => sceneWith(state)!;

/// [follow] は、初めに追う便。編集中の路線がまだ走っていなければ null を返す。
Map<String, dynamic>? sceneWith(AtlasState state, {Run? follow}) {
  double round(double v) => (v * 100).roundToDouble() / 100;
  final on = state.operating;
  // 路線の画面からはその路線、会社の画面からは地上の路線を先に見せる
  final chosen = on.indexWhere((o) => state.atCompany
      ? o.scenario.mode != Mode.air
      : o.index == state.current);
  if (follow != null && chosen < 0) return null;
  // 経営中は、編集中の時刻と走っている時刻が違うことがある。近い便を追う
  var run = -1;
  if (follow != null) {
    final runs = on[chosen].result.timetable.runs;
    for (final (i, r) in runs.indexed) {
      if (r.down != follow.down) continue;
      if (run < 0 ||
          (r.start - follow.start).abs() <
              (runs[run].start - follow.start).abs()) {
        run = i;
      }
    }
    if (run < 0) return null;
  }
  return {
    'minutes': round(run < 0
        ? state.clock.minutes
        : on[chosen].result.timetable.runs[run].start + 0.1),
    if (run >= 0) 'run': run,
    'line': chosen < 0 ? 0 : chosen,
    // 季節。木の色と、日の高さが変わる
    'month': state.company.managed ? state.company.monthOfYear : 4,
    'lines': [
      for (final o in on)
        () {
          final s = o.scenario;
          // 停留所ごとの時刻は、発車からの差にすると多くの便で同じになる
          final numbers = <String, int>{};
          final patterns = <List<List<double>>>[];
          final runs = [
            for (final r in o.result.timetable.runs)
              () {
                final p = [
                  for (final list in [r.arrive, r.depart])
                    [
                      for (final (i, t) in list.indexed)
                        // 始発の着と終着の発は、使わないので同じ値にそろえる
                        round((i == r.from
                                ? r.start
                                : i == r.to
                                    ? r.end
                                    : t) -
                            r.start)
                    ]
                ];
                final key = '$p';
                return [
                  r.down ? 1 : 0, r.express ? 1 : 0, round(r.start), r.unit,
                  numbers.putIfAbsent(key, () {
                    patterns.add(p);
                    return patterns.length - 1;
                  }),
                ];
              }()
          ];
          final color = lineColor(o.index).toARGB32() & 0xFFFFFF;
          final trips = o.result.timetable.sharesOf(s.mode),
              demand = o.result.timetable.demandOf(s.mode);
          return {
            'name': lineName(s, o.index),
            'color': '#${color.toRadixString(16).padLeft(6, '0')}',
            'mode': s.mode.name,
            'cars': s.mode == Mode.rail
                ? s.service.carsPerUnit.clamp(1, 16)
                : 1,
            'single': s.single && s.mode == Mode.rail,
            'small': s.structure == Structure.lrt,
            if (s.design case final d?) ...{
              'design': d.toJson(),
              'paint': '#${(designColor(s, o.index).toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
            },
            'stops': [for (final p in s.stops) p.name],
            'sections': [
              for (final (i, shape) in o.shapes.indexed)
                {
                  'structure': s.service.structureOf(i).name,
                  'points': [
                    for (final p in shape.points)
                      [
                        (p.lon * 1e6).roundToDouble() / 1e6,
                        (p.lat * 1e6).roundToDouble() / 1e6,
                      ]
                  ],
                },
            ],
            'patterns': patterns,
            'runs': runs,
            // 混雑 = 区間の人数 × その時間の割合
            'flow': [
              for (final v in o.result.sectionRiders) (v / 2 * o.rate).round()
            ],
            'rate': [
              for (final (h, share) in trips.indexed)
                share <= 0
                    ? 0
                    : demand[h] / (o.result.timetable.trips * share * s.seats),
            ],
          };
        }(),
    ],
  };
}

/// 走る車両を、地形と建物のある 3D で見る画面。
class ScenePage extends StatelessWidget {
  const ScenePage(this.scene, {super.key});
  final Map<String, dynamic> scene;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Material(
            color: c.surface,
            child: Padding(
              padding: const EdgeInsets.only(left: Km1Space.md),
              child: Row(children: [
                Expanded(
                  child: Text('3D で見る',
                      overflow: TextOverflow.ellipsis,
                      style: Km1Text.body1Strong.copyWith(color: c.ink)),
                ),
                TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('地図に戻る')),
              ]),
            ),
          ),
          Expanded(child: sceneFrame(scene)),
        ]),
      ),
    );
  }
}
