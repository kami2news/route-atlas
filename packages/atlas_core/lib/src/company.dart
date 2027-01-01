import 'dart:math' as math;

import 'assumptions.dart';
import 'model.dart';
import 'scenario.dart';

/// 会社の 1 路線。[draft] は編集中の内容、[open] は走らせている内容。
class CompanyLine {
  const CompanyLine(
      {required this.draft, this.open, this.readyMonth = 0, this.cars = 0});
  final Scenario draft;
  final Scenario? open; // まだ着工していなければ null
  final int readyMonth; // 開業する月（会社を始めた月から数えた番号）
  final int cars; // 持っている車両（鉄道は両、バスは台、航空は席）

  CompanyLine copyWith(
          {Scenario? draft, Scenario? Function()? open, int? readyMonth,
          int? cars}) =>
      CompanyLine(
          draft: draft ?? this.draft,
          open: open == null ? this.open : open(),
          readyMonth: readyMonth ?? this.readyMonth,
          cars: cars ?? this.cars);

  /// 走らせている内容と違うところがあるか。
  bool get changed => open != null && open!.toLink() != draft.toLink();
}

/// 1 か月の決算（円）。
class MonthRecord {
  const MonthRecord(this.month, this.revenue, this.operating, this.interest,
      this.invested, this.cash);
  final int month;
  final double revenue, operating, interest;
  final double invested; // この月に払った建設費と車両の代金
  final double cash; // 月末の資金

  double get profit => revenue - operating - interest;

  List<num> toJson() => [
        month, revenue.round(), operating.round(), interest.round(),
        invested.round(), cash.round(),
      ];
  static MonthRecord fromJson(List<dynamic> j) {
    double v(int i) => (j[i] as num).toDouble();
    return MonthRecord(
        (j[0] as num).toInt(), v(1), v(2), v(3), v(4), v(5));
  }
}

/// 鉄道・バス・航空の路線を持つ、交通の会社。
class Company {
  const Company({
    this.name = '',
    this.managed = false,
    this.cash = 0,
    this.month = 0,
    this.publicShare = 0,
    this.lines = const [],
    this.history = const [],
    this.invested = 0,
  });

  final String name;
  final bool managed; // 資金と工期のある「経営」か、自由に引けるか
  final double cash; // 円。0 より小さい分は借り入れ
  final int month; // 始めてからの月数。0 は 2027 年 4 月
  final double publicShare; // 建設費のうち、国や自治体が持つ割合
  final List<CompanyLine> lines;
  final List<MonthRecord> history; // 新しいものが後ろ
  final double invested; // 今月払った建設費と車両の代金

  static const maxLines = 30;
  static const maxHistory = 600;
  static const interestPerYear = 0.015;
  static const daysPerMonth = 365 / 12;

  int get year => 2027 + (month + 3) ~/ 12;
  int get monthOfYear => (month + 3) % 12 + 1;

  /// 走っているか。「経営」でなければ、引いた路線はすぐに走る。
  bool runs(CompanyLine l) =>
      running(l) != null && (!managed || l.readyMonth <= month);

  /// 走らせる内容。まだ開業していない工事中の路線でも返す。
  Scenario? running(CompanyLine l) {
    final s = managed ? l.open : l.draft;
    return s == null || s.stops.length < 2 ? null : s;
  }

  /// 開業してからの月数に応じた、客の定着の割合。
  /// 開業直後は 6 割で、2 年ほどかけて増えるものとする（仮定）。
  double settled(CompanyLine l) => managed
      ? 1 - 0.4 * math.exp(-math.max(0, month - l.readyMonth) / 24)
      : 1;

  Company copyWith({
    String? name, bool? managed, double? cash, int? month,
    double? publicShare, List<CompanyLine>? lines,
    List<MonthRecord>? history, double? invested,
  }) =>
      Company(
        name: name ?? this.name,
        managed: managed ?? this.managed,
        cash: cash ?? this.cash,
        month: month ?? this.month,
        publicShare: publicShare ?? this.publicShare,
        lines: lines ?? this.lines,
        history: history ?? this.history,
        invested: invested ?? this.invested,
      );

