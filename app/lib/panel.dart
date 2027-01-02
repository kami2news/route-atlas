import 'dart:convert';
import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'atlas_state.dart';
import 'charts.dart';
import 'company_view.dart';
import 'design_sheet.dart';
import 'diagram.dart';
import 'format.dart';
import 'sheets.dart';
import 'suji_editor.dart';
import 'voices_view.dart';

enum PanelTab {
  result('結果'),
  service('条件'),
  timetable('ダイヤ'),
  stops('停留所'),
  saved('保存・比較');

  const PanelTab(this.label);
  final String label;
}

const _gap = SizedBox(height: Km1Space.lg);
const _groupGap = SizedBox(height: Km1Space.xxxl);

/// 地図の横（スマホでは下）の列。人数と収支を上に固定し、下だけを送る。
/// 条件を変えながら、結果がいつも見えるようにするため。
class AtlasPanel extends StatefulWidget {
  const AtlasPanel({
    super.key,
    required this.state,
    required this.onPicked,
    this.initialTab = PanelTab.result,
  });

  final AtlasState state;
  final VoidCallback onPicked; // 別の路線を開いたとき（地図を合わせる）
  final PanelTab initialTab;

  @override
  State<AtlasPanel> createState() => _AtlasPanelState();
}

class _AtlasPanelState extends State<AtlasPanel>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(
      length: PanelTab.values.length,
      vsync: this,
      initialIndex: widget.initialTab.index)
    ..addListener(() => setState(() {}));

  AtlasState get state => widget.state;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    if (await showRoutePicker(context, state)) widget.onPicked();
  }

  Future<void> _share() async {
    final url = Uri.base
        .replace(queryParameters: {'r': state.now.toLink()}).removeFragment();
    var text = 'この路線を開くリンクをコピーしました';
    try {
      await Clipboard.setData(ClipboardData(text: '$url'));
    } catch (_) {
      text = 'コピーできませんでした。ブラウザの設定を確かめてください';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final s = state.now;
    final r = state.result;
    final tab = PanelTab.values[_tabs.index];
    final company = state.atCompany;
    return ColoredBox(
      color: c.surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              Km1Space.lg, Km1Space.sm, Km1Space.lg, 0),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: Km1Space.xs,
                children: [
              Theme(
                data:
                    Theme.of(context).copyWith(hoverColor: Colors.transparent),
                child: Km1Segmented<bool>(
                  label: '画面の切り替え',
                  value: state.atCompany,
                  options: const [
                    Km1SegmentOption(true, '会社'),
                    Km1SegmentOption(false, '路線'),
                  ],
                  onChanged: state.showCompany,
                ),
              ),
              if (!company) Row(mainAxisSize: MainAxisSize.min, children: [
              if (r != null)
                IconButton(
                  tooltip: 'この路線のリンクをコピー',
                  onPressed: _share,
                  icon: const Km1BIcon(Km1BIconName.share, inherit: true),
                ),
              const SizedBox(width: Km1Space.xs),
              OutlinedButton(
                  onPressed: _pick, child: const Text('路線を選ぶ')),
              ]),
            ]),
            const SizedBox(height: Km1Space.xs),
            Semantics(
              header: true,
              child: Text(
                  company
                      ? (state.company.name.isEmpty
                          ? '路線アトラス'
                          : state.company.name)
                      : s.name.isEmpty
                          ? '新しい路線'
                          : s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Km1Text.subtitle2.copyWith(color: c.ink)),
            ),
            if (company)
              CompanyHeadline(state)
            else if (r != null) ...[
              const SizedBox(height: Km1Space.xs),
              _Headline(state, r),
              BuildBar(state),
            ],
            if (!company) TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [for (final t in PanelTab.values) Tab(text: t.label)],
            ),
          ]),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(company ? 'company' : tab),
            padding: const EdgeInsets.all(Km1Space.lg),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (company)
                    CompanyPage(state, onPicked: widget.onPicked)
                  else ...[
                  if (r == null && tab != PanelTab.saved) ...[
                    _Start(state, _pick, widget.onPicked),
                    _groupGap,
                  ],
                  switch (tab) {
                    PanelTab.result =>
                      r == null ? const SizedBox() : _ResultTab(state, r),
                    PanelTab.service => _ServiceTab(state),
                    PanelTab.timetable =>
                      r == null ? const SizedBox() : _TimetableTab(state, r),
                    PanelTab.stops => _StopsTab(state, r),
                    PanelTab.saved => _SavedTab(state, widget.onPicked),
                  },
                  ],
                  _groupGap,
                  const _Sources(),
                ]),
          ),
        ),
      ]),
    );
  }
}

