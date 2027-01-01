import 'package:flutter/scheduler.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'atlas_state.dart';
import 'format.dart';
import 'map_view.dart';

/// 地図の下の時計。動かすと、ダイヤどおりに車両が走る。
class ClockBar extends StatefulWidget {
  const ClockBar(this.state, {super.key});
  final AtlasState state;

  @override
  State<ClockBar> createState() => _ClockBarState();
}

class _ClockBarState extends State<ClockBar>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  var _last = Duration.zero;

  Clock get clock => widget.state.clock;

  void _onTick(Duration now) {
    // 裏に回っていた間の分は、一度に進めない。描くのが遅いだけなら、時計は遅らせない
    final seconds =
        ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.5).toDouble();
    _last = now;
    clock.tick(seconds);
  }

  void _toggle() {
    clock.toggle();
    if (clock.playing) {
      _last = Duration.zero;
      _ticker.start();
    } else {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final lines = widget.state.operating;
    return Material(
      color: c.surface,
      shape: Border(top: BorderSide(color: c.strokeStrong)),
      child: ListenableBuilder(
        listenable: clock,
        builder: (context, _) {
          final count = runningAt(lines, clock.minutes).length;
          final packed = runningAt(lines, clock.minutes)
              .where((v) => v.$1.loadAt(clock.minutes, v.$3) > 1)
              .length;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: Km1Space.xs),
            child: Row(children: [
              IconButton(
                tooltip: clock.playing ? '時計を止める' : '時計を進める',
                onPressed: lines.isEmpty && !clock.playing ? null : _toggle,
                icon: Km1BIcon(
                    clock.playing ? Km1BIconName.pause : Km1BIconName.play,
                    inherit: true),
              ),
              SizedBox(
                width: 96,
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(clockText(clock.minutes),
                          maxLines: 1,
                          style: Km1Text.body1Strong.copyWith(
                              color: c.ink,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ])),
                      Text(
                          lines.isEmpty
                              ? '路線なし'
                              : packed > 0
                                  ? '$count$nbsp本・満員 $packed'
                                  : '$count$nbsp本が走行中',
                          maxLines: 1,
                          style: Km1Text.caption1
                              .copyWith(color: c.inkSecondary)),
                    ]),
              ),
              Expanded(
                // つまみは、吹き出し用の層を画面いっぱいに作る。ほかの部品の読み上げを
                // 覆わないように、層をこの中だけにする
                child: SizedBox(
                  height: 48,
                  child: Overlay.wrap(
                    child: ListenableBuilder(
                      listenable: clock,
                      builder: (context, _) => Slider(
                        value: clock.minutes,
                        min: Clock.first,
                        max: Clock.last,
                        semanticFormatterCallback: clockText,
                        onChanged: clock.set,
                      ),
                    ),
                  ),
                ),
              ),
              TextButton(
                onPressed: () {
                  const all = Clock.speeds;
                  clock.setSpeed(all[(all.indexOf(clock.speed) + 1) % all.length]);
                },
                child: Semantics(
                  label: '時計の速さ。1 秒で ${clock.speed} 分進む。押すと変わる',
                  child: ExcludeSemantics(
                      child: Text('1 秒で ${clock.speed}$nbsp分')),
                ),
              ),
            ]),
          );
        },
      ),
    );
  }
}
