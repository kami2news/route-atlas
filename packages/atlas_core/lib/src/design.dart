import 'dart:math' as math;

import 'assumptions.dart';

/// 先頭の形。
enum Nose {
  flat('箱形', 1),
  slant('くさび形', 1.02),
  round('丸形', 1.05),
  bullet('流線形', 1.15);

  const Nose(this.label, this.price);
  final String label;
  final double price; // 値段の倍率（仮定）
}

/// 座席。[room] は 1 両の定員の増減、[ease] は乗っている時間の感じ方の倍率。どれも仮定。
enum Seat {
  long('ロングシート', 0, 1, 1),
  semi('セミクロス', -10, 1.02, 0.985),
  cross('クロスシート', -30, 1.05, 0.97),
  recline('リクライニング', -70, 1.1, 0.94);

  const Seat(this.label, this.room, this.price, this.ease);
  final String label;
  final int room;
  final double price, ease;
}

enum Livery {
  band('細い帯'),
  lower('下半分'),
  window('窓まわり'),
  full('全体');

  const Livery(this.label);
  final String label;
}

enum Power {
  electric('電車'),
  diesel('ディーゼル');

  const Power(this.label);
  final String label;
}

/// 車体の大きさ。(名前, 定員, 値段の倍率)。鉄道の値段は 1 両、バスは 1 台、航空は 1 席あたり。
List<(String, int, double)> sizesOf(Mode m) => switch (m) {
      Mode.rail => const [('20 m 級', 150, 1), ('18 m 級', 132, 0.9)],
      Mode.bus => const [
          ('ふつう', 70, 1), ('連節（18 m）', 120, 3), ('観光タイプ', 45, 1.6),
        ],
      Mode.air => const [
          ('プロペラ機', 70, 1), ('小型ジェット', 180, 1), ('大型ジェット', 350, 1),
        ],
    };

/// 自分で決めた車両。見た目と、定員・値段・停車時間・乗り心地に効く。
class Design {
  const Design(
      {this.size = 0,
      this.nose = Nose.flat,
      this.doors = 4,
      this.seat = Seat.long,
      this.paint = Livery.band,
      this.power = Power.electric,
      this.color});
  final int size;
  final Nose nose;
  final int doors; // 片側の扉の数
  final Seat seat;
  final Livery paint;
  final Power power;
  final int? color; // 0xRRGGBB。null なら路線の色

  static int maxDoors(Mode m) => switch (m) {
        Mode.rail => 6, Mode.bus => 3, Mode.air => 2 };

  /// よくある組み合わせ。
  static List<(String, Design)> presets(Mode m) => switch (m) {
        Mode.rail => const [
            ('通勤形', Design()),
            ('近郊形',
              Design(nose: Nose.slant, doors: 3, seat: Seat.semi,
                  paint: Livery.window)),
            ('特急形',
              Design(nose: Nose.bullet, doors: 1, seat: Seat.recline,
                  paint: Livery.full)),
            ('ローカル形',
              Design(size: 1, doors: 2, seat: Seat.semi, paint: Livery.lower,
                  power: Power.diesel)),
          ],
        Mode.bus => const [
            ('路線バス', Design(doors: 2)),
            ('連節バス', Design(size: 1, doors: 3, paint: Livery.lower)),
            ('観光バス',
              Design(size: 2, doors: 1, seat: Seat.recline,
                  paint: Livery.full)),
          ],
        Mode.air => const [
            ('プロペラ機', Design(doors: 1)),
            ('小型ジェット', Design(size: 1, doors: 2)),
            ('大型ジェット', Design(size: 2, doors: 2, paint: Livery.window)),
          ],
      };

  /// 1 両（1 台・1 機）の定員。
  int capacity(Mode m) {
    final base = sizesOf(m)[size].$2;
    return switch (m) {
      Mode.rail => math.max(
          40, base + seat.room + const [-24, -14, -6, 0, 6, 10][doors - 1]),
      // 観光タイプは、もとから全員が座る
      Mode.bus => size == 2 ? base : base + (seat.room * 0.3).round(),
      Mode.air => seat == Seat.recline ? (base * 0.8).round() : base,
    };
  }

  /// 車両の値段の倍率。
  double priceRate(Mode m) => m == Mode.air
      ? 1 / (seat == Seat.recline ? 0.8 : 1) // 1 席あたりなので、席を減らすと割高
      : sizesOf(m)[size].$3 * seat.price * (m == Mode.rail ? nose.price : 1);

  /// 1 か所に止まるごとに延びる時間（分）。扉が少ないほど乗り降りに時間がかかる。
  double extraDwell(Mode m) => switch (m) {
        Mode.rail => const [0.35, 0.17, 0.05, 0.0, -0.03, -0.05][doors - 1] +
            (seat.index >= Seat.cross.index ? 0.05 : 0),
        Mode.bus => const [0.08, 0.0, -0.04][doors - 1],
        Mode.air => 0,
      };

  /// 乗っている時間の感じ方の倍率。
  double get ease => seat.ease;

  Design copyWith({int? size, Nose? nose, int? doors, Seat? seat,
          Livery? paint, Power? power, int? Function()? color}) =>
      Design(
          size: size ?? this.size,
          nose: nose ?? this.nose,
          doors: doors ?? this.doors,
          seat: seat ?? this.seat,
          paint: paint ?? this.paint,
          power: power ?? this.power,
          color: color == null ? this.color : color());

  Map<String, dynamic> toJson() => {
        'size': size, 'nose': nose.name, 'doors': doors, 'seat': seat.name,
        'paint': paint.name, 'power': power.name,
        if (color != null) 'color': color,
      };

  static Design fromJson(Map<dynamic, dynamic> j, Mode m) {
    T pick<T extends Enum>(List<T> all, String key) =>
        all.where((v) => v.name == j[key]).firstOrNull ?? all.first;
    int whole(String key, int from, int to, int base) =>
        j[key] is num && (j[key] as num).isFinite
            ? (j[key] as num).round().clamp(from, to)
            : base;
    return Design(
      size: whole('size', 0, sizesOf(m).length - 1, 0),
      nose: pick(Nose.values, 'nose'),
      doors: whole('doors', 1, maxDoors(m), maxDoors(m) < 4 ? maxDoors(m) : 4),
      seat: pick(Seat.values, 'seat'),
      paint: pick(Livery.values, 'paint'),
      power: pick(Power.values, 'power'),
      color: j['color'] is num ? whole('color', 0, 0xFFFFFF, 0) : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Design && '${other.toJson()}' == '${toJson()}';
  @override
  int get hashCode => '${toJson()}'.hashCode;
}