/// まだ路線がないときの案内。
class _Start extends StatelessWidget {
  const _Start(this.state, this.onPick, this.onSample);
  final AtlasState state;
  final VoidCallback onPick, onSample;

  @override
  Widget build(BuildContext context) {
    final s = state.now;
    return Km1EmptyState(
      title: s.stops.isEmpty ? '地図を押して、停留所を置いてください' : '停留所があと 1 か所いります',
      body: s.mode == Mode.air
          ? '押した場所から、いちばん近い空港が入ります。'
          : '駅の近くを押すと、その駅になります。左上の虫めがねで、駅名から足すこともできます。',
      action: Wrap(
          spacing: Km1Space.sm,
          runSpacing: Km1Space.sm,
          alignment: WrapAlignment.center,
          children: [
            FilledButton(
                onPressed: onPick, child: const Text('見本か実在の路線を開く')),
            if (state.company.lines.length == 1 && !state.company.managed)
              OutlinedButton(
                  onPressed: () {
                    state.openCompany(state.data.sampleCompany);
                    WidgetsBinding.instance
                        .addPostFrameCallback((_) => onSample());
                  },
                  child: const Text('見本の会社を開く')),
          ]),
    );
  }
}

/// 主役の数字と、いつも見えていてほしいお金。
class _Headline extends StatelessWidget {
  const _Headline(this.state, this.r);
  final AtlasState state;
  final Result r;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final rail = state.now.mode == Mode.rail;
    final trust = state.data.model.reliability[state.now.mode]!;
    final old = state.before;
    final change = old == null ? 0 : (r.riders - old.riders).round();
    final money = old == null ? 0.0 : r.balanceYenPerYear - old.balanceYenPerYear;
    final small = Km1Text.caption1.copyWith(color: c.inkSecondary);
    String signed(num v, String text) => v > 0 ? '+$text' : text;
    Widget fact(String label, String value, [String? note]) => Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(label, style: small),
              Text(value, style: Km1Text.body1Strong.copyWith(color: c.ink)),
              if (note != null) Text(note, style: small),
            ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, size) =>
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topLeft,
            child: Km1Figure(
                label: '1 日の乗車（推計）', value: comma(r.riders), unit: '人'),
          ),
        ),
        const SizedBox(width: Km1Space.md),
        // 桁の多い金額は、幅の 6 割に収まるまで縮める
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: size.maxWidth * 0.6),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topRight,
            child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  fact(
                      '1 年の収支',
                      yenText(r.balanceYenPerYear),
                      money.abs() >= 1e4
                          ? '差 ${signed(money, yenText(money))}'
                          : null),
                  if (rail) ...[
                    const SizedBox(width: Km1Space.md),
                    fact('建設費', yenText(r.constructionOku * 1e8)),
                  ],
                ]),
          ),
        ),
      ])),
      Text(
        [
          if (change != 0) '変更前より ${signed(change, comma(change))}$nbsp人',
          if (r.demand > r.riders * 1.001)
            '定員いっぱい。乗りたい人は ${comma(r.demand)}$nbsp人'
          else
            '外れる幅の目安 ${rough(r.riders * trust.low)}〜'
                '${rough(r.riders * trust.high)}$nbsp人',
        ].join('・'),
        style: small,
      ),
      const SizedBox(height: Km1Space.xs),
    ]);
  }
}

class PanelHeading extends StatelessWidget {
  const PanelHeading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Km1Space.md),
        child: Semantics(
          header: true,
          child: Container(
            padding: const EdgeInsets.only(bottom: Km1Space.xs),
            decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(
                        color: context.km1.brandStroke, width: 2))),
            child: Text(text,
                style: Km1Text.subtitle2.copyWith(color: context.km1.ink)),
          ),
        ),
      );
}

/// 左に名前、右に値の 1 行。
class PanelFact extends StatelessWidget {
  const PanelFact(this.label, this.value, {super.key, this.note});
  final String label, value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Km1Space.sm),
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.strokeSubtle))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        () {
          final name = Text(label, style: Km1Text.body1.copyWith(color: c.ink));
          final number = Text(value,
              style: Km1Text.body1Strong.copyWith(
                  color: c.ink,
                  fontFeatures: const [FontFeature.tabularFigures()]));
          // 大きな文字では横に並ばないので、縦に並べる
          return MediaQuery.textScalerOf(context).scale(10) > 14
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [name, number])
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: name),
                  const SizedBox(width: Km1Space.md),
                  number,
                ]);
        }(),
        if (note != null)
          Text(note!,
              style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
      ]),
    );
  }
}

