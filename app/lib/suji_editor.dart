import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'atlas_state.dart';
import 'diagram.dart';
import 'format.dart';
import 'map_view.dart';
import 'scene.dart';

enum _Tool { pick, down, up }

/// ダイヤ図と、スジ（1 本ずつの線）を手で直す道具。
class TimetableEditor extends StatefulWidget {
  const TimetableEditor(this.state, this.r, {super.key});
  final AtlasState state;
  final Result r;

  @override
  State<TimetableEditor> createState() => _TimetableEditorState();
}

class _TimetableEditorState extends State<TimetableEditor> {
  Suji? _picked;
  var _tool = _Tool.pick;
  var _every = 30.0, _times = 0.0; // 写す間隔と本数
  String? _told; // 直前の操作で分かったこと

  AtlasState get state => widget.state;
  Scenario get s => state.now;
  Timetable get table => widget.r.timetable;
  bool get _hand => s.hand != null;
  String _to(bool down) => (down ? s.stops.last : s.stops.first).name;

  static Suji _of(Run r) => Suji(r.asked, r.down, r.express);

  /// 実際に出る時刻のスジ。30 秒単位に切り上げる。
  static Suji _left(Run r) =>
      Suji((r.start * 2 - 1e-6).ceilToDouble() / 2, r.down, r.express).moved(0);

  /// 見えている時刻から動かす。遅れて出る便を動かしても変わらない、ということがないように。
  void _shift(double minutes) {
    final r = _run;
    if (r != null) _change(_left(r).moved(minutes));
  }

  Run? get _run {
    final v = _picked;
    if (v == null) return null;
    Run? near;
    for (final r in table.runs) {
      if (r.asked != v.start || r.down != v.down) continue;
      if (r.express == v.express) return r;
      near ??= r;
    }
    return near;
  }

  void _put(List<Suji> next, Suji? picked, [String? told]) {
    state.edit(s.withHand(next));
    setState(() {
      _picked = picked;
      _told = told;
    });
  }

  void _start() {
    // 線路が空くのを待って遅れた便は、実際に出る時刻をスジにする
    final v = _run;
    _put([for (final r in table.runs) _left(r)], v == null ? null : _left(v));
  }

  /// 選んだスジを [to] に替える。null なら消す。
  void _change(Suji? to, [String? told]) {
    final v = _picked, all = [...?s.hand];
    final i = v == null ? -1 : all.indexOf(v);
    if (i < 0) return;
    to == null ? all.removeAt(i) : all[i] = to;
    _put(all, to, told);
  }

  void _add(double start, bool down) {
    final v = Suji(0, down).moved(start.roundToDouble());
    _put([...?s.hand, v], v);
  }

  List<Suji> get _copies => [
        if (_hand && _picked != null)
          for (var k = 1; k <= _times.round(); k++)
            if (_picked!.start + _every * k <= Suji.latest)
              _picked!.moved(_every * k)
      ];

  void _tap(double minutes, double km, Run? near) {
    if (_hand && _tool != _Tool.pick) {
      if ((s.hand?.length ?? 0) >= Suji.most) return;
      final down = _tool == _Tool.down;
      final from = down ? km : widget.r.lengthKm - km;
      _add(minutes - from / s.speed * 60, down);
      return;
    }
    setState(() {
      _picked = near == null ? null : _of(near);
      _told = null;
      _times = 0;
    });
  }

  void _step(int by) {
    final runs = table.runs;
    if (runs.isEmpty) return;
    final now = _run;
    var i = now == null
        ? runs.indexWhere((r) => r.start >= state.clock.minutes)
        : runs.indexOf(now) + by;
    if (i < 0 && now == null) i = 0;
    i = (i + runs.length) % runs.length;
    setState(() {
      _picked = _of(runs[i]);
      _told = null;
      _times = 0;
    });
  }

  void _fit(Suji v) {
    final i = s.hand!.indexOf(v);
    if (i < 0) return;
    final d = shiftToFit(
        s.serviceOn(widget.r.sectionKm), widget.r.sectionKm, i);
    setState(() => _picked = v);
    if (d == null) {
      setState(() => _told = '前後 30 分に、待たずに走れる時刻がありません。ほかのスジを動かすか、減らしてください。');
      return;
    }
    _change(v.moved(d),
        '${d.abs().round()} 分${d > 0 ? '遅く' : '早く'}して、待たずに走れるようにしました。');
  }