  Company withLine(int i, CompanyLine line) =>
      copyWith(lines: [...lines]..[i] = line);

  /// 着工するか、走っている路線に変更を反映する。
  Company build(int i, Quote quote) {
    final l = lines[i];
    return withLine(
      i,
      l.copyWith(
        open: () => l.draft,
        readyMonth: l.open == null ? month + quote.months : l.readyMonth,
        cars: math.max(l.cars, quote.cars),
      ),
    ).copyWith(cash: cash - quote.total, invested: invested + quote.total);
  }

  /// 1 か月進める。[results] は、路線ごとの 1 日の結果（走らせる内容がなければ null）。
  Company advance(List<Result?> results) {
    var revenue = 0.0, operating = 0.0;
    for (final (i, l) in lines.indexed) {
      final r = results[i];
      if (r == null || !runs(l)) continue;
      revenue += r.revenueYen * settled(l) * daysPerMonth;
      operating += r.operatingCostYen * daysPerMonth;
    }
    final interest = math.max(0.0, -cash) * interestPerYear / 12;
    final end = cash + revenue - operating - interest;
    final log = [
      ...history,
      MonthRecord(month, revenue, operating, interest, invested, end),
    ];
    return copyWith(
      cash: end,
      month: month + 1,
      invested: 0,
      history: log.length > maxHistory
          ? log.sublist(log.length - maxHistory)
          : log,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        if (managed) ...{
          'managed': true,
          'cash': cash.round(),
          'month': month,
          'publicShare': publicShare,
          'invested': invested.round(),
          'history': [for (final h in history) h.toJson()],
        },
        'lines': [
          for (final l in lines)
            {
              'draft': l.draft.toJson(),
              if (l.open != null) ...{
                // 同じ内容を 2 度書かない
                'open': l.changed ? l.open!.toJson() : true,
                'ready': l.readyMonth,
                'cars': l.cars,
              },
            }
        ],
      };

  /// 形式が違えば例外を投げる。
  factory Company.fromJson(Map<String, dynamic> j) {
    double number(String key, double min, double max) {
      final v = j[key];
      return v is num && v.isFinite
          ? v.toDouble().clamp(min, max).toDouble()
          : math.max(0, min);
    }

    return Company(
      name: j['name'] is String ? j['name'] as String : '',
      managed: j['managed'] == true,
      cash: number('cash', -1e15, 1e16),
      month: number('month', 0, 12000).toInt(),
      publicShare: number('publicShare', 0, 1),
      invested: number('invested', 0, 1e15),
      history: [
        if (j['history'] case final List<dynamic> h)
          for (final v in h.take(maxHistory)) MonthRecord.fromJson(v as List),
      ],
      lines: [
        for (final l in (j['lines'] as List).take(maxLines))
          _line((l as Map).cast<String, dynamic>()),
      ],
    );
  }

  static CompanyLine _line(Map<String, dynamic> j) {
    Scenario read(Object? v) =>
        Scenario.fromJson((v as Map).cast<String, dynamic>());
    final draft = read(j['draft']);
    final open = j['open'];
    int whole(Object? v) =>
        v is num && v.isFinite ? v.toInt().clamp(0, 10000000) : 0;
    return CompanyLine(
      draft: draft,
      open: open == null ? null : open == true ? draft : read(open),
      readyMonth: whole(j['ready']),
      cars: whole(j['cars']),
    );
  }
}

/// 着工や変更にかかるお金と期間。
class Quote {
  const Quote(this.construction, this.publicPart, this.vehicles, this.cars,
      this.months);
  final double construction; // 建設費の総額（円）
  final double publicPart; // そのうち国や自治体が持つ分
  final double vehicles; // 新しく買う車両の代金
  final int cars; // 持つことになる車両
  final int months; // 開業までの月数（初めて着工するとき）