class _ResultTab extends StatelessWidget {
  const _ResultTab(this.state, this.r);
  final AtlasState state;
  final Result r;

  @override
  Widget build(BuildContext context) {
    final s = state.now;
    final rail = s.mode == Mode.rail;
    final trust = state.data.model.reliability[s.mode]!;
    final source = state.sameAsSource ? state.source : null;
    final similar = rail
        ? similarLines(state.data.existing, r.riders, r.lengthKm,
            exclude: s.line)
        : const <ExistingLine>[];
    final years = r.paybackYears;
    final mixed = s.stops.any((p) => p.structure != null);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (r.timetable.dropped > 0) ...[
        _Dropped(s, r),
        _groupGap,
      ],
      if (source != null) ...[
        PanelHeading('実績との比べ'),
        ..._againstSource(source),
        _groupGap,
      ],
      PanelHeading('使われ方'),
      PanelFact('輸送密度', '${comma(r.density)}$nbsp人/日',
          note: 'どの 1 km も、平均でこの人数が通ります'),
      PanelFact('最も混む区間の乗車率', '${comma(r.peakLoad * 100)}$nbsp%',
          note: s.mode == Mode.air ? '1 日の平均' : '朝のいちばん混む 1 時間の目安'),
      PanelFact('路線の長さ', '${r.lengthKm.toStringAsFixed(1)}${nbsp}km'),
      PanelFact('必要な車両',
          '${r.vehicles}$nbsp${switch (s.mode) { Mode.rail => '編成', Mode.bus => '台', Mode.air => '機' }}',
          note: 'ダイヤどおりに折り返して使い回したときの数。予備を含みません'),
      if (s.mode != Mode.air)
        PanelFact(
          '今ある鉄道 1 本でも行ける移動',
          '${comma(r.parallelRiders)}$nbsp人/日',
          note: r.parallelRiders < 1
              ? '並行する路線は見つかりません'
              : '乗車の ${(r.parallelRiders / math.max(1, r.riders) * 100).round()} %。'
                  '今の路線から移る人は、多くてもこの人数です',
        ),
      if (state.voicesFor(s, r) case final voices when voices.isNotEmpty) ...[
        _groupGap,
        PanelHeading('乗客の声'),
        VoiceList(voices.take(5).toList()),
      ],
      if (similar.isNotEmpty) ...[
        _groupGap,
        PanelHeading('乗車が近い実在の路線'),
        for (final l in similar)
          PanelFact(l.name, '${comma(l.riders)}$nbsp人/日',
              note: '約 ${l.lengthKm.round()} km・${l.stops.length} 駅、'
                  '2024 年度の乗降客数の半分'),
      ],
      if (s.stops.length > 2) ...[
        _groupGap,
        PanelHeading('乗る人が多い組み合わせ（両方向・1 日）'),
        for (final (i, j, v) in _topPairs(state.pairsOf(s, r)))
          PanelFact('${s.stops[i].name} 〜 ${s.stops[j].name}',
              '${comma(v)}$nbsp人'),
        const SizedBox(height: Km1Space.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
              onPressed: () => showPairs(context, state),
              child: const Text('すべての組み合わせを表で見る')),
        ),
      ],
      _groupGap,
      PanelHeading('お金'),
      PanelFact('運賃収入', '${yenText(r.revenueYen)}/日'),
      PanelFact('走らせる費用', '${yenText(r.operatingCostYen)}/日',
          note: switch (s.mode) {
            Mode.rail when mixed => '区間ごとの造りに合わせて計算'
                '（1 両 1 km あたり、地下は 1,093 円、ほかは 577 円）',
            Mode.rail => s.structure == Structure.tunnel
                ? '地下鉄 10 事業者の平均（1 両 1 km あたり 1,093 円）で計算'
                : '大手民鉄 15 社の平均（1 両 1 km あたり 577 円）で計算',
            Mode.bus => '乗合バスの平均（1 km あたり 604 円）で計算',
            Mode.air => '1 席 1 km あたり 13 円の仮置き',
          }),
      PanelFact('費用に対する収入',
          r.operatingCostYen <= 0
              ? '0$nbsp%'
              : '${comma(r.revenueYen / r.operatingCostYen * 100)}$nbsp%',
          note: '100 % より小さいと赤字です'),
      PanelFact('1 年の収支', '${yenText(r.balanceYenPerYear)}/年',
          note: '建設費を除く'),
      if (rail) ...[
        PanelFact('建設費', yenText(r.constructionOku * 1e8),
            note: mixed
                ? '区間ごとの造りの単価で合計'
                : s.okuPerKm == null
                ? '1 km あたり ${comma(s.structure.okuPerKm)} 億円'
                    '（${s.structure.basis}）'
                : '1 km あたり ${comma(s.okuPerKm!)} 億円（自分で決めた値）'),
        PanelFact(
            '建設費を収支で返す年数',
            r.constructionOku <= 0
                ? '建設費なし'
            : years == null
                ? '返せない（赤字）'
                : years > 999
                    ? '1,000$nbsp年以上'
                    : '${comma(years)}$nbsp年',
            note: '利子と補助金は含みません'),
      ],
      _groupGap,
      PanelHeading('区間ごとの人数と収支（両方向・1 日）'),
      CountBars(rows: [
        for (var i = 0; i < r.sectionRiders.length; i++)
          (
            '${s.stops[i].name} 〜 ${s.stops[i + 1].name}',
            r.sectionRiders[i],
            '${rail ? '${s.service.structureOf(i).label}・' : ''}'
                '${r.sectionKm[i].toStringAsFixed(1)}${nbsp}km・'
                '収入 ${yenText(r.sectionRevenueYen[i])}、'
                '費用 ${yenText(r.sectionCostYen[i])}'
                '${r.sectionCostYen[i] <= 0 ? '' : '（費用の ${comma(r.sectionRevenueYen[i] / r.sectionCostYen[i] * 100)}$nbsp%）'}',
          ),
      ]),
      const SizedBox(height: Km1Space.sm),
      Text('収入は、運賃を乗った距離で区間に分けたものです。',
          style: Km1Text.caption1.copyWith(color: context.km1.inkSecondary)),
      _groupGap,
      Km1Alert(
        status: Km1AlertStatus.warning,
        title: '目安として使ってください',
        body: '実在の ${trust.routes} 路線で、式に使わずに確かめた誤差は、'
            '真ん中の路線で ${trust.medianFactor.toStringAsFixed(1)} 倍です。'
            '外れる幅の目安には、8 割の路線が収まりました。'
            '${switch (s.mode) {
          Mode.rail => '新しい路線は、開業したあとの実績より多めに出やすい傾向があります。',
          Mode.bus => '東京・横浜・神戸の系統だけで確かめています。',
          Mode.air => '客の多い 37 路線だけで確かめています。',
        }}',
      ),
      if (rail) ...[
        const SizedBox(height: Km1Space.md),
        Km1Accordion(children: [
          Km1AccordionItem(
            title: '新しく開業した ${state.data.model.newLines.length} 路線で試した結果',
            child: _NewLines(state.data.model.newLines),
          ),
        ]),
      ],
    ]);
  }

  /// 人数の多い順に 5 組。
  static List<(int, int, double)> _topPairs(List<List<double>> pairs) {
    final all = [
      for (var i = 0; i < pairs.length; i++)
        for (var j = i + 1; j < pairs.length; j++) (i, j, pairs[i][j])
    ]..sort((a, b) => b.$3.compareTo(a.$3));
    return all.take(5).toList();
  }

  /// 実績がある駅だけで、推計と実績の合計を比べる。
  List<Widget> _againstSource(ExistingLine l) {
    var estimate = 0.0, actual = 0.0;
    for (final (i, v) in l.daily.indexed) {
      if (v == null) continue;
      estimate += r.stopUse[i];
      actual += v;
    }
    return [
      PanelFact('実績（2024 年度の乗降）', '${comma(actual)}$nbsp人/日'),
      PanelFact('推計の乗降', '${comma(estimate)}$nbsp人/日',
          note: '実績の ${(estimate / actual * 100).round()} %。'
              '${l.known} 駅の合計。便数などの条件は仮の値で、'
              'この路線は式を作るときにも使っています'),
    ];
  }
}

