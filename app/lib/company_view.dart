import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'atlas_state.dart';
import 'format.dart';
import 'map_view.dart';
import 'panel.dart';
import 'voices_view.dart';

/// 会社の画面の上に固定する、合計の数字と、月を進める操作。
class CompanyHeadline extends StatelessWidget {
  const CompanyHeadline(this.state, {super.key});
  final AtlasState state;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final co = state.company;
    final small = Km1Text.caption1.copyWith(color: c.inkSecondary);
    final riders = state.operating
        .fold(0.0, (a, o) => a + o.riders);
    final balance =
        state.operating.fold(0.0, (a, o) => a + o.balancePerYear);
    final stuck = co.pending != null || co.bankrupt;
    Widget fact(String label, String value, {bool alarm = false}) => Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(label, style: small),
              Text(value,
                  style: Km1Text.body1Strong
                      .copyWith(color: alarm ? c.dangerInk : c.ink)),
            ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(
        builder: (context, size) =>
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.topLeft,
              child: Km1Figure(
                  label: '全路線の 1 日の乗車（推計）',
                  value: comma(riders),
                  unit: '人'),
            ),
          ),
          const SizedBox(width: Km1Space.md),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: size.maxWidth * 0.55),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.topRight,
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    fact('1 年の収支', yenText(balance)),
                    if (co.managed) ...[
                      const SizedBox(width: Km1Space.md),
                      fact(co.cash < 0 ? '借り入れ' : '資金',
                          yenText(co.cash.abs()),
                          alarm: co.cash < 0),
                    ],
                  ]),
            ),
          ),
        ]),
      ),
      if (co.managed)
        Padding(
          padding: const EdgeInsets.only(top: Km1Space.xs),
          child: Wrap(
              spacing: Km1Space.sm,
              runSpacing: Km1Space.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${co.year} 年 ${co.monthOfYear} 月',
                    style: Km1Text.body1Strong.copyWith(color: c.ink)),
                FilledButton(
                    onPressed: stuck ? null : () => state.advance(1),
                    child: const Text('1 か月進める')),
                OutlinedButton(
                    onPressed: stuck ? null : () => state.advance(12),
                    child: const Text('1 年進める')),
                if (stuck)
                  Text(co.bankrupt ? '倒産しました' : '出来事への対応を選んでください',
                      style: small.copyWith(color: c.dangerInk)),
              ]),
        ),
      const SizedBox(height: Km1Space.sm),
    ]);
  }
}

/// 会社の画面。路線の一覧、乗り継ぎ、決算、目標。
class CompanyPage extends StatefulWidget {
  const CompanyPage(this.state, {super.key, required this.onPicked});
  final AtlasState state;
  final VoidCallback onPicked;

  @override
  State<CompanyPage> createState() => _CompanyPageState();
}

class _CompanyPageState extends State<CompanyPage> {
  late final _name = TextEditingController(text: widget.state.company.name);

  AtlasState get state => widget.state;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _later() => WidgetsBinding.instance
      .addPostFrameCallback((_) => widget.onPicked());

  Future<void> _sample() async {
    if (state.hasOwn) {
      final ok = await askFirst(context, '見本の会社に入れ替えますか？',
          'いまの会社の路線と決算は消えます。残すときは、先に「保存・比較」から書き出してください。', '入れ替える');
      if (!ok) return;
    }
    state.openCompany(state.data.sampleCompany);
    _name.text = state.company.name;
    _later();
  }

  Future<void> _manage() async {
    final picked = await showKm1BottomSheet<(double, double, Difficulty)>(
        context: context, title: '経営を始める', builder: (_) => const _StartForm());
    if (picked == null) return;
    state.startManaging(cash: picked.$1, publicShare: picked.$2, difficulty: picked.$3);
  }

