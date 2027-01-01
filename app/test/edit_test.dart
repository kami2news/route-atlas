import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';
import 'package:route_atlas/atlas_data.dart';
import 'package:route_atlas/atlas_state.dart';
import 'package:route_atlas/charts.dart';
import 'package:route_atlas/format.dart';
import 'package:route_atlas/panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

const west = LatLon(35.30, 139.20), east = LatLon(35.30, 139.40);
LatLon at(double lon, [double lat = 35.30]) => LatLon(lat, lon);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AtlasData data;
  setUpAll(() async => data = await AtlasData.load());

  AtlasState fresh(Scenario s) {
    SharedPreferences.setMockInitialValues({});
    return AtlasState(data)..open(s);
  }

  Scenario line({Mode mode = Mode.rail, List<LatLon> via = const []}) =>
      Scenario.initial(mode, name: '試し', stops: [
        Stop('西', west, via: via, structure:
            mode == Mode.rail ? Structure.tunnel : null),
        const Stop('東', east),
      ]);

  List<double> lons(AtlasState s, int i) =>
      [for (final p in s.now.stops[i].via) p.lon];

  test('曲がり角は、近い辺に順番どおりに入る', () {
    final s = fresh(line());
    s.addBend(0, at(139.30, 35.35));
    s.addBend(0, at(139.25, 35.33));
    s.addBend(0, at(139.35, 35.33));
    expect(lons(s, 0), [139.25, 139.30, 139.35]);
    s.moveBend(0, 1, at(139.31, 35.36));
    expect(lons(s, 0), [139.25, 139.31, 139.35]);
    s.removeBend(0, 0);
    expect(lons(s, 0), [139.31, 139.35]);
    s..undo()..undo();
    expect(lons(s, 0), [139.25, 139.30, 139.35]);
    s.redo();
    expect(lons(s, 0), [139.25, 139.31, 139.35]);
  });

  test('途中に停留所を足すと、曲がり角と造りが前後に分かれ、消すと元に戻る', () {
    final via = [at(139.25, 35.33), at(139.35, 35.33)];
    final s = fresh(line(via: via));
    final km = s.result!.lengthKm;
    s.addStop(Stop('中', at(139.30, 35.33)), after: 0);
    expect([for (final p in s.now.stops) p.name], ['西', '中', '東']);
    expect(lons(s, 0), [139.25]);
    expect(lons(s, 1), [139.35]);
    expect(s.now.stops[1].structure, Structure.tunnel);
    s.removeStop(1);
    expect(lons(s, 0), [139.25, 139.35]);
    expect(s.result!.lengthKm, closeTo(km, 1e-9));
  });

  test('曲がり角を停留所にしても、線の形は変わらない', () {
    final via = [at(139.25, 35.33), at(139.30, 35.34), at(139.35, 35.33)];
    final s = fresh(line(via: via));
    s.bendToStop(0, 1, 0.0);
    expect(s.now.stops.length, 3);
    expect(lons(s, 0), [139.25]);
    expect(s.now.stops[1].at.lon, 139.30);
    expect(lons(s, 1), [139.35]);
  });

  test('端の停留所を消す・順番を変える・動かす・名前を変える', () {
    final s = fresh(line(via: [at(139.30, 35.33)]));
    s.renameStop(0, '新しい名前');
    expect(lons(s, 0), [139.30]);
    s.moveStop(0, at(139.21), 0.0);
    expect(lons(s, 0), [139.30]);
    expect(s.now.stops[0].structure, Structure.tunnel);
    s.shiftStop(0, 1);
    expect([for (final p in s.now.stops) p.via.length], [0, 0]);
    expect(s.now.stops.last.structure, isNull);
    s.undo();
    s.removeStop(1);
    expect(s.now.stops.single.via, isEmpty);
    expect(s.result, isNull);
    s.removeStop(0);
    expect(s.now.stops, isEmpty);
  });

  test('交通機関を変えると、その機関にない造りは消え、曲がり角は残る', () {
    final s = fresh(line(via: [at(139.30, 35.33)]));
    s.setMode(Mode.bus);
    expect(s.now.stops[0].structure, isNull);
    expect(lons(s, 0), [139.30]);
    expect(s.result!.riders.isFinite, isTrue);
    s.setMode(Mode.air);
    expect(s.now.stops, isEmpty);
  });

  test('上限を超えて足せない', () {
    final s = fresh(line());
    for (var i = 0; i < Scenario.maxVia + 20; i++) {
      s.addBend(0, at(139.2 + i * 0.001, 35.31));
    }
    expect(s.now.stops[0].via.length, Scenario.maxVia);
    final full = fresh(Scenario.initial(Mode.rail, stops: [
      for (var i = 0; i < Scenario.maxStops; i++)
        Stop('$i', at(139.2 + i * 0.01),
            via: i == 0 ? [at(139.205, 35.31)] : const [])
    ]));
    full.addStop(Stop('多い', at(139.2051)), after: 0);
    full.bendToStop(0, 0, 0);
    expect(full.now.stops.length, Scenario.maxStops);
    expect(full.now.stops[0].via.length, 1);
  });

  test('線路に沿う路線で 1 区間だけ曲げても、ほかの区間は線路に沿う', () {
    final l = data.existing.firstWhere((l) => l.name.startsWith('横浜市 4号'));
    final s = fresh(line())..openExisting(l);
    expect(s.sameAsSource, isTrue);
    final before = s.result!.sectionKm;
    final a = l.stops[0].at, b = l.stops[1].at;
    s.addBend(0, LatLon((a.lat + b.lat) / 2 + 0.01, (a.lon + b.lon) / 2));
    final after = s.result!.sectionKm;
    expect(after[0], greaterThan(before[0]));
    expect(after.skip(1), before.skip(1));
    expect(s.sameAsSource, isFalse);
  });

  test('でたらめに 3,000 回編集しても壊れず、全部取り消せる', () {
    final random = math.Random(3);
    final s = fresh(line());
    LatLon any() => LatLon(35.2 + random.nextDouble() * 0.3,
        139.2 + random.nextDouble() * 0.3);
    for (var k = 0; k < 3000; k++) {
      final n = s.now.stops.length;
      final i = n == 0 ? 0 : random.nextInt(n);
      final inside = n > 1 ? random.nextInt(n - 1) : null;
      final bends = inside == null ? 0 : s.now.stops[inside].via.length;
      switch (random.nextInt(9)) {
        case 0:
          s.addStop(Stop('$k', any()));
        case 1 when inside != null:
          s.addStop(Stop('$k', any()), after: inside);
        case 2 when inside != null:
          s.addBend(inside, any());
        case 3 when bends > 0:
          s.moveBend(inside!, random.nextInt(bends), any());
        case 4 when bends > 0:
          s.removeBend(inside!, random.nextInt(bends));
        case 5 when bends > 0:
          s.bendToStop(inside!, random.nextInt(bends), 0.1);
        case 6 when n > 4:
          s.removeStop(i);
        case 7 when n > 1:
          s.shiftStop(i, i == n - 1 ? -1 : 1);
        case 8 when inside != null:
          s.setSectionStructure(inside, [
            null, ...Scenario.structuresOf(Mode.rail)
          ][random.nextInt(5)]);
      }
      if (s.now.stops.isNotEmpty) {
        expect(s.now.stops.last.via, isEmpty);
        expect(s.now.stops.last.structure, isNull);
      }
      if (k % 200 == 0 && s.now.stops.length > 1) {
        expect(s.result!.riders.isFinite, isTrue);
        expect(Scenario.fromLink(s.now.toLink())!.toJson(), s.now.toJson());
      }
    }
    while (s.canUndo) {
      s.undo();
    }
    while (s.canRedo) {
      s.redo();
    }
    expect(s.now.stops.length, greaterThan(1));
  });

  test('金額は桁に合わせた単位になる', () {
    String t(double v) => yenText(v).replaceAll(nbsp, ' ');
    expect(t(0), '0 万円');
    expect(t(-25000000), '−2,500 万円');
    expect(t(176.2e8), '176.2 億円');
    expect(t(-1762e8), '−1,762 億円');
    expect(t(1.2298e12), '12,298 億円');
    expect(t(-2.54e13), '−25.4 兆円');
  });

  Future<void> show(WidgetTester tester, Widget child, Size size,
      {double text = 1, ThemeData? theme}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: theme ?? Km1Theme.light(),
      home: MediaQuery(
        data: MediaQueryData(
            size: size, textScaler: TextScaler.linear(text)),
        child: Scaffold(body: child),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  Scenario huge() => Scenario.initial(Mode.rail, name: '長い名前' * 20, stops:
      Scenario.tidy([
        for (var i = 0; i < Scenario.maxStops; i++)
          Stop('とても長い名前の停留所 その $i', at(139.2 + i * 0.004, 35.6),
              via: i % 5 == 0 ? [at(139.202 + i * 0.004, 35.61)] : const [],
              structure: i.isEven ? Structure.tunnel : null)
      ])).copyWith(fare: 200000, trips: 1000, seats: 5000);

  for (final width in [320.0, 420.0]) {
    for (final tab in PanelTab.values) {
      testWidgets('200 か所・最大の運賃と便数で、幅 $width の${tab.label}がはみ出さない',
          (tester) async {
        final s = fresh(huge());
        await show(
            tester,
            AtlasPanel(state: s, onPicked: () {}, initialTab: tab),
            Size(width, 800));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('組み合わせの表は 200 か所でも開け、端まで送れる', (tester) async {
    final s = fresh(huge());
    final pairs = s.pairsOf(s.now, s.result!);
    await show(
        tester,
        PairTable(
            stops: [for (final p in s.now.stops) p.name], pairs: pairs),
        const Size(390, 700));
    expect(tester.takeException(), isNull);
    // 表は画面より広いので、見えている所から送る
    await tester.dragFrom(const Offset(200, 500), const Offset(0, -20000));
    await tester.pump();
    expect(tester.takeException(), isNull);
    // 左の列も一緒に送られて、最後の停留所が出る
    expect(find.textContaining('その 199'), findsOneWidget);
    await tester.dragFrom(const Offset(300, 400), const Offset(-20000, 0));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
