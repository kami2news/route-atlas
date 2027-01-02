import 'dart:convert';
import 'dart:math' as math;

import 'assumptions.dart';
import 'design.dart';
import 'geo.dart';
import 'model.dart';
import 'timetable.dart';

/// 保存・共有・比較の単位になる 1 つの路線案。
class Scenario {
  const Scenario({
    required this.name,
    required this.mode,
    required this.structure,
    required this.stops,
    required this.trips,
    required this.seats,
    required this.fare,
    required this.speed,
    this.farePerKm = 0,
    this.okuPerKm,
    this.line,
    this.follow = false,
    this.single = false,
    this.express = 0,
    this.hand,
    this.design,
  });

  /// 交通機関ごとの初期値。
  factory Scenario.initial(Mode mode,
          {String name = '', List<Stop> stops = const []}) =>
      switch (mode) {
        Mode.rail => Scenario(
            name: name, mode: mode, structure: Structure.elevated,
            stops: stops, trips: 150, seats: 900, fare: 250, speed: 35),
        Mode.bus => Scenario(
            name: name, mode: mode, structure: Structure.road,
            stops: stops, trips: 50, seats: 70, fare: 230, speed: 12),
        Mode.air => Scenario(
            name: name, mode: mode, structure: Structure.air,
            stops: stops, trips: 10, seats: 180, fare: 15000, speed: 600),
      };

  factory Scenario.fromJson(Map<String, dynamic> j) {
    final mode = Mode.values.byName(j['mode'] as String);
    final base = Scenario.initial(mode);
    double number(String key, double fallback, double min, double max) {
      final v = j[key];
      return v is num && v.isFinite
          ? v.toDouble().clamp(min, max).toDouble()
          : fallback;
    }

    final structure = Structure.values
        .where((s) => s.name == j['structure'] && structuresOf(mode).contains(s))
        .firstOrNull;
    return Scenario(
      name: (j['name'] as String?) ?? '',
      mode: mode,
      structure: structure ?? base.structure,
      stops: tidy([
        for (final s in (j['stops'] as List).take(maxStops))
          _stop(s as List, mode),
      ]),
      trips: number('trips', base.trips.toDouble(), 1, 1000).round(),
      seats: number('seats', base.seats.toDouble(), 1, 5000).round(),
      fare: number('fare', base.fare, 0, 200000),
      farePerKm: number('farePerKm', 0, 0, 200),
      speed: number('speed', base.speed, 1, 1000),
      okuPerKm:
          j['okuPerKm'] == null ? null : number('okuPerKm', 0, 0, 5000),
      line: j['line'] as String?,
      follow: j['follow'] == true,
      single: j['single'] == true && mode == Mode.rail,
      express: mode == Mode.air ? 0 : number('express', 0, 0, 1000).round(),
      hand: j['hand'] is List
          ? [
              for (final v in (j['hand'] as List).whereType<num>().take(Suji.most))
                if (v.isFinite) Suji.fromJson(v.round())
            ]
          : null,
      design:
          j['design'] is Map ? Design.fromJson(j['design'] as Map, mode) : null,
    )._counted;
  }

  /// [toLink] の逆。読めない文字列なら null。
  static Scenario? fromLink(String text) {
    try {
      return Scenario.fromJson(
          jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(text))))
              as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static const maxStops = 200;
  static const maxVia = 50; // 1 つの区間に置ける曲がり角

  static LatLon _place(dynamic lat, dynamic lon) {
    final p = LatLon((lat as num).toDouble(), (lon as num).toDouble());
    if (p.lat.abs() > 90 || p.lon.abs() > 180) {
      throw const FormatException('緯度・経度が範囲の外です');
    }
    return p;
  }

  /// [名前, 緯度, 経度, 次の区間の性質（なければ省く）]
  static Stop _stop(List<dynamic> j, Mode mode) {
    final more = j.length > 3 && j[3] is Map ? j[3] as Map : const {};
    final via = more['via'];
    return Stop('${j[0]}', _place(j[1], j[2]),
        via: [
          if (via is List && mode != Mode.air)
            for (final p in via.take(maxVia)) _place((p as List)[0], p[1]),
        ],
        structure: structuresOf(mode).length < 2
            ? null
            : structuresOf(mode)
                .where((s) => s.name == more['structure'])
                .firstOrNull,
        siding: more['siding'] is bool ? more['siding'] as bool : null,
        local: more['local'] == true);
  }