/// 2001 年からあとに開業した路線を、その路線を知らない状態で推計した結果。
class _NewLines extends StatelessWidget {
  const _NewLines(this.lines);
  final List<NewLine> lines;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            'その路線を式に入れずに推計し、2024 年度の乗降客数と比べました。'
            '1.0 倍がぴったりです。',
            style: Km1Text.body1.copyWith(color: context.km1.inkSecondary)),
        for (final l in lines)
          PanelFact(l.name, '${(l.estimate / l.actual).toStringAsFixed(1)}$nbsp倍',
              note: '${l.year} 年開業。推計 ${comma(l.estimate)}、'
                  '実績 ${comma(l.actual)}$nbsp人/日'),
      ]);
}

class _ServiceTab extends StatelessWidget {
  const _ServiceTab(this.state);
  final AtlasState state;

  @override
  Widget build(BuildContext context) {
    final s = state.now;
    final air = s.mode == Mode.air, rail = s.mode == Mode.rail;
    final own = s.stops.where((p) => p.structure != null).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _choice<Mode>(context, '交通機関', s.mode,
          [for (final m in Mode.values) (m, m.label)], state.setMode),
      if (rail) ...[
        _gap,
        _choice<Structure>(
            context,
            '造り',
            s.structure,
            [
              for (final t in Scenario.structuresOf(s.mode)) (t, t.label)
            ],
            (t) => state.edit(s.copyWith(structure: t, okuPerKm: () => null))),
        if (s.stops.length > 1) ...[
          const SizedBox(height: Km1Space.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: () => showSections(context, state),
              child: Text(own == 0 ? '区間ごとに造りを変える' : '区間ごとの造り（$own 区間を変更中）'),
            ),
          ),
        ],
      ],
      if (rail) ...[
        _gap,
        Km1SettingRow(
          title: '今ある線路に沿わせる',
          description: '同じ路線の駅どうしを、線路の形と長さで結びます。自分で曲げた区間は、曲げた形のままです',
          switchValue: s.follow,
          onSwitch: (v) => state.edit(s.copyWith(follow: v)),
        ),
      ],
      _gap,
      _slider(rail || s.mode == Mode.bus ? '初乗りの運賃' : '運賃',
          '${comma(s.fare)}$nbsp円', s.fare, 0, air ? 60000 : rail ? 2000 : 1000,
          air ? 500 : 10, (v) => s.copyWith(fare: v)),
      if (!air)
        _slider('1 km ごとに足す運賃', '${s.farePerKm.round()}$nbsp円',
            s.farePerKm, 0, 60, 1, (v) => s.copyWith(farePerKm: v)),
      if (s.stops.length > 1) ...[
        FareChart(points: _fareCurve(), fare: s.fare),
        const SizedBox(height: Km1Space.sm),
        Text('運賃と 1 日の収入。客の増減は、日本の鉄道とバスで調べられた値に合わせた目安です。',
            style:
                Km1Text.caption1.copyWith(color: context.km1.inkSecondary)),
        _gap,
      ],
      if (s.hand != null)
        Padding(
          padding: const EdgeInsets.only(bottom: Km1Space.md),
          child: Km1Field(
            label: '便数（片道・1 日）  ${s.trips}$nbsp本',
            child: Text('手で直したダイヤの本数です。「ダイヤ」の画面で変えられます。',
                style:
                    Km1Text.body1.copyWith(color: context.km1.inkSecondary)),
          ),
        )
      else _slider(
          '便数（片道・1 日）',
          '${s.trips}$nbsp本（約 ${comma(18 * 60 / s.trips)}$nbsp分おき）',
          s.trips.toDouble(), 1,
          air ? 100 : rail ? 400 : 200, 1, (v) => s.copyWith(trips: v.round())),
      if (s.design == null) _slider('1 本の定員', '${comma(s.seats)}$nbsp人', s.seats.toDouble(),
          rail ? 50 : 10, air ? 500 : rail ? 3000 : 200, rail ? 50 : 10,
          (v) => s.copyWith(seats: v.round())),
      DesignCard(state),
      _gap,
      _slider('平均の速さ（停車を含む）', '${s.speed.round()}${nbsp}km/h', s.speed, air ? 200 : 5,
          air ? 900 : rail ? 300 : 80, air ? 10 : 1,
          (v) => s.copyWith(speed: v)),
      if (rail) ...[
        _slider(
            '建設費（1 km あたり）',
            '${comma(s.okuPerKm ?? s.structure.okuPerKm)}$nbsp億円',
            s.okuPerKm ?? s.structure.okuPerKm,
            0, 1000, 1, (v) => s.copyWith(okuPerKm: () => v)),
        if (s.okuPerKm != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => state.edit(s.copyWith(okuPerKm: () => null)),
              child: Text('目安の ${comma(s.structure.okuPerKm)} 億円に戻す'),
            ),
          ),
      ],
    ]);
  }

  List<(double, double)> _fareCurve() {
    final s = state.now;
    final top = switch (s.mode) {
      Mode.rail => math.max(1000.0, s.fare * 2),
      Mode.bus => math.max(1000.0, s.fare * 2),
      Mode.air => math.max(40000.0, s.fare * 2),
    };
    return [
      for (var i = 0; i <= 40; i++)
        (
          top * i / 40,
          state.resultOf(s.copyWith(fare: top * i / 40))!.revenueYen
        )
    ];
  }

  Widget _choice<T>(BuildContext context, String label, T value,
          List<(T, String)> options, ValueChanged<T> onChanged) =>
      Km1Field(
        label: label,
        child: Align(
          alignment: Alignment.centerLeft,
          // KM1 v1.7.0 では、選んだ項目にマウスを乗せると地が明るくなり、
          // 白い字が読めなくなる。直るまでは、乗せたときの色を付けない
          child: Theme(
            data: Theme.of(context).copyWith(hoverColor: Colors.transparent),
            child: Km1Segmented<T>(
              label: label,
              value: value,
              options: [
                for (final (v, text) in options) Km1SegmentOption(v, text)
              ],
              onChanged: onChanged,
            ),
          ),
        ),
      );

  Widget _slider(String label, String text, double value, double min,
          double max, double step, Scenario Function(double) next) =>
      Km1Field(
        label: '$label  $text',
        child: Slider(
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: ((max - min) / step).round(),
          semanticFormatterCallback: (_) => text,
          onChangeStart: (_) => state.checkpoint(),
          onChanged: (v) => state.edit(next(v), merge: true),
        ),
      );
}

