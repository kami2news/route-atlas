import 'dart:math' as math;

import 'assumptions.dart';

/// 経営の難しさ。
/// 鉄道の客の割合は、新しく開業した 16 路線の「実績 ÷ 推計」から取った。
/// ふつうは真ん中の値、きびしいは下から 3 分の 1 の値。ほかは仮定。
enum Difficulty {
  easy('やさしい', rail: 1, other: 1, chance: 0.05, interest: 0.015, credit: 1),
  normal('ふつう', rail: 0.82, other: 1, chance: 0.1, interest: 0.02, credit: 0.5),
  hard('きびしい', rail: 0.55, other: 0.85, chance: 0.16, interest: 0.03,
      credit: 0.2);

  const Difficulty(this.label,
      {required this.rail,
      required this.other,
      required this.chance,
      required this.interest,
      required this.credit});
  final String label;
  final double rail, other; // 推計のうち、実際に乗る割合
  final double chance; // 出来事が起きる割合（1 か月あたり）
  final double interest; // 借り入れの利子（年）
  final double credit; // はじめの資金の何倍まで借りられるか

  double riders(Mode m) => m == Mode.rail ? rail : other;
}

/// 一定の期間、客や費用を増減させるもの。[line] が null なら全路線。
class Effect {
  const Effect(this.label, this.until,
      {this.line, this.mode, this.riders = 1, this.cost = 1});
  final String label;
  final int until; // この月の前の月まで続く
  final int? line; // 路線の id
  final Mode? mode;
  final double riders, cost; // 倍率

  bool hits(int id, Mode m) =>
      (line == null || line == id) && (mode == null || mode == m);

  Map<String, dynamic> toJson() => {
        'label': label, 'until': until,
        if (line != null) 'line': line,
        if (mode != null) 'mode': mode!.name,
        if (riders != 1) 'riders': riders,
        if (cost != 1) 'cost': cost,
      };
  static Effect fromJson(Map<String, dynamic> j) {
    double rate(String k) =>
        ((j[k] as num?) ?? 1).toDouble().clamp(0.1, 10).toDouble();
    return Effect('${j['label']}', (j['until'] as num).toInt(),
        line: (j['line'] as num?)?.toInt(),
        mode: Mode.values.where((m) => m.name == j['mode']).firstOrNull,
        riders: rate('riders'), cost: rate('cost'));
  }
}

/// 出来事の種類。数字はすべてゲーム用の仮定。
enum EventKind {
  typhoon('台風が上陸'),
  snow('大雪'),
  energy('電気と燃料の値上がり'),
  boom('沿線の景気が上向き'),
  slump('景気の落ち込み'),
  town('沿線に大きな開発の話', choices: ['協力金を払う', '見送る']),
  fair('沿線で大きな催し', choices: ['臨時便を出す', 'ふだんどおり走らせる']),
  staff('人手が足りない', choices: ['待遇を良くする', '便を間引いてしのぐ']),
  fault('車両の不具合が続く', choices: ['一斉に点検する', '様子を見る']),
  rival('競争相手が登場', choices: ['宣伝と割引で迎え撃つ', '何もしない']);

  const EventKind(this.title, {this.choices = const []});
  final String title;
  final List<String> choices; // 空なら、知らせるだけ
}

/// 起きた出来事。[amount] は、1 つ目を選んだときに払う額（知らせるだけのものは払った額）。
class Incident {
  const Incident(this.kind, this.month, this.amount, {this.line});
  final EventKind kind;
  final int month;
  final double amount;
  final int? line;

  /// 選んだあとに続く影響。
  Effect? effectOf(int choice, int now) => switch ((kind, choice)) {
        (EventKind.town, 0) =>
          Effect('沿線の開発', now + 120, line: line, riders: 1.1),
        (EventKind.fair, 0) =>
          Effect('沿線の催し', now + 1, line: line, riders: 1.4),
        (EventKind.fair, _) =>
          Effect('沿線の催し', now + 1, line: line, riders: 1.1),
        (EventKind.staff, 0) => Effect('待遇の改善', now + 60, cost: 1.04),
        (EventKind.staff, _) => Effect('便の間引き', now + 12, riders: 0.93),
        (EventKind.fault, 0) => null,
        (EventKind.fault, _) =>
          Effect('車両の不具合', now + 24, line: line, riders: 0.96, cost: 1.05),
        (EventKind.rival, 0) =>
          Effect('競争相手', now + 36, line: line, riders: 0.98),
        (EventKind.rival, _) =>
          Effect('競争相手', now + 36, line: line, riders: 0.92),
        (EventKind.typhoon, _) => Effect('台風', now + 1, riders: 0.9),
        (EventKind.snow, _) => Effect('大雪', now + 1, riders: 0.9, cost: 1.1),
        (EventKind.energy, _) => Effect('電気と燃料の値上がり', now + 12, cost: 1.08),
        (EventKind.boom, _) => Effect('好景気', now + 18, riders: 1.05),
        (EventKind.slump, _) => Effect('不景気', now + 18, riders: 0.95),
        _ => null,
      };