  /// ぶつかる所を、待ちの長い順に直せるだけ直す。長くかかるときは途中で止める。
  void _fitAll() {
    final time = Stopwatch()..start();
    final km = widget.r.sectionKm, service = s.serviceOn(km);
    var hand = [...s.hand!];
    var t = table, done = 0;
    final skip = <Suji>{};
    var out = false;
    while (true) {
      final bad = [
        for (final v in t.lost) (1e6, v),
        for (final r in t.runs)
          if (r.wait + r.late >= 1) (r.wait + r.late, _of(r)),
      ]
        ..removeWhere((e) => skip.contains(e.$2))
        ..sort((a, b) => b.$1.compareTo(a.$1));
      if (bad.isEmpty) break;
      if (time.elapsedMilliseconds > 2500) {
        out = true;
        break;
      }
      final v = bad.first.$2, i = hand.indexOf(v);
      final d = i < 0 ? null : shiftToFit(service.withHand(hand), km, i);
      if (d == null) {
        skip.add(v);
        continue;
      }
      hand = [...hand]..[i] = v.moved(d);
      skip.add(hand[i]);
      t = buildTimetable(service.withHand(hand), km);
      done++;
    }
    final left = t.lost.length +
        t.runs.where((r) => r.wait + r.late >= 1).length;
    final text = [
      done == 0 ? '動かして直せる便がありませんでした。' : '$done 本の時刻を動かしました。',
      if (done > 0) '間隔がばらつくと、乗る人が減ることがあります。',
      if (left == 0)
        'ぶつかる所はなくなりました。'
      else if (out)
        'まだ $left 件あります。もう一度押すと、続きを直します。'
      else
        'あと $left 件は、本数を減らすか、待避できる停留所を増やすと直せます。',
    ].join();
    done == 0 ? setState(() => _told = text) : _put(hand, null, text);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final small = Km1Text.caption1.copyWith(color: c.inkSecondary);
    const gap = SizedBox(height: Km1Space.sm);
    final theme =
        Theme.of(context).copyWith(hoverColor: Colors.transparent);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Km1Field(
        label: 'ダイヤの決め方',
        child: Align(
          alignment: Alignment.centerLeft,
          child: Theme(
            data: theme,
            child: Km1Segmented<bool>(
              label: 'ダイヤの決め方',
              value: _hand,
              options: const [
                Km1SegmentOption(false, '自動'),
                Km1SegmentOption(true, '手で直す'),
              ],
              onChanged: (v) {
                if (v == _hand) return;
                v ? _start() : state.edit(s.copyWith(hand: () => null));
              },
            ),
          ),
        ),
      ),
      gap,
      Text(
          _hand
              ? 'スジは全部で ${s.hand!.length} 本です。「自動」を押すと、手で直した分は消えます（元に戻すで取り消せます）。'
              : '便数から自動で組んだ時刻です。混む時間ほど多く走ります。',
          style: small),
      const SizedBox(height: Km1Space.md),
      DiagramChart(
        stops: s.stops,
        sectionKm: widget.r.sectionKm,
        table: table,
        clock: state.clock,
        color: lineColor(state.current),
        picked: _run,
        ghosts: _copies,
        speed: s.speed,
        onTap: _tap,
        onMoved: _hand ? _shift : null,
      ),
      gap,
      if (_hand) ...[
        Km1Field(
          label: 'ダイヤ図を押したとき',
          child: Wrap(spacing: Km1Space.sm, runSpacing: Km1Space.xs, children: [
            for (final (v, text) in const [
              (_Tool.pick, '選ぶ'),
              (_Tool.down, '下りを引く'),
              (_Tool.up, '上りを引く'),
            ])
              Km1FilterChip(
                  label: text,
                  selected: v == _tool,
                  onSelected: (_) => setState(() => _tool = v)),
          ]),
        ),
        gap,
        Text(
            _tool == _Tool.pick
                ? '線を押して選び、横に動かすと時刻が変わります。下りは ${_to(true)} 行き、上りは ${_to(false)} 行きです。'
                : 'ダイヤ図を押した所を通る、${_to(_tool == _Tool.down)} 行きを 1 本引きます。',
            style: small),
        if (_tool != _Tool.pick) ...[
          gap,
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
                onPressed: () =>
                    _add(state.clock.minutes, _tool == _Tool.down),
                child: Text('${clockText(state.clock.minutes)} 発を引く')),
          ),
        ],
      ] else
        Text('線を押すと、その便の時刻と車両が分かります。縦の太い線が、地図の時計の時刻です。', style: small),
      const SizedBox(height: Km1Space.md),
      Wrap(spacing: Km1Space.sm, runSpacing: Km1Space.sm, children: [
        OutlinedButton(
            onPressed: () => _step(-1), child: const Text('前の便')),
        OutlinedButton(
            onPressed: () => _step(1), child: const Text('次の便')),
        if (_hand)
          OutlinedButton(
              onPressed: _byHour, child: const Text('1 時間の本数を決める')),
      ]),
      if (_told != null) ...[
        gap,
        Semantics(
            liveRegion: true,
            child: Text(_told!, style: Km1Text.body1.copyWith(color: c.ink))),
      ],
      if (_run case final run?) ...[
        const SizedBox(height: Km1Space.md),
        _details(context, run),
      ],
      if (_hand && _run == null && _picked != null && table.lost.contains(_picked)) ...[
        const SizedBox(height: Km1Space.md),
        Wrap(
            spacing: Km1Space.sm,
            runSpacing: Km1Space.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('${clockText(_picked!.start)} 発は、線路が空かず走れません。',
                  style: Km1Text.body1.copyWith(color: c.ink)),
              OutlinedButton(
                  onPressed: () => _change(null), child: const Text('この便を消す')),
            ]),
      ],
      if (_hand) ..._troubles(context),
    ]);
  }

  Widget _details(BuildContext context, Run run) {
    final c = context.km1;
    final v = _picked!;
    final middle = s.stops.any((p) => p.local);
    final order = [
      for (var k = 0; k < s.stops.length; k++)
        run.down ? k : s.stops.length - 1 - k
    ];
    final copies = _copies;
    Widget move(String label, double d) => OutlinedButton(
        onPressed: () => _shift(d), child: Text(label));
    return Container(
      padding: const EdgeInsets.all(Km1Space.md),
      decoration: BoxDecoration(
          border: Border.all(color: c.stroke),
          borderRadius: BorderRadius.circular(Km1Radius.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            '${clockText(run.start)} 発 ${_to(run.down)} 行き${run.express ? '（急行）' : ''}',
            style: Km1Text.body1Strong.copyWith(color: c.ink)),
        const SizedBox(height: Km1Space.xxs),
        Text(
            [
              '${clockText(run.end)} 着、${(run.end - run.start).round()}$nbsp分',
              '車両 ${run.unit + 1}',
              if (run.late >= 0.5)
                '決めた ${clockText(run.asked)} には線路が空かず、${run.late.round()} 分遅れて出ます',
              if (run.wait >= 0.5)
                '${s.stops[run.waitAt].name} などで合わせて ${run.wait.toStringAsFixed(1)} 分待ちます',
            ].join('・'),
            style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
        const SizedBox(height: Km1Space.sm),
        Wrap(spacing: Km1Space.sm, runSpacing: Km1Space.sm, children: [
          OutlinedButton(
              onPressed: () {
                final scene = sceneWith(state, follow: run);
                if (scene == null) {
                  setState(() => _told = 'この路線は、まだ走っていません。開業すると 3D で見られます。');
                  return;
                }
                Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => ScenePage(scene)));
              },
              child: const Text('この便を 3D で追う')),
          if (_hand) ...[
            move('1 分早く', -1),
            move('1 分遅く', 1),
            move('10 分早く', -10),
            move('10 分遅く', 10),
            if (middle && s.mode != Mode.air)
              OutlinedButton(
                  onPressed: () => _change(v.swapped),
                  child: Text(v.express ? '各駅停車にする' : '急行にする')),
            if (run.wait >= 0.5 || run.late >= 0.5)
              OutlinedButton(
                  onPressed: () => _fit(v), child: const Text('待たない時刻へ動かす')),
            if (s.hand!.length > 1)
              OutlinedButton(
                  onPressed: () => _change(null),
                  child: const Text('この便を消す')),
          ],
        ]),
        if (_hand) ...[
          const SizedBox(height: Km1Space.md),
          Km1Field(
            label: '写す本数  ${_times.round()}$nbsp本',
            child: Slider(
                value: _times,
                max: 40,
                divisions: 40,
                semanticFormatterCallback: (v) => '${v.round()} 本',
                onChanged: (v) => setState(() => _times = v)),
          ),
          if (_times > 0) ...[
            Km1Field(
              label: '間隔  ${_every.round()}$nbsp分おき',
              child: Slider(
                  value: _every,
                  min: 2,
                  max: 120,
                  divisions: 118,
                  semanticFormatterCallback: (v) => '${v.round()} 分おき',
                  onChanged: (v) => setState(() => _every = v)),
            ),
            Text(
                copies.isEmpty
                    ? '25 時を過ぎるので、写せる便がありません。'
                    : '点線が写す便です。${clockText(copies.first.start)} から ${clockText(copies.last.start)} まで。',
                style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
            const SizedBox(height: Km1Space.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                  onPressed: copies.isEmpty
                      ? null
                      : () {
                          final n = copies.length;
                          setState(() => _times = 0);
                          _put([...s.hand!, ...copies], v, '$n 本を写しました。');
                        },
                  child: Text('${copies.length} 本を写す')),
            ),
          ],
        ],
        Km1Accordion(children: [
          Km1AccordionItem(
            key: ValueKey((v.toJson(), 'times')),
            title: '停留所ごとの時刻',
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final i in order)
                    if (!(run.express && s.stops[i].local) ||
                        i == run.from ||
                        i == run.to)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            vertical: Km1Space.xxs),
                        child: Row(children: [
                          Expanded(
                              child: Text(s.stops[i].name,
                                  style:
                                      Km1Text.body1.copyWith(color: c.ink))),
                          Text(
                              i == run.to
                                  ? '${clockText(run.arrive[i])} 着'
                                  : '${clockText(run.depart[i])} 発',
                              style: Km1Text.body1.copyWith(
                                  color: c.ink,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ])),
                        ]),
                      ),
                ]),
          ),
        ]),
      ]),
    );
  }

  /// 線路が空かずに待つ便。待ちの長い順。
  List<Widget> _troubles(BuildContext context) {
    final c = context.km1;
    final bad = [
      for (final r in table.runs)
        if (r.wait + r.late >= 1) r
    ]..sort((a, b) => (b.wait + b.late).compareTo(a.wait + a.late));
    final lost = table.lost;
    if (s.mode != Mode.rail) return const [];
    return [
      const SizedBox(height: Km1Space.lg),
      Text(
          bad.isEmpty && lost.isEmpty
              ? 'ぶつかる所はありません'
              : 'ぶつかる所  ${bad.length + lost.length}$nbsp件',
          style: Km1Text.body1Strong.copyWith(color: c.ink)),
      const SizedBox(height: Km1Space.xs),
      Text(
          bad.isEmpty && lost.isEmpty
              ? 'どの便も、線路が空くのを待たずに走れます。'
              : s.single
                  ? '単線なので、向かいの列車とは待避できる停留所でしかすれ違えません。'
                  : '同じ向きの列車は 2 分より詰められず、追い越しは待避できる停留所だけでできます。',
          style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
      if (bad.length + lost.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: Km1Space.sm),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
                onPressed: _fitAll, child: const Text('まとめて直す')),
          ),
        ),
      for (final v in lost.take(4))
        _trouble(
            context,
            '${clockText(v.start)} 発 ${_to(v.down)} 行き',
            '線路が空かず、走れません',
            v),
      for (final r in bad.take(lost.isEmpty ? 6 : 3))
        _trouble(
            context,
            '${clockText(r.asked)} 発 ${_to(r.down)} 行き',
            [
              if (r.late >= 0.5) '出るまでに ${r.late.round()} 分待つ',
              if (r.wait >= 0.5)
                '${s.stops[r.waitAt].name} などで ${r.wait.toStringAsFixed(1)} 分待つ',
            ].join('、'),
            _of(r)),
    ];
  }

  Widget _trouble(
      BuildContext context, String title, String note, Suji v) {
    final c = context.km1;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Km1Space.sm),
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.strokeSubtle))),
      child: Row(children: [
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Km1Text.body1.copyWith(color: c.ink)),
                Text(note,
                    style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
              ]),
        ),
        const SizedBox(width: Km1Space.sm),
        OutlinedButton(onPressed: () => _fit(v), child: const Text('直す')),
      ]),
    );
  }

  Future<void> _byHour() async {
    final next = await showKm1BottomSheet<List<Suji>>(
      context: context,
      title: '1 時間の本数（片道）',
      builder: (_) => _HourSheet(s.hand!),
    );
    if (next != null && next.isNotEmpty) _put(next, null);
  }
}