  Future<void> _free() async {
    if (await askFirst(context, '自由に引くモードに戻しますか？',
        '資金・年月・決算の記録は消えます。路線は残ります。', '戻す')) {
      state.stopManaging();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final co = state.company;
    final by = {for (final o in state.operating) o.index: o};
    final plans = [
      for (final l in co.lines)
        co.running(l) ?? (l.draft.stops.length > 1 ? l.draft : null)
    ];
    final transfers = transfersOf(plans);
    final gap = const SizedBox(height: Km1Space.xxxl);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (state.companyError != null) ...[
        Km1Alert(status: Km1AlertStatus.warning, title: state.companyError!),
        const SizedBox(height: Km1Space.lg),
      ],
      if (co.managed) ..._news(context),
      Km1ListSectionHeader(
          title: '路線（1 日の乗車と、1 年の収支）', count: co.lines.length),
      for (final (i, l) in co.lines.indexed)
        Km1ListItem(
          leading: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                  color: lineColor(i),
                  borderRadius: BorderRadius.circular(Km1Radius.md),
                  border: Border.all(color: c.surface))),
          title: lineName(l.draft, i),
          description: _status(i, l, by[i]),
          meta: by[i] == null
              ? null
              : '${comma(by[i]!.riders)}$nbsp人',
          onTap: () {
            state.select(i);
            _later();
          },
          trailing: IconButton(
            tooltip: '${lineName(l.draft, i)} をなくす',
            onPressed: () async {
              if (l.draft.stops.isEmpty ||
                  await askFirst(
                      context,
                      '「${lineName(l.draft, i)}」をなくしますか？',
                      l.open == null
                          ? '会社からこの路線が消えます。'
                          : '廃線になり、払った建設費と車両の代金は戻りません。',
                      'なくす')) {
                state.removeLine(i);
              }
            },
            icon: const Km1BIcon(Km1BIconName.delete, inherit: true),
          ),
        ),
      const SizedBox(height: Km1Space.sm),
      Wrap(spacing: Km1Space.sm, runSpacing: Km1Space.sm, children: [
        FilledButton(
            onPressed: state.full ? null : state.addLine,
            child: const Text('路線を足す')),
        OutlinedButton(
            onPressed: _sample, child: const Text('見本の会社を開く')),
      ]),
      if (state.full)
        Padding(
          padding: const EdgeInsets.only(top: Km1Space.sm),
          child: Text('路線は ${Company.maxLines} 本までです。',
              style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
        ),
      gap,
      ..._voices(),
      const PanelHeading('乗り継ぎ'),
      if (transfers.isEmpty)
        Text('違う路線の停留所を 500 m 以内（空港は 1.5 km 以内）に置くと、乗り継ぎ駅になります。',
            style: Km1Text.body1.copyWith(color: c.inkSecondary))
      else ...[
        for (final t in transfers)
          PanelFact(
              t.name,
              [for (final m in Mode.values)
                if (t.lines.any((i) => plans[i]!.mode == m)) m.label].join('・'),
              note: [for (final i in t.lines) lineName(co.lines[i].draft, i)]
                  .join('、')),
        const SizedBox(height: Km1Space.sm),
        Text(_linkText(by),
            style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
      ],
      gap,
      if (co.managed) ...[
        const PanelHeading('決算'),
        ..._accounts(context),
        gap,
        const PanelHeading('自治体の支援'),
        ..._supports(context, by),
        gap,
        const PanelHeading('目標'),
        for (final (text, done) in goalsOf(state, transfers))
          Semantics(
            label: '$text、${done ? '達成' : 'まだ'}',
            child: ExcludeSemantics(
                child: PanelFact(text, done ? '達成' : 'まだ')),
          ),
        gap,
      ],
      const PanelHeading('会社'),
      Km1Field(
        label: '会社の名前',
        child: TextField(
            controller: _name, maxLength: 40, onChanged: state.renameCompany),
      ),
      const SizedBox(height: Km1Space.md),
      if (co.managed) ...[
        Text(
            '建設費のうち、国や自治体が持つ割合は ${(co.publicShare * 100).round()} % です。'
            '難しさは「${co.difficulty.label}」で、'
            '借り入れには年 ${(co.difficulty.interest * 100).toStringAsFixed(1)} % の利子がかかります。'
            '借りられるのは ${yenText(co.creditLimit)} までです。',
            style: Km1Text.body1.copyWith(color: c.inkSecondary)),
        const SizedBox(height: Km1Space.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
              onPressed: _free, child: const Text('自由に引くモードに戻す')),
        ),
      ] else ...[
        Text(
            'いまは、お金も工期もかからず、引いた路線がすぐ走ります。'
            '経営を始めると、資金のある 2027 年 4 月からの出発になり、'
            '引いてある路線は着工前の計画として残ります。',
            style: Km1Text.body1.copyWith(color: c.inkSecondary)),
        const SizedBox(height: Km1Space.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
              onPressed: _manage, child: const Text('経営を始める')),
        ),
      ],
    ]);
  }

  String _status(int i, CompanyLine l, Operating? o) {
    final co = state.company;
    final s = co.running(l) ?? l.draft;
    final what = '${s.mode.label}・停留所 ${s.stops.length} か所';
    if (s.stops.length < 2) return '${s.mode.label}・まだ引いていません';
    if (co.managed && l.open == null) return '$what・着工前';
    if (o == null) return '$what・工事中、あと ${l.readyMonth - co.month} か月';
    return '$what・年 ${yenText(o.balancePerYear)}'
        '${co.hasSupport(l) ? '・${l.support!.kind.label}' : ''}'
        '${co.managed && l.changed ? '・未反映の変更あり' : ''}';
  }

  /// つながりで増えた人数。
  String _linkText(Map<int, Operating> by) {
    final gain = {for (final m in Mode.values) m: 0.0};
    for (final o in by.values) {
      gain.update(
          o.scenario.mode,
          (v) =>
              v +
              (o.result.riders - state.resultOf(o.scenario)!.riders) * o.rate);
    }
    return 'つながりで増えた人は、1 日に'
        '${[for (final m in Mode.values) '${m.label} ${comma(gain[m]!)}$nbsp人'].join('、')}です。'
        '鉄道の駅を使う人の 8 %、空港を使う人の 50 % が乗り継ぐとして数え、'
        '今ある駅が近くにない所ほど、増える割合を大きくしています。';
  }

  String _when(int month) {
    final at = Company(month: month);
    return '${at.year} 年 ${at.monthOfYear} 月';
  }

  /// 全路線の声のうち、困っている人の多い 3 つと、ほめる声 1 つ。
  List<Widget> _voices() {
    final all = [
      for (final o in state.operating)
        for (final v in state.voicesFor(o.scenario, o.result, rate: o.rate))
          (lineName(o.scenario, o.index), v)
    ]..sort((a, b) => b.$2.people.compareTo(a.$2.people));
    final some = [
      ...all.where((v) => !v.$2.happy).take(3),
      ...all.where((v) => v.$2.happy).take(1),
    ];
    if (some.isEmpty) return const [];
    return [
      const PanelHeading('乗客の声'),
      VoiceList([for (final (_, v) in some) v],
          lines: [for (final (name, _) in some) name]),
      const SizedBox(height: Km1Space.xxxl),
    ];
  }

  /// 選ぶ出来事、借り入れの警告、これまでの知らせ。
  List<Widget> _news(BuildContext context) {
    final c = context.km1;
    final co = state.company;
    final e = co.pending;
    const space = SizedBox(height: Km1Space.lg);
    return [
      if (co.bankrupt) ...[
        const Km1Alert(
            status: Km1AlertStatus.danger,
            title: '会社が倒産しました',
            body: '借り入れが上限を超えたまま 1 年たちました。'
                '「自由に引くモードに戻す」を押すと、路線を残してやり直せます。'),
        space,
      ] else if (co.strained > 0) ...[
        Km1Alert(
            status: Km1AlertStatus.warning,
            title: '借り入れが上限を超えています',
            body: 'あと ${Company.strainLimit - co.strained} か月のうちに '
                '${yenText(co.creditLimit)} 以下に減らさないと、倒産します。'),
        space,
      ],
      if (e != null) ...[
        Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.all(Km1Space.lg),
            decoration: BoxDecoration(
                border: Border.all(color: c.brandStroke, width: 2),
                borderRadius: BorderRadius.circular(Km1Radius.md)),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e.kind.title,
                  style: Km1Text.body1Strong.copyWith(color: c.ink)),
              const SizedBox(height: Km1Space.xs),
              Text(co.describe(e), style: Km1Text.body1.copyWith(color: c.ink)),
              const SizedBox(height: Km1Space.md),
              Wrap(spacing: Km1Space.sm, runSpacing: Km1Space.sm, children: [
                FilledButton(
                    onPressed: () => state.resolve(0),
                    child: Text('${e.kind.choices[0]}'
                        '${e.amount > 0 ? '（${yenText(e.amount)}）' : ''}')),
                OutlinedButton(
                    onPressed: () => state.resolve(1),
                    child: Text(e.kind.choices[1])),
              ]),
            ]),
          ),
        ),
        space,
      ],
      if (co.news.isNotEmpty) ...[
        const PanelHeading('知らせ'),
        for (final (month, text) in co.news.reversed.take(4))
          Padding(
            padding: const EdgeInsets.only(bottom: Km1Space.sm),
            child: Text.rich(TextSpan(children: [
              TextSpan(
                  text: '${_when(month)}　',
                  style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
              TextSpan(
                  text: text, style: Km1Text.body1.copyWith(color: c.ink)),
            ])),
          ),
        for (final e in co.effects)
          if (e.until > co.month)
            PanelFact(
                e.label,
                [
                  if (e.riders != 1) '客 ${_percent(e.riders)}',
                  if (e.cost != 1) '費用 ${_percent(e.cost)}',
                ].join('、'),
                note: 'あと ${e.until - co.month} か月'),
        const SizedBox(height: Km1Space.lg),
      ],
    ];
  }

  String _percent(double rate) =>
      '${rate > 1 ? '+' : '−'}${((rate - 1).abs() * 100).round()} %';

  List<Widget> _supports(BuildContext context, Map<int, Operating> by) {
    final c = context.km1;
    final co = state.company;
    final quiet = Km1Text.body1.copyWith(color: c.inkSecondary);
    final rows = <Widget>[];
    for (final (i, l) in co.lines.indexed) {
      final o = by[i];
      if (o == null) continue;
      final (kinds, why) = co.offersFor(l, o.result);
      final name = lineName(l.draft, i);
      if (co.hasSupport(l)) {
        rows.add(PanelFact(name, l.support!.kind.label,
            note: 'あと ${l.support!.until - co.month} か月。'
                '便数は ${l.support!.trips} 本より減らせません'));
      } else if (l.talk case (final kind, final at)) {
        rows.add(PanelFact(name, '協議中',
            note: '${kind.label}。あと ${at - co.month} か月で決まります'));
      } else if (kinds.isNotEmpty) {
        rows.addAll([
          PanelFact(name, '年 ${yenText(o.balancePerYear)}',
              note: '協議に $talkMonths か月かかり、決まると便数を減らせなくなります'),
          for (final k in kinds)
            Padding(
              padding: const EdgeInsets.only(bottom: Km1Space.sm),
              child: Row(children: [
                Expanded(child: Text(k.body, style: quiet)),
                const SizedBox(width: Km1Space.sm),
                OutlinedButton(
                    onPressed: () => state.talk(i, k),
                    child: Text('${k.label}を相談')),
              ]),
            ),
        ]);
      } else if (o.balancePerYear < 0 && why != null) {
        rows.add(PanelFact(name, '年 ${yenText(o.balancePerYear)}', note: why));
      }
    }
    if (rows.isNotEmpty) return rows;
    return [
      Text(
          '赤字の路線が出ると、ここから自治体に相談できます。'
          '鉄道は輸送密度が 1 日 4,000 人より少ない路線、バスは赤字の路線が対象です。',
          style: quiet),
    ];
  }

  List<Widget> _accounts(BuildContext context) {
    final c = context.km1;
    final co = state.company;
    final log = co.history;
    if (log.isEmpty) {
      return [
        Text('月を進めると、ここに毎月の決算が出ます。',
            style: Km1Text.body1.copyWith(color: c.inkSecondary)),
      ];
    }
    final last = log.last;
    final year = log.length > 12 ? log.sublist(log.length - 12) : log;
    double sum(double Function(MonthRecord) f) =>
        year.fold(0.0, (a, h) => a + f(h));
    final label = year.length < 12 ? '始めてから ${year.length} か月' : '直近 12 か月';
    return [
      CashChart(log),
      const SizedBox(height: Km1Space.md),
      PanelFact('先月の損益', yenText(last.profit)),
      PanelFact('$label の収入', yenText(sum((h) => h.revenue))),
      PanelFact('$label の走らせる費用', yenText(sum((h) => h.operating))),
      if (sum((h) => h.support) > 0)
        PanelFact('$label の補填', yenText(sum((h) => h.support))),
      PanelFact('$label の利子', yenText(sum((h) => h.interest))),
      if (sum((h) => h.special) > 0)
        PanelFact('$label に出来事で払った額', yenText(sum((h) => h.special))),
      PanelFact('$label の損益', yenText(sum((h) => h.profit)),
          note: '建設費と車両の代金を除く'),
      PanelFact('$label に払った建設費と車両の代金',
          yenText(sum((h) => h.invested) + co.invested)),
    ];
  }
}

