import 'dart:convert';
import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';
import 'package:route_atlas/atlas_data.dart';
import 'package:route_atlas/atlas_state.dart';
import 'package:route_atlas/clock_bar.dart';
import 'package:route_atlas/company_view.dart';
import 'package:route_atlas/diagram.dart';
import 'package:route_atlas/map_view.dart';
import 'package:route_atlas/panel.dart';
import 'package:route_atlas/scene.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AtlasData data;
  setUpAll(() async => data = await AtlasData.load());

  AtlasState sample() => AtlasState(data)..openCompany(data.sampleCompany);

  Scenario rail(double lat, {String name = '線', int trips = 100}) =>
      Scenario.initial(Mode.rail, name: name, stops: [
        Stop('西', LatLon(lat, 139.20)), Stop('中', LatLon(lat, 139.25)),
        Stop('東', LatLon(lat, 139.30)),
      ]).copyWith(trips: trips);

  /// [months] か月進める。出来事が起きたら、いつも [choice] 番目を選ぶ。
  void go(AtlasState s, int months, {int choice = 0}) {
    final end = s.company.month + months;
    while (s.company.month < end && !s.company.bankrupt) {
      s.advance(end - s.company.month);
      if (s.company.pending != null) s.resolve(choice);
    }
  }

  test('見本の会社は 6 路線が走り、3 つの交通機関が 1 か所でつながる', () {
    final s = sample();
    expect(s.operating.length, 6);
    for (final o in s.operating) {
      expect(o.result.riders, greaterThan(0), reason: o.scenario.name);
      expect(o.result.timetable.dropped, 0, reason: o.scenario.name);
      debugPrint('${o.scenario.name}: ${o.result.riders.round()} 人/日、'
          '収支 ${(o.result.balanceYenPerYear / 1e8).toStringAsFixed(1)} 億円/年、'
          '${o.result.vehicles} 編成、混雑 ${(o.result.peakLoad * 100).round()} %');
    }
    final t = transfersOf([for (final l in s.company.lines) l.draft]);
    expect(t.any((v) => v.name.contains('空港') && v.lines.length == 3), isTrue);
    expect(t.any((v) => v.name == '天王寺' && v.lines.length == 3), isTrue);
  });

  test('朝は走っている便があり、深夜にはない', () {
    final s = sample();
    expect(runningAt(s.operating, 8 * 60).length, greaterThan(20));
    expect(runningAt(s.operating, 3 * 60), isEmpty);
    for (final (o, _, place) in runningAt(s.operating, 8 * 60)) {
      expect(place, inInclusiveRange(0, o.shapes.length));
      expect(o.loadAt(8 * 60, place).isFinite, isTrue);
    }
  });

  test('路線を開くと会社に足され、同じ路線は 2 つにならない', () {
    final s = AtlasState(data)..open(rail(35.3));
    expect(s.company.lines.length, 1); // 空の路線に入る
    s.open(rail(35.4, name: '別'));
    expect((s.company.lines.length, s.current), (2, 1));
    s.open(rail(35.3));
    expect((s.company.lines.length, s.current), (2, 0));
    s.edit(s.now.copyWith(trips: 50));
    s.select(1);
    expect(s.canUndo, isFalse);
    s.select(0);
    expect(s.now.trips, 50);
  });

  test('路線は 30 本まで。全部なくしても、空の路線が 1 つ残る', () {
    final s = AtlasState(data);
    for (var i = 0; i < 40; i++) {
      s.open(rail(35 + i * 0.01, name: '$i'));
    }
    expect(s.company.lines.length, Company.maxLines);
    s.addLine();
    expect(s.company.lines.length, Company.maxLines);
    expect(s.operating.length, Company.maxLines);
    s.select(10);
    s.removeLine(3);
    expect(s.now.name, '10');
    while (s.company.lines.first.draft.stops.isNotEmpty) {
      s.removeLine(0);
    }
    expect(s.company.lines.length, 1);
    expect(s.now.stops, isEmpty);
    expect(s.operating, isEmpty);
  });

  test('経営：着工、工事、開業、変更、廃線を通して、お金が合う', () {
    final s = AtlasState(data)..open(rail(35.68));
    s.startManaging(cash: 3e11, publicShare: 1 / 3, difficulty: Difficulty.easy, seed: 1);
    expect(s.operating, isEmpty);
    final q = s.quote!;
    s.build();
    expect(s.company.cash, closeTo(3e11 - q.total, 1));
    expect(s.quote!.total, 0);
    go(s, q.months - 1);
    expect(s.operating, isEmpty);
    go(s, 1);
    expect(s.operating.length, 1);
    go(s, 12);
    expect(s.company.history.last.revenue, greaterThan(0));
    // 編集しても、反映するまで走っている内容は変わらない
    final before = s.operating.single.result.riders;
    s.edit(s.now.copyWith(trips: 300));
    expect(s.operating.single.result.riders, before);
    expect(s.company.lines[0].changed, isTrue);
    final more = s.quote!;
    expect(more.construction, 0);
    expect(more.vehicles, greaterThan(0));
    final cash = s.company.cash;
    s.build();
    expect(s.company.cash, closeTo(cash - more.total, 1));
    expect(s.operating.single.scenario.trips, 300);
    s.edit(s.now.copyWith(fare: 999));
    s.discardChanges();
    expect(s.now.fare, 250);
    // 進めた月数だけ記録がある
    expect(s.company.history.length, s.company.month);
    s.removeLine(0);
    go(s, 1);
    expect(s.company.history.last.revenue, 0);
  });

  test('会社は保存され、開き直しても続きから始まる', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AtlasState(data);
    await a.restore();
    a.openCompany(data.sampleCompany);
    a.startManaging(cash: 1e12, publicShare: 0, difficulty: Difficulty.easy, seed: 1);
    a.select(2);
    a.build();
    a.advance(5);
    final b = AtlasState(data);
    await b.restore();
    expect(jsonEncode(b.company.toJson()), jsonEncode(a.company.toJson()));
    expect(b.current, 2);
    // 共有リンクを開いても、会社の路線は消えない
    final c = AtlasState(data);
    await c.restore(opened: rail(35.1, name: '共有'));
    expect(c.company.lines.length, a.company.lines.length + 1);
    expect(c.now.name, '共有');
  });

  test('見本の会社のリンクを開いても、作った会社は消えない', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AtlasState(data);
    await a.restore(company: data.sampleCompany);
    expect(a.company.lines.length, 6); // まだ何もなければ、見本が開く
    final b = AtlasState(data);
    SharedPreferences.setMockInitialValues({});
    await b.restore();
    b.open(rail(35.2, name: '大事な線'));
    final c = AtlasState(data);
    await c.restore(company: data.sampleCompany);
    expect(c.now.name, '大事な線');
    expect(c.company.lines.length, 1);
    expect(c.companyError, isNotNull);
  });

  test('0.5 までの描きかけを引き継ぎ、壊れた記録では落ちない', () async {
    SharedPreferences.setMockInitialValues(
        {'draft': rail(35.2, name: '前の版').toLink()});
    final a = AtlasState(data);
    await a.restore();
    expect(a.now.name, '前の版');
    SharedPreferences.setMockInitialValues({'company': '{"lines":[{}]}'});
    final b = AtlasState(data);
    await b.restore();
    expect(b.companyError, isNotNull);
    expect(b.company.lines.length, 1);
    final store = await SharedPreferences.getInstance();
    expect(store.getString('company-broken'), isNotNull);
  });

  test('会社のファイルを書き出して読み込める', () {
    final a = sample()..startManaging(cash: 5e11, publicShare: 0, difficulty: Difficulty.easy, seed: 1);
    a..build()..advance(3);
    final b = AtlasState(data);
    b.openCompany(AtlasState.companyIn(a.exportCompany())!);
    expect(jsonEncode(b.company.toJson()), jsonEncode(a.company.toJson()));
    expect(AtlasState.companyIn(a.exportJson()), isNull);
    expect(() => AtlasState.companyIn('{"company":{"lines":1}}'),
        throwsFormatException);
  });

  test('急行を選ぶと、乗り降りの少ない所が通過になる', () {
    final s = sample()..select(2);
    expect(s.now.stops.any((p) => p.local), isFalse);
    s.setExpress(20);
    expect(s.now.stops.any((p) => p.local), isTrue);
    expect(s.now.stops.first.local || s.now.stops.last.local, isFalse);
    expect(s.result!.timetable.runs.any((r) => r.express), isTrue);
    s.setExpress(0);
    expect(s.result!.timetable.runs.any((r) => r.express), isFalse);
  });

  Future<void> show(WidgetTester tester, Widget child, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: Km1Theme.light(), home: Scaffold(body: child)));
    await tester.pump(const Duration(seconds: 1));
  }

  Company rich(AtlasState s, double cash) => Company(
        name: 'とても長い名前の会社' * 4,
        managed: true, cash: cash, month: 599,
        lines: [
          for (var i = 0; i < 30; i++)
            CompanyLine(
                draft: rail(35 + i * 0.02, name: '長い名前の路線 $i ' * 5),
                open: i.isEven ? rail(35 + i * 0.02, trips: 10 + i) : null,
                readyMonth: i % 4 == 0 ? 700 : 0),
        ],
        history: [
          for (var i = 0; i < 599; i++)
            MonthRecord(i, 1e13, 2e12, 3e9, 1e14, cash * i / 599),
        ],
      );

  for (final width in [320.0, 420.0]) {
    for (final cash in [9.99e15, -9.99e14]) {
      testWidgets('30 路線・資金 $cash 円でも、幅 $width の会社の画面がはみ出さない',
          (tester) async {
        final s = AtlasState(data)..openCompany(rich(AtlasState(data), cash));
        await show(
            tester, AtlasPanel(state: s, onPicked: () {}), Size(width, 800));
        expect(tester.takeException(), isNull);
        s.select(0);
        await show(
            tester, AtlasPanel(state: s, onPicked: () {}), Size(width, 800));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('時計を動かすと時刻が進み、止めると止まる', (tester) async {
    final s = sample();
    await show(
        tester,
        ListenableBuilder(listenable: s, builder: (_, _) => ClockBar(s)),
        const Size(390, 200));
    expect(find.text('8:00'), findsOneWidget);
    await tester.tap(find.byTooltip('時計を進める'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(s.clock.minutes, inInclusiveRange(481, 483));
    await tester.tap(find.byTooltip('時計を止める'));
    await tester.pump();
    final at = s.clock.minutes;
    await tester.pump(const Duration(seconds: 1));
    expect(s.clock.minutes, at);
    s.clock.set(Clock.last - 0.01);
    s.clock.tick(1);
    expect(s.clock.minutes, lessThan(Clock.first + 2)); // 翌朝に戻る
  });

  testWidgets('時刻表は、端では 1 方向、途中では両方向を見られる', (tester) async {
    final s = sample()..select(1);
    final r = s.result!;
    await show(
        tester,
        SingleChildScrollView(
            child: StopTimes(stops: s.now.stops, table: r.timetable)),
        const Size(390, 1600));
    expect(find.text('大阪 行き'), findsOneWidget);
    expect(find.text('反対向きを見る'), findsNothing);
    expect(find.textContaining('急'), findsWidgets);
  });

  test('目標は、走らせてはじめて達成になる', () {
    final s = sample()..startManaging(cash: 1e13, publicShare: 0, difficulty: Difficulty.easy, seed: 1);
    List<Transfer> t() =>
        transfersOf([for (final l in s.company.lines) l.draft]);
    expect(goalsOf(s, t()).any((g) => g.$2), isFalse);
    for (var i = 0; i < 6; i++) {
      s.select(i);
      s.build();
    }
    go(s, 60);
    final done = {for (final (text, ok) in goalsOf(s, t())) text: ok};
    expect(done['鉄道・バス・航空を、乗り継ぎで 1 つにつなぐ'], isTrue);
    expect(done['最初の路線を開業する'], isTrue);
    expect(done['1 日に 10 万人を運ぶ'], isTrue);
  });

  test('バスと空港につながる鉄道は、乗る人が増える。つながりを切ると戻る', () {
    final s = sample();
    for (final o in s.operating) {
      final alone = s.resultOf(o.scenario)!.riders;
      expect(o.result.riders, greaterThanOrEqualTo(alone * 0.999),
          reason: o.scenario.name);
      debugPrint('${o.scenario.name}: つながりで '
          '${((o.result.riders / alone - 1) * 100).toStringAsFixed(1)} % 増');
    }
    final i = s.operating.indexWhere((o) => o.scenario.mode == Mode.bus);
    final bus = s.operating[i];
    expect(bus.result.riders, greaterThan(s.resultOf(bus.scenario)!.riders));
    // バスだけを残すと、ひとりのときの人数に戻る
    while (s.company.lines.length > 1) {
      s.removeLine(s.company.lines.first.draft.mode == Mode.bus ? 1 : 0);
    }
    expect(s.operating.single.result.riders,
        s.resultOf(s.operating.single.scenario)!.riders);
  });

  test('経営：借りられる額を超える着工はできず、支援の間は便を減らせない', () {
    final s = AtlasState(data)..open(rail(35.68));
    s.startManaging(
        cash: 1e9, publicShare: 0, difficulty: Difficulty.hard, seed: 3);
    final cash = s.company.cash;
    s.build();
    expect((s.company.cash, s.company.lines[0].open), (cash, null));

    final t = sample()
      ..startManaging(
          cash: 1e13, publicShare: 0, difficulty: Difficulty.hard, seed: 3);
    final bus = t.company.lines.indexWhere((l) => l.draft.mode == Mode.bus);
    t.select(bus);
    t.edit(t.now.copyWith(trips: 400)); // 走らせすぎで、必ず赤字になる
    t.build();
    go(t, 24);
    final o = t.operating.single;
    expect(o.balancePerYear, lessThan(0));
    expect(t.company.offersFor(o.line, o.result).$1, [SupportKind.deficit]);
    final loss = o.balancePerYear;
    t.talk(bus, SupportKind.deficit);
    go(t, talkMonths);
    expect(t.company.hasSupport(t.company.lines[bus]), isTrue);
    expect(t.operating.single.balancePerYear, greaterThan(loss * 0.7));
    t.edit(t.now.copyWith(trips: 100));
    expect(t.cutsPromise, isTrue);
    t.build();
    expect(t.company.lines[bus].open!.trips, 400);
    go(t, 60);
    expect(t.company.hasSupport(t.company.lines[bus]), isFalse);
    expect(t.cutsPromise, isFalse);
  });

  testWidgets('経営：出来事を選ぶまで進めず、狭い画面でもはみ出さない', (tester) async {
    for (final kind in EventKind.values.where((k) => k.choices.isNotEmpty)) {
      final s = sample()
        ..startManaging(cash: 1e13, publicShare: 0, seed: 5);
      s.company = s.company.copyWith(
          pending: () => Incident(kind, 0, 2e8, line: s.company.lines[1].id),
          news: [(0, '「空港線」が開業しました'), (0, '大雪。' * 20)],
          effects: const [Effect('景気の落ち込み', 9, riders: 0.95, cost: 1.08)],
          strained: 3);
      tester.view
        ..physicalSize = const Size(320, 3600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          theme: Km1Theme.light(),
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: s,
                  builder: (_, _) => SingleChildScrollView(
                          child: Column(children: [
                        CompanyHeadline(s),
                        CompanyPage(s, onPicked: () {}),
                      ]))))));
      expect(tester.takeException(), isNull, reason: kind.title);
      s.advance(1);
      expect(s.company.month, 0);
      await tester.tap(find.textContaining(kind.choices[1]));
      await tester.pump();
      expect(s.company.pending, isNull);
      await tester.tap(find.text('1 か月進める'));
      await tester.pump();
      expect(s.company.month, 1);
      expect(tester.takeException(), isNull, reason: kind.title);
    }
  });

  test('3D の場面：ダイヤと同じ便が、同じ時刻で入る', () {
    final s = sample();
    final scene = jsonDecode(jsonEncode(sceneOf(s))) as Map<String, dynamic>;
    expect((scene['lines'] as List).length, 6);
    for (final (i, o) in s.operating.indexed) {
      final line = (scene['lines'] as List)[i] as Map<String, dynamic>;
      final runs = o.result.timetable.runs;
      expect((line['runs'] as List).length, runs.length);
      expect((line['sections'] as List).length, o.scenario.stops.length - 1);
      for (final (k, r) in runs.indexed) {
        final raw = (line['runs'] as List)[k] as List;
        final p = (line['patterns'] as List)[raw[4] as int] as List;
        expect((raw[2] as num) + ((p[0] as List)[r.to] as num),
            closeTo(r.end, 0.03));
        for (final list in p.cast<List<dynamic>>()) {
          expect(list.cast<num>().reduce(math.min), greaterThanOrEqualTo(0));
        }
      }
    }
    // いちばん大きな会社（30 路線、200 か所、1 日 1,000 本）でも重すぎない
    final big = AtlasState(data);
    for (var i = 0; i < 30; i++) {
      big.open(Scenario.initial(Mode.rail, name: '$i', stops: [
        for (var k = 0; k < 200; k++)
          Stop('停留所 $k', LatLon(35 + i * 0.01, 139 + k * 0.01)),
      ]).copyWith(trips: 1000, express: 300, single: i.isOdd));
    }
    expect(big.operating.length, 30); // 人数と時刻の計算は、先に済ませておく
    final watch = Stopwatch()..start();
    final size = jsonEncode(sceneOf(big)).length;
    debugPrint('最大の場面 ${(size / 1e6).toStringAsFixed(1)} MB、'
        '${watch.elapsedMilliseconds} ミリ秒');
    expect(size, lessThan(60e6));
  });
}
