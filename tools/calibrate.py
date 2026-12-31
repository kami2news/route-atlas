"""駅の実績から需要の係数を求める。使い方: python3 -I tools/calibrate.py <ダウンロード先>

新しい路線の駅を推計する状況に合わせ、説明変数には「その駅の路線以外」の駅だけを使う。
検証は路線ごとに 5 分割し、学習に使っていない路線で行う。
"""
import collections
import json
import math
import pathlib
import struct
import sys
import zipfile
import zlib

import numpy as np
from sklearn.ensemble import HistGradientBoostingRegressor

ROOT = pathlib.Path(__file__).resolve().parent.parent
SIZE = 0.05
AIRPORT_KM = 1.5  # この距離までの駅を空港の駅とみなす
AIRPORT_MIN = 3_000_000  # 年間の旅客数がこれより少ない空港は数えない

# 2000 年より後に新しい路線として開業したもの（乗降客数のある駅が 3 つ以上）
NEW_LINES = [
    (2001, "埼玉高速鉄道", "埼玉高速鉄道線", "埼玉高速鉄道"),
    (2003, "沖縄都市モノレール", "沖縄都市モノレール線", "ゆいレール"),
    (2004, "横浜高速鉄道", "みなとみらい21線", "みなとみらい線"),
    (2004, "名古屋臨海高速鉄道", "西名古屋港線", "あおなみ線"),
    (2005, "福岡市", "3号線(七隈線)", "福岡市 七隈線"),
    (2005, "愛知高速交通", "東部丘陵線", "リニモ"),
    (2005, "首都圏新都市鉄道", "常磐新線", "つくばエクスプレス"),
    (2006, "大阪市高速電気軌道", "8号線(今里筋線)", "大阪 今里筋線"),
    (2007, "仙台空港鉄道", "仙台空港線", "仙台空港線"),
    (2008, "西日本旅客鉄道", "おおさか東線", "おおさか東線"),
    (2008, "東京都", "日暮里・舎人ライナー", "日暮里・舎人ライナー"),
    (2008, "横浜市", "4号線", "横浜市 グリーンライン"),
    (2008, "東京地下鉄", "13号線副都心線", "副都心線"),
    (2008, "京阪電気鉄道", "中之島線", "京阪 中之島線"),
    (2015, "仙台市", "東西線", "仙台市 東西線"),
    (2023, "宇都宮ライトレール", "宇都宮芳賀ライトレール線", "宇都宮ライトレール"),
]


def km(a, b):
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    h = (math.sin((p2 - p1) / 2) ** 2 + math.cos(p1) * math.cos(p2)
         * math.sin(math.radians(b[1] - a[1]) / 2) ** 2)
    return 2 * 6371.0088 * math.asin(min(1.0, math.sqrt(h)))


