# データ

`python3 -I tools/build_data.py <ダウンロード先>` と `tools/build_lines.py` で作る。2026-12-30 に取得。

| ファイル | 中身 | 出典 |
|---|---|---|
| population.bin | 1 km メッシュ人口 176,964 区画、計 126,146,099 人（国勢調査の総人口と一致） | 総務省統計局「令和2年国勢調査 地域メッシュ統計」（e-Stat, T001140） |
| stations.json | 駅 9,317（うち 2024 年度の乗降客数あり 7,394） | 国土数値情報「駅別乗降客数」S12-25（国土交通省、CC BY 4.0） |
| airports.json | 供用中の空港 95（うち 2025 年の乗降客数あり 90） | 国土数値情報「空港」C28-21（配布ページの表示は「商用可」）、国土交通省「令和7年 空港管理状況調書」 |
| lines.json | 鉄道 597 路線の形。点を 25 m の幅で間引いた | 国土数値情報「鉄道」N02-24（国土交通省、CC BY 4.0） |
| existing.json | 実在の 521 路線の駅の並びと乗降客数 | S12-25 |
| samples.json | 架空の路線の見本 | `tools/build_lines.py` に書いたもの |
| bus_air.json | バスと航空の式の係数と検証の結果 | `tools/observed/` の公表実績、`tools/calibrate_bus_air.py` |
| rail.json | 学習と推計に使う路線別の駅 | S12-25 |
| model.json / parity.json | 学習したモデルと、移植の確認用の見本 | `tools/calibrate.py <ダウンロード先>`（scikit-learn が必要） |

いずれも加工して利用している。