/// 経営の目標と、達成しているか。
List<(String, bool)> goalsOf(AtlasState state, List<Transfer> transfers) {
  final co = state.company;
  final on = state.operating;
  final log = co.history;
  final year = log.length >= 12 ? log.sublist(log.length - 12) : null;
  final riders = on.fold(0.0, (a, o) => a + o.riders);
  // 乗り継ぎでつながっている路線のまとまり
  var groups = [for (final o in on) {o.index}];
  for (final t in transfers) {
    final hit = [
      for (final g in groups)
        if (g.any(t.lines.contains)) g
    ];
    groups = [
      for (final g in groups)
        if (!hit.contains(g)) g,
      if (hit.isNotEmpty) hit.reduce((a, b) => a.union(b)),
    ];
  }
  return [
    ('最初の路線を開業する', on.isNotEmpty),
    (
      '1 年の損益を黒字にする',
      year != null && year.fold(0.0, (a, h) => a + h.profit) > 0
    ),
    ('1 日に 10 万人を運ぶ', riders >= 100000),
    (
      '鉄道・バス・航空を、乗り継ぎで 1 つにつなぐ',
      groups.any((g) =>
          {for (final i in g) co.lines[i].open?.mode}.length == 3)
    ),
    ('借り入れなしで 10 年続ける', co.month >= 120 && co.cash >= 0 && on.isNotEmpty),
  ];
}