/// 時間帯ごとの本数を決めて、その時間のスジを等間隔に引き直す。
class _HourSheet extends StatefulWidget {
  const _HourSheet(this.hand);
  final List<Suji> hand;

  @override
  State<_HourSheet> createState() => _HourSheetState();
}

class _HourSheetState extends State<_HourSheet> {
  static const _hours = 20; // 5 時台から 24 時台
  final _changed = <int, int>{};

  int _now(int h) =>
      (widget.hand.where((v) => v.start ~/ 60 == h + firstHour).length / 2)
          .ceil();

  List<Suji> _make() {
    final out = [
      for (final v in widget.hand)
        if (!_changed.containsKey(v.start ~/ 60 - firstHour)) v
    ];
    for (final e in _changed.entries) {
      // その時間にあった急行の割合を保つ
      final old = [
        for (final v in widget.hand)
          if (v.start ~/ 60 == e.key + firstHour) v
      ];
      final part = old.isEmpty
          ? 0.0
          : old.where((v) => v.express).length / old.length;
      for (final down in [true, false]) {
        for (var k = 0; k < e.value; k++) {
          final express = ((k + 1) * part).round() > (k * part).round();
          out.add(Suji((e.key + firstHour) * 60, down, express)
              // 切り上げると、次の時間にはみ出すことがある
              .moved(((k + (down ? 0.25 : 0.75)) * 60 / e.value).floorToDouble()));
        }
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('本数を変えた時間だけ、両方向とも等間隔に引き直します。ほかの時間のスジはそのままです。',
          style: Km1Text.body1.copyWith(color: c.inkSecondary)),
      const SizedBox(height: Km1Space.md),
      for (var h = 0; h < _hours; h++)
        SizedBox(
          height: math.max(32, context.km1Target),
          child: Row(children: [
          SizedBox(
              width: 56,
              child: Text('${h + firstHour}$nbsp時台',
                  style: Km1Text.body1.copyWith(color: c.ink))),
          Expanded(
            child: Slider(
              value: math.min(30, _changed[h] ?? _now(h)).toDouble(),
              max: 30,
              divisions: 30,
              semanticFormatterCallback: (v) =>
                  '${h + firstHour} 時台 ${v.round()} 本',
              onChanged: (v) => setState(() => _changed[h] = v.round()),
            ),
          ),
          SizedBox(
              width: 48,
              child: Text('${_changed[h] ?? _now(h)}$nbsp本',
                  textAlign: TextAlign.right,
                  style: (_changed.containsKey(h)
                          ? Km1Text.body1Strong
                          : Km1Text.body1)
                      .copyWith(color: c.ink))),
        ])),
      const SizedBox(height: Km1Space.md),
      Builder(builder: (context) {
        final next = _make();
        return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (next.isEmpty)
                Text('1 本も走らないので、引き直せません。',
                    style: Km1Text.caption1.copyWith(color: c.dangerInk)),
              FilledButton(
                  onPressed: _changed.isEmpty || next.isEmpty
                      ? null
                      : () => Navigator.of(context).pop(next),
                  child: Text('${next.length} 本で引き直す')),
            ]);
      }),
    ]);
  }
}

