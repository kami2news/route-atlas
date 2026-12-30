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
  road('道路', 0, '道路の整備費は含まない'),
  air('空路', 0, '空港の整備費は含まない');

  const Structure(this.label, this.okuPerKm, this.basis);
  final String label;
  final double okuPerKm; // 億円 / km
  final String basis;
}

/// 交通機関ごとの仮定値。運行費の単価（バス・鉄道）以外は実測ではない。
class Assumptions {
  const Assumptions({
    required this.catchmentKm,
    required this.decayKm,
    required this.detour,
    required this.accessSpeedKmh,
    required this.fixedMinutes,
    required this.tripsPerPersonDay,
    required this.destinationKm,
    required this.destinationRadiusKm,
    required this.peakShare,
    required this.costPerVehicleKm,
    required this.costPerVehicleHour,
    this.otherSpeedKmh = 25,
    this.otherFixedMinutes = 5,
    this.otherYenPerKm = 20,
    this.valueOfTimeYenPerMin = 40,
    this.logitScaleMinutes = 10,
    this.turnaroundMinutes = 8,
  });

  final double catchmentKm; // 停留所を使う人が住む範囲
  final double decayKm; // 距離で利用が減る速さ
  final double detour; // 直線距離に対する道のり
  final double accessSpeedKmh; // 停留所までの速さ
  final double fixedMinutes; // 乗り場での手続き
  final double tripsPerPersonDay; // 対象になる移動の回数
  final double destinationKm; // 行き先の遠さの目安
  final double destinationRadiusKm; // 行き先を探す範囲
  final double peakShare; // 1 日のうちピーク 1 時間の割合
  final double costPerVehicleKm; // 鉄道は 1 両、バスは 1 台、航空は 1 機
  final double costPerVehicleHour;
  final double otherSpeedKmh; // 競合（車など）の速さ
  final double otherFixedMinutes;
  final double otherYenPerKm;
  final double valueOfTimeYenPerMin;
  final double logitScaleMinutes;
  final double turnaroundMinutes;

  /// 鉄道の 1 両の定員の目安。編成の両数を定員から求めるのに使う。
  static const seatsPerCar = 150;

  /// 地下鉄 10 事業者の営業費 ÷ 車両キロ（2024 年度）。
  static const tunnelCostPerCarKm = 1093.0;

  /// 604 円は乗合バスの実車走行キロ当たり原価（2024 年度、30 両以上の事業者の平均）。
  static const bus = Assumptions(
    catchmentKm: 0.8, decayKm: 0.4, detour: 1.25, accessSpeedKmh: 4.8,
    fixedMinutes: 1, tripsPerPersonDay: 2.0, destinationKm: 5,
    destinationRadiusKm: 25, peakShare: 0.12,
    costPerVehicleKm: 604, costPerVehicleHour: 0,
  );

  /// 577 円は大手民鉄 15 社の営業費 ÷ 車両キロ（2024 年度）。
  static const rail = Assumptions(
    catchmentKm: 2.5, decayKm: 1.0, detour: 1.13, accessSpeedKmh: 8,
    fixedMinutes: 3, tripsPerPersonDay: 2.0, destinationKm: 12,
    destinationRadiusKm: 60, peakShare: 0.15,
    costPerVehicleKm: 577, costPerVehicleHour: 0,
  );

  static const air = Assumptions(
    catchmentKm: 80, decayKm: 40, detour: 1.06, accessSpeedKmh: 40,
    fixedMinutes: 60, tripsPerPersonDay: 0.01, destinationKm: 800,
    destinationRadiusKm: 3000, peakShare: 0.15,
    costPerVehicleKm: 1800, costPerVehicleHour: 350000,
    otherSpeedKmh: 120, otherFixedMinutes: 40, otherYenPerKm: 22,
    logitScaleMinutes: 30, turnaroundMinutes: 45,
  );

  static Assumptions of(Mode m) => switch (m) {
        Mode.rail => rail,
        Mode.bus => bus,
        Mode.air => air,
      };
}