  /// 終点には次の区間がないので、区間の性質を消しておく。
  static List<Stop> tidy(List<Stop> stops) => [
        for (final (i, s) in stops.indexed)
          i == stops.length - 1
              ? s.copyWith(via: const [], structure: () => null)
              : s
      ];

  static List<Structure> structuresOf(Mode mode) => switch (mode) {
        Mode.rail => const [
            Structure.lrt, Structure.elevated, Structure.tunnel,
            Structure.existing,
          ],
        Mode.bus => const [Structure.road],
        Mode.air => const [Structure.air],
      };

  final String name;
  final Mode mode;
  final Structure structure;
  final List<Stop> stops;
  final int trips, seats;
  final double fare, farePerKm, speed;
  final double? okuPerKm; // null なら造りごとの目安
  final String? line; // もとにした実在の路線
  final bool follow; // 今ある線路に沿わせる
  final bool single; // 単線
  final int express; // 便数のうち、急行の本数
  final List<Suji>? hand; // 手で引いたスジ。null なら便数から自動で組む
  final Design? design; // 自分で決めた車両

  /// 手で引いたスジがあれば、便数と急行の本数をそれに合わせる。空なら自動に戻す。
  Scenario get _counted {
    final h = hand;
    if (h == null) return this;
    if (h.isEmpty) return copyWith(hand: () => null);
    int half(int n) => math.max(n > 0 ? 1 : 0, (n / 2).round());
    return Scenario(
        name: name, mode: mode, structure: structure, stops: stops,
        trips: half(h.length).clamp(1, 1000), seats: seats, fare: fare,
        speed: speed, farePerKm: farePerKm, okuPerKm: okuPerKm, line: line,
        follow: follow, single: single,
        express: half(h.where((v) => v.express).length),
        hand: h, design: design);
  }

  /// スジを手で引き直す。
  Scenario withHand(List<Suji> next) {
    final sorted = [...next]..sort((a, b) => a.start != b.start
        ? a.start.compareTo(b.start)
        : a.toJson() - b.toJson());
    return copyWith(hand: () => sorted.take(Suji.most).toList());
  }

  /// 車両を決める。両数は変えず、1 本の定員を合わせる。
  Scenario withDesign(Design? next, {int? cars}) {
    final n = cars ?? (mode == Mode.rail ? service.carsPerUnit : 1);
    return copyWith(
        design: () => next,
        seats: next == null ? null : math.max(1, n) * next.capacity(mode));
  }

  Service get service => serviceOn(null);

  Service serviceOn(List<double?>? sectionKm) => Service(
        mode: mode, stops: stops, tripsPerDay: trips, seats: seats,
        fareYen: fare, farePerKmYen: farePerKm, speedKmh: speed,
        structure: structure, okuPerKm: okuPerKm, sectionKm: sectionKm,
        single: single, express: express, hand: hand, design: design,
      );

  Scenario copyWith({
    String? name, Structure? structure, List<Stop>? stops, int? trips,
    int? seats, double? fare, double? farePerKm, double? speed,
    double? Function()? okuPerKm, bool? follow, bool? single, int? express,
    List<Suji>? Function()? hand, Design? Function()? design,
  }) =>
      Scenario(
        name: name ?? this.name,
        mode: mode,
        structure: structure ?? this.structure,
        stops: stops ?? this.stops,
        trips: trips ?? this.trips,
        seats: seats ?? this.seats,
        fare: fare ?? this.fare,
        farePerKm: farePerKm ?? this.farePerKm,
        speed: speed ?? this.speed,
        okuPerKm: okuPerKm == null ? this.okuPerKm : okuPerKm(),
        line: line,
        follow: follow ?? this.follow,
        single: single ?? this.single,
        express: express ?? this.express,
        // 便数か急行の本数を決め直したら、自動のダイヤに戻る
        hand: hand != null
            ? hand()
            : trips != null || express != null
                ? null
                : this.hand,
        design: design == null ? this.design : design(),
      )._same(hand != null);