/// 線路が足りず、頼んだ本数を走らせられないとき。
class _Dropped extends StatelessWidget {
  const _Dropped(this.s, this.r);
  final Scenario s;
  final Result r;

  @override
  Widget build(BuildContext context) => Km1Alert(
        status: Km1AlertStatus.warning,
        title: '1 日 ${s.trips} 本のうち、走れるのは約 ${comma(r.timetable.trips)} 本です',
        body: s.single
            ? '単線で、向かい合う列車の行き違いが間に合いません。複線にするか、待避できる停留所を増やすか、本数を減らしてください。'
            : '鉄道は 2 分おきより短くは走れません。本数を減らして、1 本の定員を増やしてください。',
      );
}

class _TimetableTab extends StatelessWidget {
  const _TimetableTab(this.state, this.r);
  final AtlasState state;
  final Result r;

  @override
  Widget build(BuildContext context) {
    final s = state.now;
    final rail = s.mode == Mode.rail;
    final middle = s.stops.length > 2;
    final passed = s.stops.where((p) => p.local).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (r.timetable.dropped > 0) ...[_Dropped(s, r), _gap],
      TimetableEditor(state, r),
      _groupGap,
      const PanelHeading('ダイヤの要点'),
      for (final (label, value, note) in timetableFacts(s, r))
        PanelFact(label, value, note: note),
      _groupGap,
      if (rail) ...[
        Km1Field(
          label: '線路の数',
          child: Align(
            alignment: Alignment.centerLeft,
            child: Theme(
              data: Theme.of(context).copyWith(hoverColor: Colors.transparent),
              child: Km1Segmented<bool>(
                label: '線路の数',
                value: s.single,
                options: const [
                  Km1SegmentOption(false, '複線'),
                  Km1SegmentOption(true, '単線'),
                ],
                onChanged: (v) => state.edit(s.copyWith(single: v)),
              ),
            ),
          ),
        ),
        const SizedBox(height: Km1Space.xs),
        Text('単線は建設費が 15 % 安くなりますが、停留所でしか行き違えません。',
            style:
                Km1Text.caption1.copyWith(color: context.km1.inkSecondary)),
        _gap,
      ],
      if (s.mode != Mode.air && middle) ...[
        if (s.hand == null) Km1Field(
          label: '急行の本数（片道・1 日の ${s.trips} 本のうち）  '
              '${math.min(s.express, s.trips)}$nbsp本',
          child: Slider(
            value: math.min(s.express, s.trips).toDouble(),
            max: s.trips.toDouble(),
            divisions: s.trips,
            semanticFormatterCallback: (v) => '${v.round()} 本',
            onChangeStart: (_) => state.checkpoint(),
            onChanged: (v) => state.setExpress(v.round(), merge: true),
          ),
        ),
        const SizedBox(height: Km1Space.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: () => showStopKinds(context, state),
            child: Text(s.express > 0 || passed > 0
                ? '急行の停車と待避（$passed か所を通過）'
                : '急行の停車と待避を選ぶ'),
          ),
        ),
      ],
      _groupGap,
      const PanelHeading('車両の受け持ち'),
      UnitChart(state, r),
      _groupGap,
      const PanelHeading('時刻表'),
      StopTimes(stops: s.stops, table: r.timetable),
    ]);
  }
}

