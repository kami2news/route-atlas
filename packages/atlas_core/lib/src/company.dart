import 'dart:math' as math;

import 'assumptions.dart';
import 'fortune.dart';
import 'geo.dart';
import 'model.dart';
import 'scenario.dart';

/// 会社の 1 路線。[draft] は編集中の内容、[open] は走らせている内容。
class CompanyLine {
  const CompanyLine(
      {required this.draft, this.open, this.readyMonth = 0, this.cars = 0,
      this.id = 0, this.support, this.talk});
  final Scenario draft;
  final Scenario? open; // まだ着工していなければ null
  final int readyMonth; // 開業する月（会社を始めた月から数えた番号）
  final int cars; // 持っている車両（鉄道は両、バスは台、航空は席）
  final int id; // 会社の中で変わらない番号。0 は、まだ決まっていない
  final Support? support; // 受けている支援
  final (SupportKind, int)? talk; // 協議中の支援と、決まる月

  CompanyLine copyWith(
          {Scenario? draft, Scenario? Function()? open, int? readyMonth,
          int? cars, int? id, Support? Function()? support,
          (SupportKind, int)? Function()? talk}) =>
      CompanyLine(
          draft: draft ?? this.draft,
          open: open == null ? this.open : open(),
          readyMonth: readyMonth ?? this.readyMonth,
          cars: cars ?? this.cars,
          id: id ?? this.id,
          support: support == null ? this.support : support(),
          talk: talk == null ? this.talk : talk());

  /// 走らせている内容と違うところがあるか。
  bool get changed => open != null && open!.toLink() != draft.toLink();
}

/// 1 か月の決算（円）。
class MonthRecord {
  const MonthRecord(this.month, this.revenue, this.operating, this.interest,
      this.invested, this.cash, [this.support = 0, this.special = 0]);
  final int month;
  final double revenue, operating, interest;
  final double invested; // この月に払った建設費と車両の代金
  final double cash; // 月末の資金
  final double support; // 自治体から受け取った額
  final double special; // 出来事で払った額

  double get profit => revenue + support - operating - interest - special;