/// 車両の受け持ち。1 段が 1 つの車両で、横が時刻。
class UnitChart extends StatefulWidget {
  const UnitChart(this.state, this.r, {super.key});
  final AtlasState state;
  final Result r;

  @override
  State<UnitChart> createState() => _UnitChartState();
}

class _UnitChartState extends State<UnitChart> {
  var _all = false;
  static const _few = 12, _row = 20.0;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final t = widget.r.timetable;
    final units = <int, List<Run>>{};
    for (final r in t.runs) {
      (units[r.unit] ??= []).add(r);
    }
    final keys = units.keys.toList()..sort();
    final shown = _all ? keys : keys.take(_few).toList();
    final busiest = keys.isEmpty
        ? 0
        : keys.map((k) => units[k]!.length).reduce(math.max);
    final color = lineColor(widget.state.current);
    final km = widget.r.lengthKm;
    final most = busiest * km;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          '着いた車両を、折り返しの時間を置いて次の便に回します。'
          'いちばん多く走る車両は、1 日に $busiest 本、約 ${comma(most)}$nbsp km です。',
          style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
      const SizedBox(height: Km1Space.sm),
      Semantics(
        label: '車両の受け持ち表。${[
          for (final k in shown)
            '車両 ${k + 1} は ${units[k]!.length} 本、'
                '${clockText(units[k]!.first.start)} から ${clockText(units[k]!.last.end)} まで'
        ].join('。')}',
        child: ExcludeSemantics(
          child: SizedBox(
            height: shown.length * _row + 20,
            child: CustomPaint(
              size: Size.infinite,
              painter: _UnitPainter([for (final k in shown) (k, units[k]!)],
                  color, c, widget.state.clock, _row),
            ),
          ),
        ),
      ),
      if (keys.length > _few)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
              onPressed: () => setState(() => _all = !_all),
              child:
                  Text(_all ? '初めの $_few だけにする' : 'ほかの ${keys.length - _few} も見る')),
        ),
    ]);
  }
}