class _StopsTab extends StatelessWidget {
  const _StopsTab(this.state, this.r);
  final AtlasState state;
  final Result? r;

  @override
  Widget build(BuildContext context) {
    final stops = state.now.stops;
    if (stops.isEmpty) return const SizedBox();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Km1ListSectionHeader(title: '乗り降り（1 日・推計）', count: stops.length),
      for (final (i, s) in stops.indexed)
        Km1ListItem(
          time: '${i + 1}',
          title: s.name,
          description: r == null || i == 0
              ? null
              : '前から ${r!.sectionKm[i - 1].toStringAsFixed(1)} km',
          meta: r == null ? null : '${comma(r!.stopUse[i])}$nbsp人',
          onTap: () => showStop(context, state, i),
        ),
      const SizedBox(height: Km1Space.sm),
      Text('押すと、名前・場所・順番を変えられます。地図では、丸を動かすか、線を押して途中に足せます。'
          '「引く」のときに線の途中の小さな四角を動かすと、線が曲がります。',
          style: Km1Text.caption1.copyWith(color: context.km1.inkSecondary)),
    ]);
  }
}

class _SavedTab extends StatefulWidget {
  const _SavedTab(this.state, this.onPicked);
  final AtlasState state;
  final VoidCallback onPicked;

  @override
  State<_SavedTab> createState() => _SavedTabState();
}