  /// [name] は、関係する路線の名前。
  String describe(String name) => switch (kind) {
        EventKind.typhoon => '計画運休と復旧で、この月の客が 1 割減ります。',
        EventKind.snow => '雪かきと運休で、この月は客が 1 割減り、費用が 1 割増えます。',
        EventKind.energy => '走らせる費用が、1 年間 8 % 増えます。',
        EventKind.boom => '全路線の客が、1 年半のあいだ 5 % 増えます。',
        EventKind.slump => '全路線の客が、1 年半のあいだ 5 % 減ります。',
        EventKind.town => '「$name」の沿線に、住宅と店の計画があります。'
            '協力金を払うと、客が 10 年間 10 % 増えます。',
        EventKind.fair => '「$name」の沿線に、たくさんの人が来ます。'
            '臨時便を出すと、この月の客が 4 割増えます。出さなければ 1 割増です。',
        EventKind.staff => '待遇を良くすると、費用が 5 年間 4 % 増えます。'
            '便を間引くと、客が 1 年間 7 % 減ります。',
        EventKind.fault => '「$name」の車両に不具合が続いています。'
            '点検しなければ、2 年間、客が 4 % 減り、費用が 5 % 増えます。',
        EventKind.rival => '「$name」と並ぶ、別の会社の便が始まりました。'
            '何もしなければ、客が 3 年間 8 % 減ります。迎え撃てば 2 % で済みます。',
      };

  Map<String, dynamic> toJson() => {
        'kind': kind.name, 'month': month, 'amount': amount.round(),
        if (line != null) 'line': line,
      };
  static Incident fromJson(Map<String, dynamic> j) => Incident(
      EventKind.values.byName(j['kind'] as String),
      (j['month'] as num).toInt(),
      math.max(0, (j['amount'] as num).toDouble()),
      line: (j['line'] as num?)?.toInt());
}

/// 走っている路線の、出来事を選ぶのに使う中身。
class LineState {
  const LineState(this.id, this.mode, this.latitude, this.revenue,
      this.operating, this.vehicles);
  final int id;
  final Mode mode;
  final double latitude; // いちばん北の停留所
  final double revenue, operating; // 1 か月（円）
  final double vehicles; // 車両の値段の合計（円）
}

/// この月に起きる出来事。同じ [seed] と [month] なら、いつも同じものが起きる。
Incident? drawIncident(
    int seed, int month, int monthOfYear, double chance, List<LineState> lines) {
  if (lines.isEmpty) return null;
  final random = math.Random((seed * 7919 + month * 104729) & 0x3fffffff);
  if (random.nextDouble() >= chance) return null;
  final ground = [
    for (final l in lines)
      if (l.mode != Mode.air) l
  ];
  final snowy = lines.any((l) => l.latitude > 36.5);
  final pool = [
    if (monthOfYear >= 8 && monthOfYear <= 10) ...[
      EventKind.typhoon, EventKind.typhoon,
    ],
    if ((monthOfYear == 12 || monthOfYear <= 2) && snowy) ...[
      EventKind.snow, EventKind.snow,
    ],
    EventKind.energy, EventKind.boom, EventKind.slump, EventKind.staff,
    if (ground.isNotEmpty) EventKind.town,
    EventKind.fair, EventKind.fault, EventKind.rival,
  ];
  final kind = pool[random.nextInt(pool.length)];
  final some = kind == EventKind.town ? ground : lines;
  final line = some[random.nextInt(some.length)];
  final all = lines.fold(0.0, (a, l) => a + l.operating);
  return switch (kind) {
    EventKind.typhoon || EventKind.snow => Incident(kind, month, all * 0.1),
    EventKind.energy ||
    EventKind.boom ||
    EventKind.slump ||
    EventKind.staff =>
      Incident(kind, month, 0),
    EventKind.town =>
      Incident(kind, month, line.revenue * 6, line: line.id),
    EventKind.fair =>
      Incident(kind, month, line.operating * 0.2, line: line.id),
    EventKind.fault =>
      Incident(kind, month, line.vehicles * 0.02, line: line.id),
    EventKind.rival =>
      Incident(kind, month, line.revenue * 0.8, line: line.id),
  };
}

/// 自治体の支援。
enum SupportKind {
  deficit('赤字の補填', 60),
  split('上下分離', 120);

  const SupportKind(this.label, this.months);
  final String label;
  final int months; // 続く期間

  String get body => switch (this) {
        SupportKind.deficit => '5 年間、この路線の赤字の半分を受け取ります。',
        SupportKind.split =>
          '10 年間、線路と駅を自治体が持ち、走らせる費用が 3 割減ります。',
      };
}

class Support {
  const Support(this.kind, this.until, this.trips);
  final SupportKind kind;
  final int until;
  final int trips; // 約束した便数。これより減らせない

  List<Object> toJson() => [kind.name, until, trips];
  static Support fromJson(List<dynamic> j) => Support(
      SupportKind.values.byName(j[0] as String),
      (j[1] as num).toInt(), (j[2] as num).toInt());
}

/// 上下分離で減る費用の割合（仮定）。
const splitSaves = 0.3;

/// 鉄道の支援は、輸送密度がこれより小さい路線だけ。国の鉄道事業再構築事業の目安。
const supportDensity = 4000;

/// 協議にかかる月数（仮定）。
const talkMonths = 6;
