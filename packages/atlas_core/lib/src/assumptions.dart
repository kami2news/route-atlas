import 'dart:math' as math;

enum Mode {
  rail('鉄道'),
  bus('バス'),
  air('航空');

  const Mode(this.label);
  final String label;
}

/// 路線の造り。建設費の目安は、実在の路線の総額を長さで割った値（docs/design.md）。
enum Structure {
  lrt('路面', 47, '芳賀・宇都宮 LRT 684 億円 / 14.6 km'),
  elevated('高架中心', 139, 'つくばエクスプレス 8,081 億円 / 58.3 km'),
  tunnel('地下', 221, '福岡市 七隈線 2,811 億円 / 12.7 km'),
  existing('既存線', 0, '今ある線路を使い、新しく造らない'),
  road('道路', 0, '道路の整備費は含まない'),
  air('空路', 0, '空港の整備費は含まない');

  const Structure(this.label, this.okuPerKm, this.basis);
  final String label;
  final double okuPerKm; // 億円 / km
  final String basis;
}

/// 交通機関ごとの仮定値。
///
/// 「ふつうの運行」（便数・速さ・運賃）は、推計のもとになった実績の路線が
/// 平均でこのくらいだろうという仮定で、実測ではない。
/// 運賃・便数・速さの効き方は、日本で調べられた弾力性に合わせた（docs/design.md）。
class Assumptions {
  const Assumptions({
    required this.detour,
    required this.refTrips,
    required this.refSpeed,
    required this.maxWaitMinutes,
    required this.valueOfTimeYenPerMin,
    required this.logitScaleMinutes,
    required this.turnaroundMinutes,
  });

  final double detour; // 直線距離に対する道のり
  final double refTrips; // ふつうの便数（片道・1 日）
  final double refSpeed; // ふつうの平均の速さ（km/h）
  final double maxWaitMinutes; // 本数が少ないときの待ち時間の上限
  final double valueOfTimeYenPerMin; // 何円の差を 1 分の差と同じに扱うか
  final double logitScaleMinutes;
  final double turnaroundMinutes;

  static const rail = Assumptions(
    detour: 1.13, refTrips: 100, refSpeed: 35, maxWaitMinutes: 30,
    valueOfTimeYenPerMin: 28, logitScaleMinutes: 10,
    turnaroundMinutes: 8,
  );
  static const bus = Assumptions(
    detour: 1.25, refTrips: 50, refSpeed: 12, maxWaitMinutes: 30,
    valueOfTimeYenPerMin: 23, logitScaleMinutes: 10,
    turnaroundMinutes: 8,
  );
  static const air = Assumptions(
    detour: 1.06, refTrips: 10, refSpeed: 600, maxWaitMinutes: 60,
    valueOfTimeYenPerMin: 100, logitScaleMinutes: 60,
    turnaroundMinutes: 45,
  );

  static Assumptions of(Mode m) => switch (m) {
        Mode.rail => rail,
        Mode.bus => bus,
        Mode.air => air,
      };

  /// 距離に応じたふつうの運賃（仮定）。
  static double refFare(Mode m, double km) => switch (m) {
        Mode.rail => 250 + 16 * math.max(0.0, km - 10),
        Mode.bus => 230,
        Mode.air => 8000 + 8 * km,
      };

  /// 単線の建設費は、複線の 85 %（国土交通省が新幹線で試算した値）。
  static const singleTrackCost = 0.85;

  /// 車両の値段（円）。鉄道は 1 両、バスは 1 台、航空は 1 席あたり。
  /// バスは、自動運転バス 1.1 億円が既存の 4〜5 倍という国の調査から。鉄道と航空は仮定。
  static double vehiclePrice(Mode m) => switch (m) {
        Mode.rail => 1.5e8,
        Mode.bus => 2.4e7,
        Mode.air => 6e7,
      };

  /// 鉄道の 1 両の定員の目安。編成の両数を定員から求めるのに使う。
  static const seatsPerCar = 150;

  /// 走らせる費用（円 / km）。鉄道は 1 両、バスは 1 台、航空は 1 席あたり。
  /// 鉄道: 営業費 ÷ 車両キロ（2024 年度）。大手民鉄 15 社 577 円、地下鉄 10 事業者 1,093 円。
  /// バス: 乗合バスの実車走行キロ当たり原価 604 円（2024 年度、30 両以上の事業者の平均）。
  /// 航空: 仮置き。
  static double unitCost(Mode m, Structure s) => switch (m) {
        Mode.rail => s == Structure.tunnel ? 1093 : 577,
        Mode.bus => 604,
        Mode.air => 13,
      };
}