class Buckets:
    def __init__(self, items):
        self.d = collections.defaultdict(list)
        for pos, v in items:
            self.d[(int(pos[0] // SIZE), int(pos[1] // SIZE))].append((pos, v))

    def within(self, p, r):
        a, b = r / 110, r / 85
        for i in range(int((p[0] - a) // SIZE), int((p[0] + a) // SIZE) + 1):
            for j in range(int((p[1] - b) // SIZE), int((p[1] + b) // SIZE) + 1):
                for pos, v in self.d.get((i, j), ()):
                    d = km(p, pos)
                    if d <= r:
                        yield pos, v, d


def mesh_center(code):
    d = [int(c) for c in f"{code:08d}"]
    return ((d[0] * 10 + d[1]) / 1.5 + d[4] / 12 + d[6] / 120 + 1 / 240,
            d[2] * 10 + d[3] + 100 + d[5] / 8 + d[7] / 80 + 1 / 160)


def mesh(name):
    raw = (ROOT / "data" / name).read_bytes()
    return Buckets((mesh_center(c), n) for c, n in struct.iter_unpack("<II", raw))


def load(src):
    cells = mesh("population.bin"), mesh("jobs.bin")
    with zipfile.ZipFile(src / "ksj" / "S12-25_GML.zip") as z:
        name = next(n for n in z.namelist()
                    if "UTF-8" in n and n.endswith(".geojson"))
        features = json.loads(z.read(name).decode("utf-8-sig"))["features"]
    lines = collections.defaultdict(dict)
    combined = set()  # 他の路線の分も足されている駅
    for f in features:
        p = f["properties"]
        pts = f["geometry"]["coordinates"]
        pos = (sum(c[1] for c in pts) / len(pts), sum(c[0] for c in pts) / len(pts))
        gid = p["S12_001g"] or p["S12_001"]
        if p["S12_058"] == 2:
            combined.add((gid, p["S12_002"]))
        daily = p["S12_061"] if p["S12_059"] == 1 and p["S12_061"] else 0
        line = (p["S12_002"], p["S12_003"])
        old = lines[line].get(p["S12_001"])
        lines[line][p["S12_001"]] = (pos, max(daily, old[1] if old else 0), gid)
    return cells, lines, combined


def catchment(stops, cells):
    """区画をいちばん近い駅に割り当て、1 km 以内の合計と、遠いほど軽くした合計を出す。"""
    near = [0.0] * len(stops)
    wide = [0.0] * len(stops)
    best = {}
    for i, p in enumerate(stops):
        for pos, n, d in cells.within(p, 3.0):
            if pos not in best or d < best[pos][1]:
                best[pos] = (i, d, n)
    for i, d, n in best.values():
        wide[i] += n * math.exp(-d / 1.0)
        if d <= 1.0:
            near[i] += n
    return near, wide


def features_for(stops, own_line, cells, stations):
    """路線の停車位置の並びから、駅ごとの説明変数を作る。"""
    cells, jobs = cells
    near, wide = catchment(stops, cells)
    job_near, job_wide = catchment(stops, jobs)
    rows = []
    for i, p in enumerate(stops):
        ring = [0.0, 0.0, 0.0]
        reach = far = 0.0
        for _, (line, daily), d in stations.within(p, 30.0):
            if line == own_line:
                continue
            if d <= 5.0:
                ring[0 if d <= 0.4 else 1 if d <= 1.5 else 2] += daily
            reach += daily * math.exp(-d / 3)
            far += daily * math.exp(-d / 10)
        city = sum(n * math.exp(-d / 5) for _, n, d in cells.within(p, 15))
        ends = [km(p, q) for j, q in enumerate(stops) if abs(j - i) == 1]
        rows.append([
            math.log1p(near[i]), math.log1p(wide[i]), math.log1p(city),
            math.log1p(ring[0]), math.log1p(ring[1]), math.log1p(ring[2]),
            1.0 if ring[0] > 0 else 0.0,
            1.0 if i in (0, len(stops) - 1) else 0.0,
            math.log(max(0.2, sum(ends) / max(1, len(ends)))),
            math.log1p(reach), math.log1p(far),
        ])
    # 路線全体の性質
    inter = [r[3] for r in rows]
    length = sum(km(a, b) for a, b in zip(stops, stops[1:]))
    for i, r in enumerate(rows):
        r += [max(inter), sum(math.expm1(v) for v in inter) ** 0.25,
              math.log(length + 0.1), float(len(stops)), i / (len(stops) - 1)]
        # 働く場所
        r += [math.log1p(v) for v in (
            job_near[i], job_wide[i],
            sum(n * math.exp(-(d / 0.5) ** 2)
                for _, n, d in jobs.within(stops[i], 2)),
            sum(n * math.exp(-d / 5) for _, n, d in jobs.within(stops[i], 15)),
            sum(job_wide), max(job_wide))]
    return rows


NAMES = ["人口1km", "利用圏人口", "都市の大きさ", "乗換駅の利用者", "0.4-1.5kmの駅",
         "1.5-5kmの駅", "乗換の有無", "終端", "駅間距離", "周辺の駅3km",
         "周辺の駅10km", "路線内最大の乗換", "路線の乗換の合計", "路線長", "駅数",
         "路線内の位置", "従業者1km", "利用圏の従業者", "駅前の従業者",
         "都市の従業者", "路線の従業者の合計", "路線内最大の従業者"]


def chain(points):
    """駅を端から近い順につないで、路線の並びを近似する。"""
    n = len(points)
    mid = (sum(p[0] for p in points) / n, sum(p[1] for p in points) / n)
    order = [max(range(n), key=lambda i: km(points[i], mid))]
    rest = set(range(n)) - set(order)
    while rest:
        order.append(min(rest, key=lambda i: km(points[order[-1]], points[i])))
        rest.remove(order[-1])
    return order


def dataset(src):
    cells, lines, combined = load(src)
    st_b = Buckets((pos, (line, daily)) for line, m in lines.items()
                   for pos, daily, _ in m.values() if daily)
    x, y, group, where = [], [], [], []
    for line, m in sorted(lines.items()):
        if "新幹線" in line[1] or len(m) < 3:
            continue
        items = list(m.values())
        order = chain([it[0] for it in items])
        rows = features_for([items[i][0] for i in order], line, cells, st_b)
        for row, i in zip(rows, order):
            _, daily, gid = items[i]
            if daily > 0 and (gid, line[0]) not in combined:
                x.append(row)
                y.append(math.log(daily))
                group.append(line)
                where.append(items[i][0])
    return np.array(x), np.array(y), group, where


def folds(group):
    return np.array([zlib.crc32("".join(g).encode()) % 5 for g in group])


def line_shift(pred, y, group, use):
    """路線の合計の偏り（実績 ÷ 推計の中央値、対数）。"""
    pick = np.where(use)[0]
    ratio = by_line(pred[pick], y[pick], [group[i] for i in pick])
    return float(np.median(np.log(list(ratio.values()))))


def airport_links(lines):
    """(路線, 駅の位置) → (空港名, 空港の 1 日の旅客数 ÷ 空港に来る路線の数)。"""
    airports = json.loads((ROOT / "data" / "airports.json").read_text("utf-8"))
    out = {}
    for a in airports:
        if (a.get("yearly") or 0) < AIRPORT_MIN:
            continue
        near = {}
        for line, m in lines.items():
            d, pos = min(((km((a["lat"], a["lon"]), s[0]), s[0])
                          for s in m.values() if s[1]), default=(99, None))
            if d <= AIRPORT_KM and "新幹線" not in line[1]:
                near[line] = pos
        for line, pos in near.items():
            out[line, pos] = (a["name"], a["yearly"] / 365 / len(near))
    return out


def with_airports(pred, y, group, where, lines):
    """空港の駅に、空港の旅客の一定割合を足す。検証用の値は、その空港を外して割合を決める。"""
    links = airport_links(lines)
    at = {i: links[g, p] for i, (g, p) in enumerate(zip(group, where))
          if (g, p) in links}
    use, daily = collections.defaultdict(float), collections.defaultdict(float)
    for i, (name, n) in at.items():
        use[name] += math.exp(y[i]) - math.exp(pred[i])
        daily[name] += n
    share = {k: use[k] / daily[k] for k in use}
    print("空港の旅客のうち鉄道の駅を使う割合:",
          {k: round(v, 2) for k, v in share.items()})
    out = pred.copy()
    for i, (name, n) in at.items():
        rest = [v for k, v in share.items() if k != name]
        out[i] = math.log(math.exp(pred[i]) + float(np.median(rest)) * n)
    return out, round(float(np.median(list(share.values()))), 3)


def report(label, pred, y, group):
    ratio = np.exp(pred - y)
    line_p, line_y = collections.defaultdict(float), collections.defaultdict(float)
    for g, p, t in zip(group, np.exp(pred), np.exp(y)):
        line_p[g] += p
        line_y[g] += t
    lr = np.array([line_p[g] / line_y[g] for g in line_p])
    out = {
        "stations": len(y), "lines": len(line_p),
        "station_median_factor": float(np.exp(np.median(np.abs(pred - y)))),
        "station_within_2x": float(np.mean((ratio > 0.5) & (ratio < 2))),
        "line_median_factor": float(np.exp(np.median(np.abs(np.log(lr))))),
        "line_within_2x": float(np.mean((lr > 0.5) & (lr < 2))),
    }
    print(label, {k: round(v, 3) for k, v in out.items()})
    return out


def by_line(pred, y, group):
    """路線ごとの 実績 ÷ 推計。"""
    p, t = collections.defaultdict(float), collections.defaultdict(float)
    for g, a, b in zip(group, np.exp(pred), np.exp(y)):
        p[g] += a
        t[g] += b
    return {g: t[g] / p[g] for g in p}


def parallel_check(ratio, lines):
    """今ある路線と並行する割合で分けて、推計が偏るかを見る。"""
    st = Buckets((pos, k) for k, m in lines.items() for pos, _, _ in m.values())
    share = {}
    for k in ratio:
        stops = list(lines[k].values())
        near = [{v for _, v, _ in st.within(s[0], 0.8) if v != k} for s in stops]
        w = [max(1, s[1]) for s in stops]
        pairs = [(w[i] * w[j], bool(near[i] & near[j]))
                 for i in range(len(w)) for j in range(len(w)) if i != j]
        share[k] = sum(a for a, p in pairs if p) / sum(a for a, _ in pairs)
    out = []
    for lo, hi in ((0, 1e-9), (1e-9, 0.1), (0.1, 0.3), (0.3, 1.01)):
        got = [1 / ratio[k] for k in ratio if lo <= share[k] < hi]
        out.append([round(lo, 1), round(hi, 1), len(got),
                    round(float(np.median(got)), 2)])
    print("並行の割合ごとの 推計÷実績（下限, 上限, 路線数, 中央値）:", out)
    return out


def fit(x, y):
    return HistGradientBoostingRegressor(
        loss="absolute_error", max_iter=300, learning_rate=0.05,
        max_leaf_nodes=15, min_samples_leaf=30, early_stopping=False,
        random_state=0).fit(x, y)


def export(model):
    """木を [列, しきい値, 左, 右] か葉の値として書き出す。"""
    trees = []
    for (predictor,) in model._predictors:
        trees.append([
            round(float(n["value"]), 6) if n["is_leaf"] else
            [int(n["feature_idx"]), float(n["num_threshold"]),
             int(n["left"]), int(n["right"])]
            for n in predictor.nodes])
    return {"base": float(model._baseline_prediction.ravel()[0]), "trees": trees}


def predict(exported, row):
    total = exported["base"]
    for tree in exported["trees"]:
        node = tree[0]
        while isinstance(node, list):
            node = tree[node[2] if row[node[0]] <= node[1] else node[3]]
        total += node
    return total


def write(name, value):
    (ROOT / "data" / name).write_text(
        json.dumps(value, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8")


def main(src):
    x, y, group, where = dataset(src)
    lines = load(src)[1]
    fold = folds(group)
    pred = np.zeros_like(y)
    for k in range(5):
        pred[fold == k] = fit(x[fold != k], y[fold != k]).predict(x[fold == k])
    raw = pred.copy()
    for k in range(5):
        pred[fold == k] += line_shift(raw, y, group, fold != k)
    shift = line_shift(raw, y, group, fold >= 0)
    pred, airport_share = with_airports(pred, y, group, where, lines)
    cv = report("未学習の路線での誤差:", pred, y, group)
    ratio = by_line(pred, y, group)
    cv["line_actual_over_estimate"] = {
        str(q): round(float(np.percentile(list(ratio.values()), q)), 3)
        for q in (10, 25, 50, 75, 90)}
    cv["parallel"] = parallel_check(ratio, lines)
    print("路線の合計の 実績÷推計:", cv["line_actual_over_estimate"])
    cv["new_lines"] = []
    for year, *line, name in NEW_LINES:
        pick = [i for i, g in enumerate(group) if g == tuple(line)]
        cv["new_lines"].append([
            year, name, len(pick), round(float(np.exp(y[pick]).sum())),
            round(float(np.exp(pred[pick]).sum()))])
        print(*cv["new_lines"][-1], round(1 / ratio[tuple(line)], 2))
    gap = np.abs(np.log([n[4] / n[3] for n in cv["new_lines"]]))
    print("新しい路線: 誤差の中央値", round(float(np.exp(np.median(gap))), 2),
          "2 倍以内", int((gap < math.log(2)).sum()), "/", len(gap))
    model = export(fit(x, y))
    model["base"] += shift
    write("model.json", {**model, "airport": {
        "share": airport_share, "km": AIRPORT_KM, "min": AIRPORT_MIN},
                         "names": NAMES, "validation": cv})

    # アプリが使う駅の一覧と、移植した計算を突き合わせる見本
    cells, lines, _ = load(src)
    keys = sorted(lines)
    write("rail.json", {
        "lines": [" ".join(k) for k in keys],
        "stations": [[round(pos[0], 6), round(pos[1], 6), daily, i]
                     for i, k in enumerate(keys)
                     for pos, daily, _ in lines[k].values() if daily]})
    st_b = Buckets(((round(pos[0], 6), round(pos[1], 6)), (k, daily))
                   for k in keys for pos, daily, _ in lines[k].values() if daily)
    links = airport_links(lines)
    parity = []
    for line in (("横浜市", "4号線"), ("名古屋鉄道", "空港線")):
        items = list(lines[line].values())
        stops = [items[i][0] for i in chain([it[0] for it in items])]
        parity.append({
            "stops": stops,
            "exclude": " ".join(line),
            "daily": [math.exp(predict(model, r))
                      + airport_share * links.get((line, p), ("", 0))[1]
                      for p, r in zip(stops, features_for(
                          stops, line, cells, st_b))]})
    write("parity.json", parity)


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]))