class _SavedTabState extends State<_SavedTab> {
  late final _name = TextEditingController(text: widget.state.now.name);
  String? _error, _done;

  AtlasState get state => widget.state;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _tell(String text) => setState(() {
        _done = text;
        _error = null;
      });

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty || state.now.stops.length < 2) {
      setState(() {
        _done = null;
        _error = name.isEmpty ? '路線の名前を入れてください' : '停留所を 2 か所以上置いてから保存してください';
      });
      return;
    }
    state.save(name);
    _tell('「$name」を保存しました');
  }

  Future<void> _write(String name, String type, String text) async {
    try {
      await XFile.fromData(Uint8List.fromList(utf8.encode(text)),
              name: name, mimeType: type)
          .saveTo(name);
      if (mounted) _tell('$name を書き出しました');
    } catch (e) {
      if (mounted) setState(() => _error = '書き出せませんでした。$e');
    }
  }

  Future<void> _read() async {
    try {
      final file = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: '路線アトラス', extensions: ['json'])
      ]);
      if (file == null) return;
      final text = await file.readAsString();
      final company = AtlasState.companyIn(text);
      if (company != null) {
        if (!mounted) return;
        if (state.hasOwn &&
            !await askFirst(
                context,
                'ファイルの会社に入れ替えますか？',
                'いまの会社の路線と決算は消えます。残すときは、先に「会社を書き出す」を押してください。',
                '入れ替える')) {
          return;
        }
        state.openCompany(company);
        widget.onPicked();
        return;
      }
      final n = state.importJson(text);
      if (mounted) _tell('$n 路線を読み込みました');
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = '読み込めませんでした。${e.message}');
    } catch (e) {
      if (mounted) setState(() => _error = '読み込めませんでした。$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final picked = [
      for (final s in state.saved)
        if (state.compared.contains(s.name) && s.stops.length > 1) s
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (state.storageFailed) ...[
        const Km1Alert(
          status: Km1AlertStatus.warning,
          title: 'このブラウザには保存できません',
          body: '閉じると消えます。残すときはファイルに書き出してください。',
        ),
        _gap,
      ],
      Km1Field(
        label: 'この路線の名前',
        hint: '同じ名前で保存すると、上書きします',
        error: _error,
        child: Row(children: [
          Expanded(
              child:
                  TextField(controller: _name, onSubmitted: (_) => _save())),
          const SizedBox(width: Km1Space.sm),
          FilledButton(onPressed: _save, child: const Text('保存')),
        ]),
      ),
      if (_done != null) ...[
        _gap,
        Km1Alert(
            status: Km1AlertStatus.success,
            title: _done!,
            onClose: () => setState(() => _done = null)),
      ],
      _groupGap,
      Km1ListSectionHeader(title: '保存した路線', count: state.saved.length),
      if (state.saved.isEmpty)
        const Km1EmptyState(
            title: '保存した路線はありません',
            body: '2 つ以上保存すると、横に並べて比べられます。')
      else
        for (final s in [...state.saved])
          Km1ListItem(
            title: s.name,
            description: '${s.mode.label}・停留所 ${s.stops.length} か所',
            selectable: true,
            selected: state.compared.contains(s.name),
            onSelectedChanged: (v) => state.compared.length >= 4 && v
                ? _tell('比べられるのは 4 つまでです')
                : state.toggleCompared(s.name, v),
            onTap: () {
              state.open(s);
              _name.text = s.name;
              widget.onPicked();
            },
            trailing: IconButton(
              tooltip: '${s.name} を削除',
              onPressed: () => state.deleteSaved(s),
              icon: const Km1BIcon(Km1BIconName.delete, inherit: true),
            ),
          ),
      if (state.saved.length > 1 && picked.length < 2)
        Padding(
          padding: const EdgeInsets.only(top: Km1Space.sm),
          child: Text('比べる路線に、左の印を 2 つ以上付けてください。',
              style: Km1Text.caption1
                  .copyWith(color: context.km1.inkSecondary)),
        ),
      if (picked.length > 1) ...[_groupGap, _compare(picked)],
      _groupGap,
      PanelHeading('持ち出す'),
      Wrap(spacing: Km1Space.sm, runSpacing: Km1Space.sm, children: [
        OutlinedButton(
            onPressed: () => _write('route-atlas.csv', 'text/csv', state.exportCsv()),
            child: const Text('CSV に書き出す')),
        OutlinedButton(
            onPressed: () => _write(
                'route-atlas.json', 'application/json', state.exportJson()),
            child: const Text('JSON に書き出す')),
        OutlinedButton(
            onPressed: () => _write('route-atlas-company.json',
                'application/json', state.exportCompany()),
            child: const Text('会社を書き出す')),
        OutlinedButton(
            onPressed: _read, child: const Text('JSON を読み込む')),
      ]),
      const SizedBox(height: Km1Space.sm),
      Text('CSV と JSON は、保存した路線すべてです。まだ保存がなければ、いまの路線だけです。会社のファイルには、全路線・資金・決算が入ります。',
          style: Km1Text.caption1.copyWith(color: context.km1.inkSecondary)),
    ]);
  }

  Widget _compare(List<Scenario> items) {
    final rs = [for (final s in items) state.resultOf(s)!];
    List<Object?> of(Object? Function(Scenario, Result) f) =>
        [for (var i = 0; i < items.length; i++) f(items[i], rs[i])];
    return Km1CompareTable(
      items: [
        for (final s in items) Km1CompareItem(name: s.name, sub: s.mode.label)
      ],
      onRemove: (i) => state.toggleCompared(items[i].name, false),
      sections: [
        Km1CompareSection(title: '人数（推計）', rows: [
          Km1CompareRow(
              label: '1 日の乗車', unit: '人', best: Km1Best.max, bars: true,
              values: of((_, r) => r.riders.round())),
          Km1CompareRow(
              label: '輸送密度', unit: '人/日', best: Km1Best.max,
              values: of((_, r) => r.density.round())),
          Km1CompareRow(
              label: '混雑', unit: '%',
              values: of((_, r) => (r.peakLoad * 100).round())),
        ]),
        Km1CompareSection(title: 'お金', rows: [
          Km1CompareRow(
              label: '1 年の収支',
              values: of((_, r) => yenText(r.balanceYenPerYear))),
          Km1CompareRow(
              label: '建設費', unit: '億円', best: Km1Best.min,
              values: of((s, r) =>
                  s.mode == Mode.rail ? r.constructionOku.round() : null)),
          Km1CompareRow(
              label: '返す年数',
              values: of((s, r) => s.mode != Mode.rail
                  ? null
                  : r.paybackYears == null
                      ? '返せない'
                      : '${comma(r.paybackYears!)}$nbsp年')),
        ]),
        Km1CompareSection(title: '条件', rows: [
          Km1CompareRow(
              label: '長さ', values: of((_, r) => '${r.lengthKm.toStringAsFixed(1)}${nbsp}km')),
          Km1CompareRow(
              label: '造り',
              values: of((s, _) => s.stops.any((p) => p.structure != null)
                  ? '区間ごと'
                  : s.structure.label)),
          Km1CompareRow(label: '運賃', unit: '円', values: of((s, _) => s.fare.round())),
          Km1CompareRow(label: '便数', unit: '本', values: of((s, _) => s.trips)),
          Km1CompareRow(label: '定員', unit: '人', values: of((s, _) => s.seats)),
          Km1CompareRow(label: '速さ', unit: 'km/h', values: of((s, _) => s.speed.round())),
          Km1CompareRow(
              label: '線路',
              values: of((s, _) => s.mode != Mode.rail
                  ? null
                  : s.single
                      ? '単線'
                      : '複線')),
        ]),
      ],
    );
  }
}

class _Sources extends StatelessWidget {
  const _Sources();

  @override
  Widget build(BuildContext context) => Text(
        '出典：総務省統計局「令和2年国勢調査」「令和3年経済センサス‐活動調査」、国土交通省「国土数値情報（駅別乗降客数・鉄道・空港）」'
        '「空港管理状況調書」「航空輸送統計」「鉄道統計年報」「一般乗合バス事業の収支状況」、'
        '東京都・横浜市・神戸市の交通局の系統別の実績。いずれも加工して作成。',
        style: Km1Text.caption1.copyWith(color: context.km1.inkSecondary),
      );
}
