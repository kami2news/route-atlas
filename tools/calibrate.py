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


def load(src):
    raw = (ROOT / "data" / "population.bin").read_bytes()
    cells = [(mesh_center(c), n) for c, n in struct.iter_unpack("<II", raw)]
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


def features_for(stops, own_line, cells, stations):
    """路線の停車位置の並びから、駅ごとの説明変数を作る。"""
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
    return rows


NAMES = ["人口1km", "利用圏人口", "都市の大きさ", "乗換駅の利用者", "0.4-1.5kmの駅",
         "1.5-5kmの駅", "乗換の有無", "終端", "駅間距離", "周辺の駅3km",
         "周辺の駅10km", "路線内最大の乗換", "路線の乗換の合計", "路線長", "駅数",
         "路線内の位置"]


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
    cell_b = Buckets(cells)
    st_b = Buckets((pos, (line, daily)) for line, m in lines.items()
                   for pos, daily, _ in m.values() if daily)
    x, y, group = [], [], []
    for line, m in sorted(lines.items()):
        if "新幹線" in line[1] or len(m) < 3:
            continue
        items = list(m.values())
        order = chain([it[0] for it in items])
        rows = features_for([items[i][0] for i in order], line, cell_b, st_b)
        for row, i in zip(rows, order):
            _, daily, gid = items[i]
            if daily > 0 and (gid, line[0]) not in combined:
                x.append(row)
                y.append(math.log(daily))
                group.append(line)
    return np.array(x), np.array(y), group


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
    x, y, group = dataset(src)
    fold = np.array([zlib.crc32("".join(g).encode()) % 5 for g in group])
    pred = np.zeros_like(y)
    for k in range(5):
        pred[fold == k] = fit(x[fold != k], y[fold != k]).predict(x[fold == k])
    cv = report("未学習の路線での誤差:", pred, y, group)
    ratio = by_line(pred, y, group)
    cv["line_actual_over_estimate"] = {
        str(q): round(float(np.percentile(list(ratio.values()), q)), 3)
        for q in (10, 25, 50, 75, 90)}
    cv["parallel"] = parallel_check(ratio, load(src)[1])
    print("路線の合計の 実績÷推計:", cv["line_actual_over_estimate"])
    green = [i for i, g in enumerate(group) if g[0] == "横浜市" and "4号" in g[1]]
    print("グリーンライン(未学習):", round(float(np.exp(pred[green]).sum())),
          "実績", round(float(np.exp(y[green]).sum())), "駅数", len(green))
    model = export(fit(x, y))
    write("model.json", {**model, "names": NAMES, "validation": cv})

    # アプリが使う駅の一覧と、移植した計算を突き合わせる見本
    cells, lines, _ = load(src)
    keys = sorted(lines)
    write("rail.json", {
        "lines": [" ".join(k) for k in keys],
        "stations": [[round(pos[0], 6), round(pos[1], 6), daily, i]
                     for i, k in enumerate(keys)
                     for pos, daily, _ in lines[k].values() if daily]})
    cell_b = Buckets(cells)
    st_b = Buckets(((round(pos[0], 6), round(pos[1], 6)), (k, daily))
                   for k in keys for pos, daily, _ in lines[k].values() if daily)
    line = next(k for k in keys if k[0] == "横浜市" and "4号" in k[1])
    items = list(lines[line].values())
    stops = [items[i][0] for i in chain([it[0] for it in items])]
    write("parity.json", {
        "stops": stops,
        "exclude": " ".join(line),
        "daily": [math.exp(predict(model, r))
                  for r in features_for(stops, line, cell_b, st_b)]})


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]))
