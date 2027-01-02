import 'dart:convert';
import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';
import 'package:route_atlas/atlas_data.dart';
import 'package:route_atlas/atlas_state.dart';
import 'package:route_atlas/design_sheet.dart';
import 'package:route_atlas/diagram.dart';
import 'package:route_atlas/panel.dart';
import 'package:route_atlas/scene.dart';
import 'package:route_atlas/suji_editor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AtlasData data;
  setUpAll(() async => data = await AtlasData.load());

  AtlasState sample() => AtlasState(data)..openCompany(data.sampleCompany);

  Future<void> show(WidgetTester tester, Widget child, Size size,
      {double text = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: Km1Theme.light(),
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(text)),
        child: Scaffold(body: child),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> editor(WidgetTester tester, AtlasState s, Size size) => show(
      tester,
      ListenableBuilder(
          listenable: s,
          builder: (_, _) => SingleChildScrollView(
              child: TimetableEditor(s, s.result!))),
      size);

  Future<void> tap(WidgetTester tester, String text) async {
    final f = find.text(text).first;
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: text);
  }

  testWidgets('手で直す：選ぶ・動かす・急行にする・写す・消す・自動に戻す', (tester) async {
    final s = sample()..select(0);
    final n = s.now.trips;
    await editor(tester, s, const Size(420, 2400));
    await tap(tester, '手で直す');
    expect(s.now.hand!.length, s.result!.timetable.runs.length);
    expect(s.now.trips, n);
    await tap(tester, '次の便');
    expect(find.textContaining('発 '), findsWidgets);
    final before = {...s.now.hand!};
    await tap(tester, '10 分遅く');
    final moved = s.now.hand!.toSet().difference(before);
    expect(moved.length, 1);
    await tap(tester, '1 分早く');
    await tap(tester, 'この便を消す');
    expect(s.now.hand!.length, before.length - 1);
    await tap(tester, '次の便');
    final sliders = find.byType(Slider);
    await tester.drag(sliders.first, const Offset(60, 0));
    await tester.pump();
    final many = find.textContaining('本を写す');
    await tester.ensureVisible(many);
    await tester.tap(many);
    await tester.pump();
    expect(s.now.hand!.length, greaterThan(before.length));
    s.undo();
    expect(s.now.hand!.length, before.length - 1);
    await tap(tester, '自動');
    expect(s.now.hand, isNull);
  });

  testWidgets('ダイヤ図を押すと選べ、選んだ線だけを横に動かせる。引くと 1 本増える',
      (tester) async {
    final s = sample()..select(0);
    await editor(tester, s, const Size(420, 2400));
    await tap(tester, '手で直す');
    final chart = tester.widget<DiagramChart>(find.byType(DiagramChart));
    // 拡大した図の左端は、時計の 20 分前
    final run = chart.table.runs.firstWhere(
        (r) => r.start > s.clock.minutes - 10 && r.start < s.clock.minutes + 20);
    final box = tester.getTopLeft(find.byType(DiagramChart));
    final area = tester.getSize(find.byType(DiagramChart));
    final y = box.dy + area.height - (run.down ? 30 : 30);
    final km = chart.lengthKm * (area.height - 46) / (area.height - 36);
    final x = box.dx + 76 + (chart.timeAt(run, km) - s.clock.minutes + 20) * 5;
    await tester.tapAt(Offset(x, y));
    await tester.pump(const Duration(milliseconds: 400));
    final picked =
        tester.widget<DiagramChart>(find.byType(DiagramChart)).picked;
    expect(picked, isNotNull);
    final old = s.now.hand!.toSet();
    await tester.dragFrom(
        Offset(
            box.dx +
                76 +
                (chart.timeAt(picked!, km) - s.clock.minutes + 20) * 5,
            y),
        const Offset(50, 0));
    await tester.pump(const Duration(milliseconds: 400));
    final diff = s.now.hand!.toSet().difference(old);
    expect(diff.length, 1);
    expect(diff.single.start, closeTo(picked.start + 10, 1.5));
    await tap(tester, '下りを引く');
    final count = s.now.hand!.length;
    await tester.tapAt(Offset(box.dx + 200, box.dy + area.height / 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(s.now.hand!.length, count + 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('単線でぶつかる所が並び、「直す」で待ちが減る', (tester) async {
    final s = sample()..select(0);
    s.edit(s.now.copyWith(single: true).withHand(
        const [Suji(480, true), Suji(481, false), Suji(700, true)]));
    await editor(tester, s, const Size(420, 2400));
    double wait() => s.result!.timetable.runs
        .fold(0.0, (a, r) => a + r.wait + r.late);
    expect(wait(), greaterThan(1));
    final before = wait();
    await tap(tester, '直す');
    expect(wait(), lessThan(before));
  });

  testWidgets('まとめて直すと、単線の見本でぶつかる所が大きく減り、本数は変わらない', (tester) async {
    final s = sample();
    s.select(s.company.lines.indexWhere((l) => l.draft.single));
    await editor(tester, s, const Size(420, 3200));
    await tap(tester, '手で直す');
    int bad() {
      final t = s.result!.timetable;
      return t.lost.length + t.runs.where((r) => r.wait + r.late >= 1).length;
    }

    final n = s.now.hand!.length, first = bad();
    debugPrint('まとめて直す前 $first 件、乗車 ${s.result!.riders.round()}');
    for (var i = 0; i < 4 && find.text('まとめて直す').evaluate().isNotEmpty; i++) {
      await tap(tester, 'まとめて直す');
    }
    debugPrint('直したあと ${bad()} 件、乗車 ${s.result!.riders.round()}');
    expect(s.now.hand!.length, n);
    expect(bad(), lessThan(math.max(1, first ~/ 2)));
  });

  testWidgets('1 時間の本数を決めると、その時間だけが変わる', (tester) async {
    final s = sample()..select(0);
    await editor(tester, s, const Size(420, 2400));
    await tap(tester, '手で直す');
    final other = s.now.hand!.where((v) => v.start ~/ 60 != 5).length;
    await tap(tester, '1 時間の本数を決める');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final first = find.descendant(
        of: find.ancestor(
            of: find.text('5\u00A0時台'), matching: find.byType(Row)).first,
        matching: find.byType(Slider));
    await tester.drag(first, const Offset(300, 0));
    await tester.pump();
    final go = find.textContaining('本で引き直す');
    await tester.ensureVisible(go);
    await tester.tap(go);
    await tester.pump(const Duration(seconds: 1));
    expect(s.now.hand!.where((v) => v.start ~/ 60 != 5).length, other);
    expect(s.now.hand!.where((v) => v.start ~/ 60 == 5).length, 60);
  });

  for (final width in [320.0, 420.0]) {
    for (final text in [1.0, 2.0]) {
      testWidgets('2,000 本・200 か所の手のダイヤで、幅 $width・文字 $text 倍でもはみ出さない',
          (tester) async {
        final s = AtlasState(data)
          ..open(Scenario.initial(Mode.bus, name: '長い名前' * 10, stops: [
            for (var i = 0; i < Scenario.maxStops; i++)
              Stop('とても長い名前の停留所 その $i', LatLon(35.6, 139.2 + i * 0.004))
          ]).withHand([
            for (var i = 0; i < 2000; i++) Suji(300 + i * 0.6, i.isEven)
          ]));
        await show(
            tester,
            AtlasPanel(
                state: s, onPicked: () {}, initialTab: PanelTab.timetable),
            Size(width, 900),
            text: text);
        expect(tester.takeException(), isNull);
      });
      for (final m in Mode.values) {
        testWidgets('車両をつくる画面：${m.label}、幅 $width・文字 $text 倍',
            (tester) async {
          final s = sample();
          s.select(s.company.lines.indexWhere((l) => l.draft.mode == m));
          s.edit(s.now.withDesign(Design.presets(m).last.$2));
          late BuildContext at;
          await show(tester, Builder(builder: (c) {
            at = c;
            return ListenableBuilder(
                listenable: s, builder: (_, _) => DesignCard(s));
          }), Size(width, 900), text: text);
          showDesign(at, s);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeException(), isNull);
          for (final (name, d) in Design.presets(m)) {
            final chip = find.text(name).last;
            await tester.ensureVisible(chip);
            await tester.pump();
            await tester.tap(chip, warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull, reason: name);
            m == Mode.air
                ? expect(s.now.design!.size, d.size)
                : expect(s.now.design!.copyWith(color: () => null), d);
          }
        });
      }
    }
  }

  test('3D に、車両と追う便が渡る', () {
    final s = sample()..select(0);
    s.edit(s.now.withDesign(
        const Design(nose: Nose.bullet, color: 0x123456), cars: 16));
    final run = s.result!.timetable.runs[7];
    s.showCompany(false);
    final scene = sceneWith(s, follow: run)!;
    final line = (scene['lines'] as List)[scene['line'] as int] as Map;
    expect(line['paint'], '#123456');
    expect((line['design'] as Map)['nose'], 'bullet');
    expect(line['cars'], 16);
    final sent = ((line['runs'] as List)[scene['run'] as int] as List);
    expect(sent[0], run.down ? 1 : 0);
    expect((sent[2] as num).toDouble(), closeTo(run.start, 2));
    jsonEncode(scene);
    // まだ走っていない路線では、追えない
    s.startManaging(
        cash: 1e13, publicShare: 0, difficulty: Difficulty.easy, seed: 1);
    s.select(0);
    expect(sceneWith(s, follow: run), isNull);
  });

  test('見本の会社の全路線に、乗客の声がある', () {
    final s = sample();
    for (final o in s.operating) {
      final v = s.voicesFor(o.scenario, o.result, rate: o.rate);
      expect(v, isNotEmpty, reason: o.scenario.name);
      for (final x in v) {
        debugPrint('${o.scenario.name}｜${x.who}｜${x.text}｜${x.people.round()} 人｜${x.hint ?? ''}');
      }
    }
  });
}