  List<num> toJson() => [
        month, revenue.round(), operating.round(), interest.round(),
        invested.round(), cash.round(),
        if (support != 0 || special != 0) ...[support.round(), special.round()],
      ];
  static MonthRecord fromJson(List<dynamic> j) {
    double v(int i) => (j[i] as num).toDouble();
    return MonthRecord(
        (j[0] as num).toInt(), v(1), v(2), v(3), v(4), v(5),
        j.length > 6 ? v(6) : 0, j.length > 7 ? v(7) : 0);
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
    this.difficulty = Difficulty.easy,
    this.startCash = 0,
    this.seed = 0,
    this.effects = const [],
    this.pending,
    this.news = const [],
    this.strained = 0,
    this.special = 0,
  });

  final String name;
  final bool managed; // 資金と工期のある「経営」か、自由に引けるか
  final double cash; // 円。0 より小さい分は借り入れ
  final int month; // 始めてからの月数。0 は 2027 年 4 月
  final double publicShare; // 建設費のうち、国や自治体が持つ割合
  final List<CompanyLine> lines;
  final List<MonthRecord> history; // 新しいものが後ろ
  final double invested; // 今月払った建設費と車両の代金
  final Difficulty difficulty;
  final double startCash; // はじめの資金
  final int seed; // 出来事の順番を決める数
  final List<Effect> effects; // 続いている影響
  final Incident? pending; // 選ぶのを待っている出来事
  final List<(int, String)> news; // 起きたこと（月、文）。新しいものが後ろ
  final int strained; // 借り入れの上限を超えている月数
  final double special; // 今月、出来事で払った額

  static const maxNews = 60;
  static const strainLimit = 12; // 上限を超えたまま、この月数で倒産

  /// 借り入れの上限を超えたまま 1 年たった。
  bool get bankrupt => strained >= strainLimit;

  /// 直近 12 か月の損益。
  double get yearProfit => history
      .skip(math.max(0, history.length - 12))
      .fold(0.0, (a, h) => a + h.profit);

  /// 借りられる上限。はじめの資金の一定の割合に、もうけの 10 年分を足す。
  double get creditLimit =>
      math.max(5e9, startCash * difficulty.credit) +
      math.max(0, yearProfit) * 10;

  /// 払えるか。払ったあとの借り入れが上限を超えるなら、着工できない。
  bool canPay(double yen) => yen <= 0 || cash - yen >= -creditLimit;

  static const maxLines = 30;
  static const maxHistory = 600;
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

  /// 推計のうち、いま実際に乗る割合。定着・難しさ・出来事を掛けたもの。
  double ridersRate(CompanyLine l) {
    if (!managed) return 1;
    final mode = (running(l) ?? l.draft).mode;
    return effects
        .where((e) => e.until > month && e.hits(l.id, mode))
        .fold(settled(l) * difficulty.riders(mode), (a, e) => a * e.riders);
  }

  /// 走らせる費用の倍率。出来事と上下分離を掛けたもの。
  double costRate(CompanyLine l) {
    if (!managed) return 1;
    final mode = (running(l) ?? l.draft).mode;
    return effects
        .where((e) => e.until > month && e.hits(l.id, mode))
        .fold(hasSupport(l, SupportKind.split) ? 1 - splitSaves : 1.0,
            (a, e) => a * e.cost);
  }

  bool hasSupport(CompanyLine l, [SupportKind? kind]) =>
      l.support != null &&
      l.support!.until > month &&
      (kind == null || l.support!.kind == kind);

  /// 1 日の収入・費用・補填。
  (double, double, double) moneyOf(CompanyLine l, Result r) {
    final revenue = r.revenueYen * ridersRate(l);
    final cost = r.operatingCostYen * costRate(l);
    return (
      revenue,
      cost,
      hasSupport(l, SupportKind.deficit) ? math.max(0, cost - revenue) / 2 : 0
    );
  }

  /// 番号の決まっていない路線に番号を付ける。
  Company identified() {
    if (lines.every((l) => l.id != 0)) return this;
    var next = lines.fold(0, (a, l) => math.max(a, l.id));
    return copyWith(lines: [
      for (final l in lines) l.id != 0 ? l : l.copyWith(id: ++next)
    ]);
  }

  /// 受けられる支援。理由があって受けられなければ、その文。
  (List<SupportKind>, String?) offersFor(CompanyLine l, Result r) {
    if (!managed || !runs(l)) return (const [], '開業してから相談できます。');
    if (hasSupport(l)) return (const [], '支援を受けている間は、次の相談はできません。');
    if (l.talk != null) return (const [], '協議しています。');
    if (month - l.readyMonth < 12) {
      return (const [], '開業して 1 年たつと、赤字の路線は自治体に相談できます。');
    }
    final (revenue, cost, _) = moneyOf(l, r);
    if (revenue >= cost) return (const [], '黒字の路線は、支援の対象になりません。');
    final mode = running(l)!.mode;
    if (mode == Mode.air) return (const [], '航空の路線は、支援の対象にしていません。');
    if (mode == Mode.bus) return (const [SupportKind.deficit], null);
    if (r.density * ridersRate(l) >= supportDensity) {
      return (
        const [],
        '鉄道は、輸送密度が 1 日 4,000 人より少ない路線だけが対象です。'
      );
    }
    return (SupportKind.values, null);
  }

  /// 支援の協議を始める。
  Company talk(int i, SupportKind kind) => withLine(
      i, lines[i].copyWith(talk: () => (kind, month + talkMonths)));

  Company _tell(String text) => copyWith(news: [
        ...news.skip(math.max(0, news.length + 1 - maxNews)),
        (month, text),
      ]);

  String _nameOf(int? id) {
    final i = lines.indexWhere((l) => l.id == id);
    return i < 0
        ? '路線'
        : lines[i].draft.name.isEmpty
            ? '路線 ${i + 1}'
            : lines[i].draft.name;
  }

  /// 待っている出来事の説明。
  String describe(Incident e) => e.describe(_nameOf(e.line));

  /// 出来事で、[choice] 番目を選ぶ。
  Company resolve(int choice) {
    final e = pending;
    if (e == null) return this;
    final pay = choice == 0 ? e.amount : 0.0;
    final effect = e.effectOf(choice, month);
    return copyWith(
      pending: () => null,
      cash: cash - pay,
      special: special + pay,
      effects: [...effects, ?effect],
    )._tell('${e.kind.title}：${e.kind.choices[choice]}');
  }

  Company copyWith({
    String? name, bool? managed, double? cash, int? month,
    double? publicShare, List<CompanyLine>? lines,
    List<MonthRecord>? history, double? invested, Difficulty? difficulty,
    double? startCash, int? seed, List<Effect>? effects,
    Incident? Function()? pending, List<(int, String)>? news, int? strained,
    double? special,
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
        difficulty: difficulty ?? this.difficulty,
        startCash: startCash ?? this.startCash,
        seed: seed ?? this.seed,
        effects: effects ?? this.effects,
        pending: pending == null ? this.pending : pending(),
        news: news ?? this.news,
        strained: strained ?? this.strained,
        special: special ?? this.special,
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
  /// 選ぶのを待っている出来事があるときと、倒産したあとは進まない。
  Company advance(List<Result?> results) {
    if (pending != null || bankrupt) return this;
    if (lines.any((l) => l.id == 0)) return identified().advance(results);
    var revenue = 0.0, operating = 0.0, support = 0.0;
    for (final (i, l) in lines.indexed) {
      final r = results[i];
      if (r == null || !runs(l)) continue;
      final (a, b, c) = moneyOf(l, r);
      revenue += a * daysPerMonth;
      operating += b * daysPerMonth;
      support += c * daysPerMonth;
    }
    final interest = math.max(0.0, -cash) * difficulty.interest / 12;
    final end = cash + revenue + support - operating - interest;
    final log = [
      ...history,
      MonthRecord(month, revenue, operating, interest, invested, end, support,
          special),
    ];
    var next = copyWith(
      cash: end,
      month: month + 1,
      invested: 0,
      special: 0,
      history: log.length > maxHistory
          ? log.sublist(log.length - maxHistory)
          : log,
      effects: [
        for (final e in effects)
          if (e.until > month + 1) e
      ],
    );
    next = next.copyWith(
        strained: next.cash < -next.creditLimit ? strained + 1 : 0);
    if (next.bankrupt) return next._tell('借り入れが上限を超えたまま 1 年たち、倒産しました');
    return next._settle()._happen(results);
  }

  /// 開業、支援の決定と終わりを知らせる。
  Company _settle() {
    var c = this;
    for (final (i, l) in lines.indexed) {
      if (l.open != null && l.readyMonth == month) {
        c = c._tell('「${_nameOf(l.id)}」が開業しました');
      }
      if (l.support != null && l.support!.until == month) {
        c = c
            .withLine(i, c.lines[i].copyWith(support: () => null))
            ._tell('「${_nameOf(l.id)}」の${l.support!.kind.label}が終わりました');
      }
      if (l.talk case (final kind, final at) when at <= month) {
        c = c
            .withLine(
                i,
                c.lines[i].copyWith(
                    talk: () => null,
                    support: () => Support(
                        kind, month + kind.months, l.open?.trips ?? 1)))
            ._tell('「${_nameOf(l.id)}」の${kind.label}が決まりました');
      }
    }
    return c;
  }

  Company _happen(List<Result?> results) {
    // 始めて半年と、前の知らせから 3 か月は、何も起きない
    if (month < 6 || (news.isNotEmpty && news.last.$1 > month - 3)) {
      return this;
    }
    final e = drawIncident(seed, month, monthOfYear, difficulty.chance, [
      for (final (i, l) in lines.indexed)
        if (runs(l))
          if (results[i] case final r?)
            LineState(
                l.id, running(l)!.mode,
                running(l)!.stops.map((s) => s.at.lat).reduce(math.max),
                r.revenueYen * ridersRate(l) * daysPerMonth,
                r.operatingCostYen * costRate(l) * daysPerMonth,
                l.cars * Assumptions.vehiclePrice(running(l)!.mode) *
                    (running(l)!.design?.priceRate(running(l)!.mode) ?? 1)),
    ]);
    if (e == null) return this;
    if (e.kind.choices.isNotEmpty) return copyWith(pending: () => e);
    final effect = e.effectOf(0, month);
    return copyWith(
      cash: cash - e.amount,
      special: special + e.amount,
      effects: [...effects, ?effect],
    )._tell('${e.kind.title}。${describe(e)}');
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        if (managed) ...{
          'managed': true,
          'cash': cash.round(),
          'month': month,
          'publicShare': publicShare,
          'invested': invested.round(),
          'difficulty': difficulty.name,
          'startCash': startCash.round(),
          'seed': seed,
          if (special != 0) 'special': special.round(),
          if (strained != 0) 'strained': strained,
          if (effects.isNotEmpty)
            'effects': [for (final e in effects) e.toJson()],
          if (pending != null) 'pending': pending!.toJson(),
          if (news.isNotEmpty) 'news': [for (final (m, s) in news) [m, s]],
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
                if (l.id != 0) 'id': l.id,
                if (l.support != null) 'support': l.support!.toJson(),
                if (l.talk case (final kind, final at)) 'talk': [kind.name, at],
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
      // 難しさのない記録は、前の版の「経営」。同じ条件のまま続ける
      difficulty: Difficulty.values
              .where((d) => d.name == j['difficulty'])
              .firstOrNull ??
          Difficulty.easy,
      startCash: j['startCash'] == null && j['managed'] == true
          ? 3e11
          : number('startCash', 0, 1e16),
      seed: number('seed', 0, 1e9).toInt(),
      special: number('special', 0, 1e15),
      strained: number('strained', 0, 1200).toInt(),
      effects: [
        if (j['effects'] case final List<dynamic> e)
          for (final v in e.take(50))
            Effect.fromJson((v as Map).cast<String, dynamic>()),
      ],
      pending: j['pending'] == null
          ? null
          : Incident.fromJson((j['pending'] as Map).cast<String, dynamic>()),
      news: [
        if (j['news'] case final List<dynamic> n)
          for (final v in n.take(maxNews))
            (((v as List)[0] as num).toInt(), '${v[1]}'),
      ],
      history: [
        if (j['history'] case final List<dynamic> h)
          for (final v in h.take(maxHistory)) MonthRecord.fromJson(v as List),
      ],
      lines: [
        for (final l in (j['lines'] as List).take(maxLines))
          _line((l as Map).cast<String, dynamic>()),
      ],
    ).identified();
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
      id: whole(j['id']),
      support: j['support'] == null
          ? null
          : Support.fromJson(j['support'] as List),
      talk: j['talk'] == null
          ? null
          : (
              SupportKind.values.byName((j['talk'] as List)[0] as String),
              ((j['talk'] as List)[1] as num).toInt()
            ),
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
    (math.max(0, cars - line.cars) +
            // 形や座席を変えたら、持っている車両を改造する（新車の 2 割、仮定）
            (line.open != null && line.open!.design != s.design
                ? math.min(cars, line.cars) * 0.2
                : 0)) *
        Assumptions.vehiclePrice(s.mode) *
        (s.design?.priceRate(s.mode) ?? 1),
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
  const Transfer(this.lines, this.name, this.at);
  final Set<int> lines; // 路線の番号
  final String name;
  final LatLon at;
}

/// 空港と駅は 1.5 km、ほかは 0.5 km 以内なら乗り継げるとみなす。
List<Transfer> transfersOf(List<Scenario?> lines) {
  final found = <(Set<int>, String, Set<(int, int)>, LatLon)>[];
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
            found.add(({i, j}, s.name, here, s.at));
          } else {
            same.$1.addAll([i, j]);
            same.$3.addAll(here);
          }
        }
      }
    }
  }
  return [for (final f in found) Transfer(f.$1, f.$2, f.$4)];
}