class _StartForm extends StatefulWidget {
  const _StartForm();

  @override
  State<_StartForm> createState() => _StartFormState();
}

class _StartFormState extends State<_StartForm> {
  var _cash = 3000, _share = 33;
  var _level = Difficulty.normal;

  @override
  Widget build(BuildContext context) {
    Widget pick<T>(String label, T value, List<(T, String)> options,
            ValueChanged<T> run) =>
        Km1Field(
          label: label,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Theme(
              data: Theme.of(context).copyWith(hoverColor: Colors.transparent),
              child: Km1Segmented<T>(
                label: label,
                value: value,
                options: [
                  for (final (v, text) in options) Km1SegmentOption(v, text)
                ],
                onChanged: run,
              ),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      pick('はじめの資金', _cash, const [
        (100, '100 億円'), (3000, '3,000 億円'), (10000, '1 兆円'),
      ], (v) => setState(() => _cash = v)),
      const SizedBox(height: Km1Space.lg),
      pick('建設費のうち、国や自治体が持つ割合', _share, const [
        (0, 'なし'), (33, '3 分の 1'), (67, '3 分の 2'),
      ], (v) => setState(() => _share = v)),
      const SizedBox(height: Km1Space.lg),
      pick('難しさ', _level, [
        for (final d in Difficulty.values) (d, d.label)
      ], (v) => setState(() => _level = v)),
      const SizedBox(height: Km1Space.sm),
      Text(
          switch (_level) {
            Difficulty.easy => '推計どおりに客が乗ります。出来事は少なめです。',
            Difficulty.normal => '鉄道の客は推計の 82 % です。'
                '2001 年より後に開業した 16 路線の、真ん中の実績に合わせました。',
            Difficulty.hard => '鉄道の客は推計の 55 % です。'
                '同じ 16 路線の、下から 3 分の 1 の実績です。'
                '利子が高く、あまり借りられず、出来事も多くなります。',
          },
          style:
              Km1Text.caption1.copyWith(color: context.km1.inkSecondary)),
      const SizedBox(height: Km1Space.md),
      Text('100 億円なら、バスか短い路面電車から始まります。地下鉄は 1 km に約 221 億円かかります。',
          style:
              Km1Text.caption1.copyWith(color: context.km1.inkSecondary)),
      const SizedBox(height: Km1Space.lg),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(
            onPressed: () => Navigator.of(context).pop((
                  _cash * 1e8,
                  switch (_share) { 33 => 1 / 3, 67 => 2 / 3, _ => 0.0 },
                  _level,
                )),
            child: const Text('この条件で始める')),
      ),
    ]);
  }
}