  double get total => construction - publicPart + vehicles;
}

/// 工期（月、仮定）。実際の鉄道は 10 年前後かかることが多いが、進めやすいように短くしてある。
int buildMonths(Scenario s) => switch (s.mode) {
      Mode.bus => 1,
      Mode.air => 3,
      Mode.rail => [
          for (final i in Iterable<int>.generate(s.stops.length - 1))
            switch (s.service.structureOf(i)) {
              Structure.tunnel => 48,
              Structure.existing => 6,
              Structure.lrt => 24,
              _ => 36,
            }
        ].fold(1, math.max),
    };

/// [line] の編集中の内容にするためのお金。[now] は編集中、[before] は走らせている内容の結果。
/// 前と同じ場所・形・造りの区間には払わない。単線を複線にするときは、差の分だけ払う。
Quote quoteFor(Company c, CompanyLine line, Result now, Result? before) {
  final s = line.draft;
  Map<String, double> sections(Scenario s, Result r) => {
        for (var i = 0; i < s.stops.length - 1; i++)
          _sectionKey(s, i): r.sectionKm[i] * s.service.okuPerKmOf(i) * 1e8
      };
  final old = line.open == null || before == null
      ? const <String, double>{}
      : sections(line.open!, before);
  var construction = 0.0;
  for (var i = 0; i < s.stops.length - 1; i++) {
    final cost = now.sectionKm[i] * s.service.okuPerKmOf(i) * 1e8;
    construction += math.max(0, cost - (old[_sectionKey(s, i)] ?? 0));
  }
  final cars = now.vehicles * s.service.carsPerUnit;
  return Quote(
    construction,
    construction * c.publicShare,
    math.max(0, cars - line.cars) * Assumptions.vehiclePrice(s.mode),
    math.max(cars, line.cars),
    buildMonths(s),
  );
}

String _sectionKey(Scenario s, int i) {
  final a = s.stops[i], b = s.stops[i + 1];
  String at(Stop p) =>
      '${p.at.lat.toStringAsFixed(4)},${p.at.lon.toStringAsFixed(4)}';
  // 逆向きに引き直しても、同じ区間とみなす
  final ends = [at(a), at(b)]..sort();
  final via = [
    for (final p in a.via)
      '${p.lat.toStringAsFixed(4)},${p.lon.toStringAsFixed(4)}'
  ]..sort();
  return '$ends$via${s.service.structureOf(i).name}';
}

/// 違う路線どうしで歩いて乗り継げる場所。
class Transfer {
  const Transfer(this.lines, this.name);
  final Set<int> lines; // 路線の番号
  final String name;
}

/// 空港と駅は 1.5 km、ほかは 0.5 km 以内なら乗り継げるとみなす。
List<Transfer> transfersOf(List<Scenario?> lines) {
  final found = <(Set<int>, String, Set<(int, int)>)>[];
  for (var i = 0; i < lines.length; i++) {
    for (var j = i + 1; j < lines.length; j++) {
      final a = lines[i], b = lines[j];
      if (a == null || b == null) continue;
      final air = a.mode == Mode.air || b.mode == Mode.air;
      for (final (p, s) in a.stops.indexed) {
        for (final (q, t) in b.stops.indexed) {
          if (s.at.kmTo(t.at) > (air ? 1.5 : 0.5)) continue;
          final here = {(i, p), (j, q)};
          final same =
              found.where((f) => f.$3.any(here.contains)).firstOrNull;
          if (same == null) {
            found.add(({i, j}, s.name, here));
          } else {
            same.$1.addAll([i, j]);
            same.$3.addAll(here);
          }
        }
      }
    }
  }
  return [for (final f in found) Transfer(f.$1, f.$2)];
}