  Scenario _same(bool changed) => changed ? _counted : this;

  Map<String, dynamic> toJson() => {
        'name': name,
        'mode': mode.name,
        'structure': structure.name,
        'stops': [
          for (final s in stops)
            [
              s.name, _round(s.at.lat), _round(s.at.lon),
              if (s.via.isNotEmpty ||
                  s.structure != null ||
                  s.siding != null ||
                  s.local)
                {
                  if (s.via.isNotEmpty)
                    'via': [
                      for (final p in s.via) [_round(p.lat), _round(p.lon)]
                    ],
                  if (s.structure != null) 'structure': s.structure!.name,
                  if (s.siding != null) 'siding': s.siding,
                  if (s.local) 'local': true,
                },
            ]
        ],
        'trips': trips,
        'seats': seats,
        'fare': fare,
        if (farePerKm > 0) 'farePerKm': farePerKm,
        'speed': speed,
        if (okuPerKm != null) 'okuPerKm': okuPerKm,
        if (line != null) 'line': line,
        if (follow) 'follow': true,
        if (single) 'single': true,
        if (express > 0) 'express': express,
        if (hand != null) 'hand': [for (final v in hand!) v.toJson()],
        if (design != null) 'design': design!.toJson(),
      };

  /// 共有の URL に入れる文字列。
  String toLink() =>
      base64Url.encode(utf8.encode(jsonEncode(toJson()))).replaceAll('=', '');

  static double _round(double v) => (v * 1e5).round() / 1e5;
}

/// 路線案の結果を、表計算ソフトで開ける CSV にする。
String toCsv(List<(Scenario, Result)> items) {
  String cell(Object v) {
    var s = '$v';
    // 表計算ソフトが式として実行しないようにする
    if (v is String && RegExp(r'^[=+\-@\t\r]').hasMatch(s)) s = "'$s";
    return RegExp('[",\r\n]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  final rows = <List<Object>>[
    ['路線', '番号', '停留所', '緯度', '経度', '乗降（人/日・推計）', '次の停留所まで（km）',
      '次の区間の人数（人/日・推計）', '次の区間の造り', '次の区間の収入（円/日・推計）',
      '次の区間の費用（円/日・推計）'],
    for (final (s, r) in items)
      for (var i = 0; i < s.stops.length; i++)
        [
          s.name, i + 1, s.stops[i].name,
          s.stops[i].at.lat.toStringAsFixed(5),
          s.stops[i].at.lon.toStringAsFixed(5),
          r.stopUse[i].round(),
          if (i < r.sectionKm.length) ...[
            r.sectionKm[i].toStringAsFixed(2), r.sectionRiders[i].round(),
            s.service.structureOf(i).label,
            r.sectionRevenueYen[i].round(), r.sectionCostYen[i].round(),
          ] else ...['', '', '', '', ''],
        ],
    const [],
    ['路線', '交通機関', '造り', '便数（片道/日）', '定員', '運賃（円）', '運賃（円/km）', '速さ（km/h）',
      '長さ（km）', '乗車（人/日・推計）', '輸送密度（人/日・推計）', '収入（円/日・推計）',
      '運行費（円/日・推計）', '建設費（億円・目安）'],
    for (final (s, r) in items)
      [
        s.name, s.mode.label, s.structure.label, s.trips, s.seats,
        s.fare.round(), s.farePerKm, s.speed.round(),
        r.lengthKm.toStringAsFixed(1), r.riders.round(), r.density.round(),
        r.revenueYen.round(), r.operatingCostYen.round(),
        r.constructionOku.round(),
      ],
  ];
  // 先頭の印は、Excel が UTF-8 と分かるようにするため
  return '\uFEFF${rows.map((r) => r.map(cell).join(',')).join('\r\n')}\r\n';
}