/// 取り返しのつかないことの前に確かめる。
Future<bool> askFirst(
        BuildContext context, String title, String body, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('このまま残す')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(yes)),
        ],
      ),
    ) ??
    false;

/// 編集中の路線の、着工・工事・変更の状態。「経営」のときだけ出す。
class BuildBar extends StatelessWidget {
  const BuildBar(this.state, {super.key});
  final AtlasState state;

  @override
  Widget build(BuildContext context) {
    final co = state.company;
    final line = co.lines[state.current];
    final q = state.quote;
    if (!co.managed || q == null) return const SizedBox();
    final c = context.km1;
    final waiting = line.open != null && line.readyMonth > co.month;
    final state1 = line.open == null
        ? '着工前'
        : waiting
            ? '工事中。あと ${line.readyMonth - co.month} か月'
            : '営業中';
    final parts = [
      '建設 ${yenText(q.construction)}',
      if (q.publicPart > 0) 'うち公費 ${yenText(q.publicPart)}',
      '車両 ${yenText(q.vehicles)}',
      if (line.open == null) '工期 ${q.months} か月',
    ];
    final idle = line.open != null && !line.changed;
    final short = q.total > math.max(0, co.cash);
    final payable = co.canPay(q.total);
    return Container(
      margin: const EdgeInsets.only(bottom: Km1Space.xs),
      padding: const EdgeInsets.all(Km1Space.sm),
      decoration: BoxDecoration(
          color: c.surfaceSunken,
          border: Border.all(color: c.strokeSubtle),
          borderRadius: BorderRadius.circular(Km1Radius.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            idle
                ? '$state1。変えた内容は、反映するまで走りません'
                : '${line.open == null ? state1 : '$state1・変更は未反映'}。${parts.join('、')}',
            style: Km1Text.caption1.copyWith(color: c.ink)),
        if (!idle) ...[
          if (short && payable)
            Text('資金 ${yenText(math.max(0, co.cash))} を超える分は、借り入れになります。',
                style: Km1Text.caption1.copyWith(color: c.dangerInk)),
          if (!payable)
            Text(
                '借りられるのは ${yenText(co.creditLimit)} までです。'
                '短くするか、もうけが出てからにしてください。',
                style: Km1Text.caption1.copyWith(color: c.dangerInk)),
          if (state.cutsPromise)
            Text(
                '支援を受けている間は、1 日 ${line.support!.trips} 本より減らせません。',
                style: Km1Text.caption1.copyWith(color: c.dangerInk)),
          const SizedBox(height: Km1Space.xs),
          Wrap(spacing: Km1Space.sm, runSpacing: Km1Space.xs, children: [
            FilledButton(
                onPressed:
                    payable && !state.cutsPromise && !co.bankrupt
                        ? state.build
                        : null,
                child: Text(
                    '${yenText(q.total)}で${line.open == null ? '着工する' : '反映する'}')),
            if (line.open != null)
              OutlinedButton(
                  onPressed: state.discardChanges,
                  child: const Text('変更をやめて元に戻す')),
          ]),
        ],
      ]),
    );
  }
}