class _UnitPainter extends CustomPainter {
  _UnitPainter(this.rows, this.color, this.c, this.clock, this.row)
      : super(repaint: clock);
  final List<(int, List<Run>)> rows;
  final Color color;
  final Km1Colors c;
  final Clock clock;
  final double row;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 32.0;
    final dark = c.surface.computeLuminance() < 0.5;
    final down = dark ? Color.lerp(color, const Color(0xFFFFFFFF), 0.5)! : color;
    final up = Color.lerp(down, c.surface, 0.5)!;
    double x(double t) =>
        left +
        (t - Clock.first) / (Clock.last - Clock.first) * (size.width - left);
    void text(String s, Offset at, {bool right = false}) {
      final p = TextPainter(
          text: TextSpan(
              text: s, style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
          textDirection: TextDirection.ltr)
        ..layout();
      p.paint(canvas, at - Offset(right ? p.width : 0, p.height / 2));
    }

    final line = Paint()..color = c.strokeSubtle;
    final bottom = rows.length * row;
    for (var h = 6; h <= 24; h += 6) {
      canvas.drawLine(Offset(x(h * 60), 0), Offset(x(h * 60), bottom), line);
      text('$h時', Offset(x(h * 60) + (h == 24 ? 0 : 2), bottom + 9),
          right: h == 24);
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, size.width, bottom));
    for (final (i, (unit, runs)) in rows.indexed) {
      final y = i * row;
      text('${unit + 1}', Offset(left - 6, y + row / 2), right: true);
      for (final r in runs) {
        canvas.drawRect(
            Rect.fromLTRB(x(r.start), y + (r.down ? 3 : 6),
                math.max(x(r.start) + 1, x(r.end)), y + row - (r.down ? 6 : 3)),
            Paint()..color = r.down ? down : up);
      }
    }
    canvas.restore();
    canvas.drawLine(Offset(x(clock.minutes), 0), Offset(x(clock.minutes), bottom),
        Paint()
          ..color = c.ink
          ..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(_UnitPainter old) => true;
}
