"""バスと航空の推計式を、公表されている路線別の実績に当てはめる。

使い方: python3 -I tools/calibrate_bus_air.py（data/ と tools/observed/ を読む）
検証は 1 路線ずつ抜いて行う（抜いた路線は当てはめに使わない）。
"""
import csv
import importlib.util
import json
import math
import pathlib
import re
import struct

import numpy as np
from scipy.optimize import minimize
from scipy.stats import norm

HERE = pathlib.Path(__file__).resolve().parent
DATA = HERE.parent / "data"
spec = importlib.util.spec_from_file_location("calibrate", HERE / "calibrate.py")
cal = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cal)

CENTERS = {"tokyo": (35.68, 139.78), "yokohama": (35.47, 139.60),
           "kobe": (34.68, 135.12)}
LISTED_MIN = 931567  # 年報の表に載った最少の旅客数。載っていない路線はこれより少ない
MONTH_TO_YEAR = 10.8  # 2024年10月 → 年度（羽田-新千歳 985.99万 ÷ 91.01万）


def read(name):
    return json.loads((DATA / name).read_text(encoding="utf-8"))


def rows(name):
    with open(HERE / "observed" / name, encoding="utf-8") as f:
        return list(csv.DictReader(f))


def summary(error):
    """error は log(推計 ÷ 実績)。"""
    actual = np.exp(-error)
    return {"routes": len(error),
            "median_factor": round(float(np.exp(np.median(np.abs(error)))), 2),
            "within_2x": round(float(np.mean(np.abs(error) < math.log(2))), 2),
            "actual_over_estimate": {
                str(q): round(float(np.percentile(actual, q)), 2)
                for q in (10, 50, 90)}}


# ---- バス: 沿線の人口密度 × 長さ ----

def corridor(points, cells):
    """沿線を 0.3 km ごとに見た人口密度（人/km2）の平均 × 長さ（km）。"""
    length, total, count = 0.0, 0.0, 0
    for a, b in zip(points, points[1:]):
        km = cal.km(a, b)
        length += km
        n = max(1, round(km / 0.3))
        for i in range(n + 1):
            p = (a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n)
            w = t = 0.0
            for _, people, d in cells.within(p, 1.5):
                k = math.exp(-(d / 0.6) ** 2)
                w += k
                t += k * people
            total += t / w if w else 0.0
            count += 1
    return total / count * length


def bus():
    stations = read("stations.json")
    raw = (DATA / "population.bin").read_bytes()
    cells = cal.Buckets((cal.mesh_center(c), n)
                        for c, n in struct.iter_unpack("<II", raw))

    def find(name, city):
        name = re.sub(r"駅.*$|前$", "", name).replace("ケ", "ヶ")
        hits = [s for s in stations if s["name"].replace("ケ", "ヶ") == name
                and cal.km(CENTERS[city], (s["lat"], s["lon"])) < 25]
        if hits:
            s = max(hits, key=lambda s: s["daily"] or 0)
            return s["lat"], s["lon"]

    x, y, samples = [], [], []
    for r in rows("bus_routes.csv"):
        ends = [find(r["from"], r["city"]), find(r["to"], r["city"])]
        if None in ends:
            continue
        x.append([1, math.log(corridor(ends, cells))])
        y.append(math.log(float(r["riders_per_day"])))
        samples.append(ends)
    x, y = np.array(x), np.array(y)
    coef = np.linalg.lstsq(x, y, rcond=None)[0]
    error = []
    for i in range(len(y)):
        m = np.arange(len(y)) != i
        error.append(x[i] @ np.linalg.lstsq(x[m], y[m], rcond=None)[0] - y[i])
    return {"coef": [round(float(v), 4) for v in coef],
            "validation": summary(np.array(error)),
            "parity": [[samples[i], round(float(math.exp(x[i] @ coef)), 2)]
                       for i in (0, 40, 80)]}


# ---- 航空: 空港の国内線旅客数と距離 ----

def land(a):
    """陸続きで比べられる地域。北海道・本州四国九州・離島と沖縄。"""
    return ("H" if a["lat"] > 41.35 and a["lon"] > 139.3 else
            "S" if a["lat"] < 30.95 else "M")


def air_row(a, b):
    d = cal.km((a["lat"], a["lon"]), (b["lat"], b["lon"]))
    same = land(a) == land(b) != "S"
    return [1, math.log(a["domestic"] * b["domestic"]), math.log(d),
            max(0.0, math.log(700 / d)) if same else 0.0]


def air():
    airports = [a for a in read("airports.json") if a["domestic"]]
    seen = {}
    for r in rows("air_routes.csv"):
        scale = 1 if r["period"].startswith("FY") else MONTH_TO_YEAR
        seen[frozenset((r["a"], r["b"]))] = float(r["passengers"]) * scale
    x, y, hidden, names = [], [], [], []
    for i, a in enumerate(airports):
        for b in airports[i + 1:]:
            if cal.km((a["lat"], a["lon"]), (b["lat"], b["lon"])) < 100:
                continue
            k = frozenset((a["name"], b["name"]))
            x.append(air_row(a, b))
            y.append(math.log(seen.get(k, LISTED_MIN)))
            hidden.append(k not in seen)
            names.append([a["name"], b["name"]])
    x, y, hidden = np.array(x), np.array(y), np.array(hidden)
    assert (~hidden).sum() == len(seen), "空港名が一致しない"

    def solve(use):
        """載っていない路線は「上限より少ない」とだけ扱う（打ち切り回帰）。"""
        z, t, c = x[use], y[use], hidden[use]

        def loss(p):
            s, m = math.exp(p[-1]), z @ p[:-1]
            return -(norm.logpdf(t[~c], m[~c], s).sum()
                     + norm.logcdf((t[c] - m[c]) / s).sum())
        start = np.r_[np.linalg.lstsq(z[~c], t[~c], rcond=None)[0], 0]
        return minimize(loss, start, method="Nelder-Mead", options={
            "maxiter": 20000, "maxfev": 20000, "xatol": 1e-6, "fatol": 1e-6}).x

    coef = solve(np.ones(len(y), bool))[:-1]
    error = []
    for i in np.where(~hidden)[0]:
        use = np.ones(len(y), bool)
        use[i] = False
        error.append(x[i] @ solve(use)[:-1] - y[i])
    pick = [int(i) for i in np.where(~hidden)[0][[0, 12, 25]]]
    return {"coef": [round(float(v), 4) for v in coef],
            "validation": summary(np.array(error)),
            "parity": [[names[i], round(float(math.exp(x[i] @ coef.round(4))), 0)]
                       for i in pick]}


if __name__ == "__main__":
    out = {"bus": bus(), "air": air()}
    for k, v in out.items():
        print(k, v)
    cal.write("bus_air.json", out)