/// 月末の資金の線。0 より下は借り入れ。
class CashChart extends StatelessWidget {
  const CashChart(this.log, {super.key});
  final List<MonthRecord> log;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '資金の動き。${log.length} か月で '
            '${yenText(log.first.cash)} から ${yenText(log.last.cash)}',
        child: SizedBox(
          height: 140,
          child: CustomPaint(
              size: Size.infinite, painter: _CashPainter(log, context.km1)),
        ),
      );
}

class _CashPainter extends CustomPainter {
  const _CashPainter(this.log, this.c);
  final List<MonthRecord> log;
  final Km1Colors c;

  @override
  void paint(Canvas canvas, Size size) {
    var low = 0.0, high = 1.0;
    for (final h in log) {
      low = math.min(low, h.cash);
      high = math.max(high, h.cash);
    }
    const top = 18.0, bottom = 18.0;
    final room = size.height - top - bottom;
    double y(double v) => top + (high - v) / (high - low) * room;
    double x(int i) =>
        log.length < 2 ? size.width / 2 : i / (log.length - 1) * size.width;
    void text(String s, Offset at, {bool right = false}) {
      final t = TextPainter(
          text: TextSpan(
              text: s, style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
          textDirection: TextDirection.ltr)
        ..layout();
      t.paint(canvas, at - Offset(right ? t.width : 0, 0));
    }

    canvas.drawLine(Offset(0, y(0)), Offset(size.width, y(0)),
        Paint()..color = c.strokeStrong);
    final path = Path()..moveTo(x(0), y(log[0].cash));
    for (var i = 1; i < log.length; i++) {
      path.lineTo(x(i), y(log[i].cash));
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = c.brandStroke
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke);
    canvas.drawCircle(Offset(x(log.length - 1), y(log.last.cash)), 3,
        Paint()..color = c.brandStroke);
    text('月末の資金。いちばん多い月 ${yenText(high)}', Offset.zero);
    String when(MonthRecord h) {
      final at = Company(month: h.month);
      return '${at.year} 年 ${at.monthOfYear} 月';
    }

    text(when(log.first), Offset(0, size.height - 16));
    if (log.length > 1) {
      text(when(log.last), Offset(size.width, size.height - 16), right: true);
    }
  }

  @override
  bool shouldRepaint(_CashPainter old) => old.log != log || old.c != c;
}
