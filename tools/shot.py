"""組み立てた Web 版を開いて画面を撮る（CI 用）。エラーがあれば失敗にする。"""
import base64
import json
import pathlib
import re
import sys

from playwright.sync_api import sync_playwright

SAMPLES = json.loads((pathlib.Path(__file__).resolve().parent.parent
                      / "data" / "samples.json").read_text(encoding="utf-8"))


def link(name):
    s = next(s for s in SAMPLES if s["name"] == name)
    return base64.urlsafe_b64encode(
        json.dumps(s, ensure_ascii=False).encode()).decode().rstrip("=")


BASE = "http://localhost:8000/route-atlas/"
PAGES = [
    ("result", 1280, 800, "?demo=1"),
    ("service", 1280, 800, "?demo=1&tab=service"),
    ("stops", 1280, 800, "?demo=1&tab=stops"),
    ("saved", 1280, 800, "?demo=1&tab=saved"),
    ("empty", 1280, 800, ""),
    ("phone", 390, 844, "?demo=1"),
    ("phone-long", 390, 2400, "?demo=1"),
    ("wide-long", 1280, 2600, "?demo=1"),
    ("dark", 1280, 800, "?demo=1"),
    ("air", 1280, 1700, "?r=" + link("航空・羽田から新千歳")),
    ("bus", 1280, 1700, "?r=" + link("バス・吉祥寺から調布")),
    ("okinawa", 1280, 1700, "?r=" + link("沖縄・那覇から名護")),
    ("timetable", 1280, 1700, "?demo=1&tab=timetable"),
    ("company", 1280, 900, "?company=1"),
    ("company-long", 1280, 2400, "?company=1"),
    ("company-phone", 390, 844, "?company=1"),
    ("company-dark", 1280, 900, "?company=1"),
]

with sync_playwright() as p:
    browser = p.chromium.launch(args=["--use-angle=swiftshader",
                                      "--enable-unsafe-swiftshader"])
    errors = []
    for name, width, height, query in PAGES:
        context = browser.new_context(
            viewport={"width": width, "height": height},
            color_scheme="dark" if name.endswith("dark") else "light")
        page = context.new_page()
        page.on("pageerror", lambda e, n=name: errors.append(f"{n}: {e}"))
        page.on("console", lambda m, n=name: (
            print("console:", n, m.type, m.text[:400])
            if m.type in ("error", "warning") or "EXCEPTION" in m.text else None))
        page.goto(BASE + query)
        page.wait_for_timeout(16000)
        page.screenshot(path=f"/tmp/shot-{name}.png")
        context.close()

    # 外の書体が届かなくても、字が欠けないことを確かめる
    context = browser.new_context(viewport={"width": 1280, "height": 800})
    asked = []
    context.route("**/fonts.gstatic.com/**",
                  lambda r: (asked.append(r.request.url), r.abort()))
    page = context.new_page()
    page.goto(BASE + "?demo=1&tab=saved")
    page.wait_for_timeout(1000)
    page.screenshot(path="/tmp/shot-loading.png")
    page.wait_for_timeout(15000)
    page.screenshot(path="/tmp/shot-offline-font.png")
    print("console: 外に取りに行った書体", asked)
    context.close()

    # 実際に操作して、編集・保存・比較・読み直しを確かめる
    context = browser.new_context(viewport={"width": 1280, "height": 900})
    page = context.new_page()
    page.on("pageerror", lambda e: errors.append(f"操作: {e}"))
    page.on("console", lambda m: (
        print("console: 操作", m.type, m.text[:400])
        if m.type == "error" or "EXCEPTION" in m.text else None))
    page.goto(BASE)
    page.wait_for_timeout(22000)
    step = [0]

    def shot(name):
        step[0] += 1
        page.wait_for_timeout(1500)
        page.screenshot(path=f"/tmp/shot-op{step[0]:02d}-{name}.png", timeout=240000)

    def press(role, name, nth=0, exact=False):
        page.get_by_role(role, name=name, exact=exact).nth(nth).click(timeout=8000)
        page.wait_for_timeout(1200)

    def do(label, action):
        try:
            action()
            print("console: 操作できた", label)
        except Exception as e:
            errors.append(f"操作できない: {label}: {str(e)[:900]}")

    def draw():
        for x, y in ((300, 420), (420, 470), (560, 380)):
            page.mouse.click(x, y)
            page.wait_for_timeout(900)
    do("地図に 3 か所置く", draw)
    shot("drawn")
    def drag():
        page.mouse.move(420, 470)
        page.mouse.down()
        page.mouse.move(440, 560, steps=8)
        page.mouse.up()
    do("停留所を動かす", drag)
    shot("dragged")
    do("線を押して途中に足す", lambda: page.mouse.click(370, 490))
    shot("inserted")

    def keys():
        page.keyboard.press("Control+z")
        page.wait_for_timeout(600)
        page.keyboard.press("Control+z")
        page.wait_for_timeout(600)
        page.keyboard.press("Control+y")
        page.wait_for_timeout(600)
        page.keyboard.press("Escape")
        page.wait_for_timeout(600)
        page.mouse.click(300, 250)
    do("キーで戻す・見るに変えて場所を押す", keys)
    shot("spot")
    # ここから先は、読み上げ用の名前でボタンを探して押す
    page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
    page.wait_for_timeout(1500)
    do("元に戻す", lambda: press("button", "元に戻す"))
    do("やり直す", lambda: press("button", "やり直す"))

    def pick(name):
        press("button", "路線を選ぶ")
        press("button", name)
    do("路線を選ぶ画面", lambda: press("button", "路線を選ぶ"))
    shot("picker")
    do("見本を開く", lambda: press("button", "東京・豊洲から住吉"))
    do("保存の画面", lambda: press("tab", "保存・比較"))
    do("保存", lambda: press("button", "保存", exact=True))
    do("別の見本を開く", lambda: pick("横浜・中山から根岸"))
    do("結果に切り替え", lambda: press("tab", "結果"))
    do("保存の画面", lambda: press("tab", "保存・比較"))
    do("保存 2", lambda: press("button", "保存", exact=True))
    shot("saved")

    def center(locator):
        box = locator.bounding_box(timeout=8000)
        page.mouse.click(box["x"] + box["width"] / 2, box["y"] + box["height"] / 2)
        page.wait_for_timeout(1000)

    def compare():
        # 印の左端（四角）を押す
        for name in ("東京・豊洲から住吉", "横浜・中山から根岸"):
            box = page.get_by_role("button", name=name).first.bounding_box(timeout=8000)
            page.mouse.click(box["x"] - 16, box["y"] + box["height"] / 2)
            page.wait_for_timeout(1000)
        page.mouse.move(1070, 700)
        page.mouse.wheel(0, 500)
    do("2 つ選んで比べる", compare)
    shot("compare")
    page.reload()
    page.wait_for_timeout(20000)
    page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
    page.wait_for_timeout(1500)
    do("読み直しても保存が残る", lambda: press("tab", "保存・比較"))
    shot("restored")
    do("地図に重ねるもの", lambda: press("button", "地図に重ねるもの"))
    shot("layers")
    do("働く人を重ねる", lambda: center(page.get_by_role("switch", name="働く人")))
    do("閉じる", lambda: press("button", "閉じる"))
    shot("jobs")

    def new_lines():
        press("tab", "結果")
        found = page.get_by_role("button", name="新しく開業した")
        for _ in range(15):
            box = found.first.bounding_box(timeout=2000) if found.count() else None
            if box and box["y"] < 800:
                break
            page.mouse.move(1100, 600)
            page.mouse.wheel(0, 400)
            page.wait_for_timeout(300)
        center(found.first)
        page.mouse.wheel(0, 500)
    do("新しい路線での答え合わせを開く", new_lines)
    shot("new-lines")
    do("条件", lambda: press("tab", "条件"))
    do("バスにする", lambda: center(page.get_by_role("radio", name="バス")))
    shot("bus")
    do("停留所", lambda: center(page.get_by_role("tab", name="停留所")))
    shot("stops")

    def real_line():
        press("button", "路線を選ぶ")
        page.get_by_role("textbox").first.fill("川和町")
        page.wait_for_timeout(1500)
        center(page.get_by_role("button", name="横浜市 4号"))
        page.wait_for_timeout(1500)
        center(page.get_by_role("tab", name="条件"))
    do("実在の路線を駅名で探して開く", real_line)
    shot("real-line")

    def export(label, path):
        with page.expect_download(timeout=8000) as d:
            center(page.get_by_role("button", name=label))
        d.value.save_as(path)
    do("保存の画面", lambda: center(page.get_by_role("tab", name="保存・比較")))
    do("CSV", lambda: export("CSV に書き出す", "/tmp/shot-out.csv"))
    do("JSON", lambda: export("JSON に書き出す", "/tmp/shot-out.json"))
    shot("exported")
    do("リンクをコピー", lambda: press("button", "この路線のリンクをコピー"))
    shot("shared")

    def search_add():
        press("button", "駅を探す")
        page.get_by_role("textbox").last.fill("新綱島")
        page.wait_for_timeout(1500)
        center(page.get_by_role("button", name="新綱島 を終点の次に足す"))
        page.wait_for_timeout(1500)
        assert page.get_by_role("button", name="停留所 11 新綱島").count() == 1
    do("駅名で探して足す", search_add)
    shot("searched")
    with open("/tmp/shot-semantics.txt", "w") as f:
        f.write(page.locator("flt-semantics-host").first.inner_html()[:60000])
    context.close()

    # 線を曲げる、区間ごとの造り、組み合わせの表
    def opened(query, width=1280, height=900, **more):
        c = browser.new_context(viewport={"width": width, "height": height}, **more)
        p = c.new_page()
        p.on("pageerror", lambda e: errors.append(f"曲げる: {e}"))
        p.on("console", lambda m: errors.append(f"曲げる: {m.text[:300]}")
             if "EXCEPTION" in m.text else None)
        p.goto(BASE + query)
        p.wait_for_timeout(16000)
        return p

    def drag_to(x1, y1, x2, y2):
        page.mouse.move(x1, y1)
        page.mouse.down()
        page.mouse.move((x1 + x2) / 2, (y1 + y2) / 2, steps=6)
        page.mouse.move(x2, y2, steps=6)
        page.mouse.up()
        page.wait_for_timeout(800)

    page = opened("")
    for x, y in ((200, 500), (700, 500)):
        page.mouse.click(x, y)
        page.wait_for_timeout(900)
    do("線の真ん中を動かして曲げる", lambda: drag_to(450, 500, 450, 300))
    shot("bent")
    do("曲がった辺をもう一度曲げる", lambda: drag_to(322, 399, 260, 340))
    do("曲がり角を動かす", lambda: drag_to(450, 300, 500, 260))
    shot("bent-twice")
    page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
    page.wait_for_timeout(1500)

    def count(role, name):
        return page.get_by_role(role, name=name).count()

    def bends(n):
        assert count("button", "の先の曲がり角") == n, count("button", "の先の曲がり角")
    do("曲がり角が 2 つある", lambda: bends(2))
    def quick():
        # 1 回の描き直しの間に何度も動いても、離した場所に四角が来る
        spot = page.get_by_role("button", name="の先の曲がり角 2")
        for dx, dy in ((120, 90), (-160, -60), (40, -30)):
            box = spot.bounding_box(timeout=8000)
            x, y = box["x"] + box["width"] / 2, box["y"] + box["height"] / 2
            page.mouse.move(x, y)
            page.mouse.down()
            page.mouse.move(x + dx, y + dy, steps=40)
            page.mouse.up()
            page.wait_for_timeout(1200)
            box = spot.bounding_box(timeout=8000)
            gap = (box["x"] + box["width"] / 2 - x - dx,
                   box["y"] + box["height"] / 2 - y - dy)
            assert max(map(abs, gap)) < 4, gap
    do("素早く動かしても付いてくる", quick)

    def quick_stop():
        spot = page.get_by_role("button", name=re.compile("^停留所 1 "))
        box = spot.bounding_box(timeout=8000)
        x, y = box["x"] + box["width"] / 2, box["y"] + box["height"] / 2
        page.mouse.move(x, y)
        page.mouse.down()
        page.mouse.move(x - 60, y + 150, steps=40)
        page.mouse.up()
        page.wait_for_timeout(1200)
        box = spot.bounding_box(timeout=8000)
        # 24 px 以内の駅には吸い付く
        gap = (box["x"] + box["width"] / 2 - x + 60,
               box["y"] + box["height"] / 2 - y - 150)
        assert max(map(abs, gap)) < 26, gap
    do("停留所も付いてくる", quick_stop)
    do("曲がり角を押す", lambda: center(
        page.get_by_role("button", name="の先の曲がり角 2")))
    shot("bend-sheet")
    do("停留所にする", lambda: press("button", "ここを停留所にする"))
    do("曲がり角が 1 つになる", lambda: bends(1))
    do("条件", lambda: center(page.get_by_role("tab", name="条件")))
    do("区間ごとの造り", lambda: center(
        page.get_by_role("button", name="区間ごとに造りを変える")))
    shot("sections")

    def choose():
        # 1 つ目の欄を開いて、「地下」を選ぶ
        page.mouse.click(530, 477)
        page.wait_for_timeout(1000)
        shot("sections-open")
        with open("/tmp/shot-menu.txt", "w") as f:
            f.write(page.locator("flt-semantics-host").first.inner_html()[-9000:])
        page.mouse.click(460, 477 + 36 + 32 * 3)
        page.wait_for_timeout(1000)
    do("地下を選ぶ", choose)
    shot("sections-tunnel")
    page.keyboard.press("Escape")
    page.wait_for_timeout(800)
    do("結果", lambda: center(page.get_by_role("tab", name="結果")))
    shot("mixed")

    many = base64.urlsafe_b64encode(json.dumps({
        "name": "200 か所の路線", "mode": "rail", "structure": "elevated",
        "stops": [[f"停留所その {i}", 35.6 + (i % 7) * 0.002, 139.2 + i * 0.004]
                  + ([{"structure": "tunnel"}] if i % 2 else []) for i in range(200)],
        "trips": 1000, "seats": 5000, "fare": 2000}).encode()).decode().rstrip("=")
    for name, width, height in (("many", 1280, 900), ("many-phone", 390, 844)):
        page = opened("?r=" + many, width, height)
        page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
        page.wait_for_timeout(2500)
        shot(name)

        def table():
            found = page.get_by_role("button", name="すべての組み合わせを表で見る")
            for _ in range(60):
                box = found.first.bounding_box(timeout=2000) if found.count() else None
                if box and height * 0.76 < box["y"] < height - 60:
                    break
                page.mouse.move(width - 150, height - 150)
                page.mouse.wheel(0, 120)
                page.wait_for_timeout(300)
            center(found.first)
        do("200 か所の表を開く " + name, table)
        shot(name + "-pairs")
        page.mouse.move(width / 2, height / 2)
        page.mouse.wheel(0, 9000)
        page.mouse.wheel(9000, 0)
        shot(name + "-pairs-end")
    page = opened("?demo=1")
    page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
    page.wait_for_timeout(1500)
    for _ in range(2):
        page.mouse.move(1100, 600)
        page.mouse.wheel(0, 420)
        page.wait_for_timeout(400)
    shot("top-pairs")
    do("見本の表", lambda: center(
        page.get_by_role("button", name="すべての組み合わせを表で見る")))
    shot("pairs")

    # 会社：時計、経営の開始、着工、月送り
    for name, width, height in (("biz", 1280, 900), ("biz-phone", 390, 844)):
        page = opened("?company=1", width, height)
        page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
        page.wait_for_timeout(2500)
        do(name + " 時計を進める", lambda: press("button", "時計を進める"))
        page.wait_for_timeout(4000)
        shot(name + "-run")
        do(name + " 時計を止める", lambda: press("button", "時計を止める"))

        def reach(role, label):
            found = page.get_by_role(role, name=label)
            for _ in range(60):
                box = found.first.bounding_box(timeout=2000) if found.count() else None
                if box and height * 0.72 < box["y"] < height - 60:
                    break
                page.mouse.move(width - 150, height - 100)
                page.mouse.wheel(0, 120)
                page.wait_for_timeout(200)
            center(found.first)
        do(name + " 経営を始める", lambda: reach("button", "経営を始める"))
        shot(name + "-start")
        do(name + " 条件を決める", lambda: press("button", "この条件で始める"))
        do(name + " 路線を開く", lambda: page.mouse.wheel(0, -9000))
        page.wait_for_timeout(600)
        do(name + " バスを選ぶ", lambda: center(
            page.get_by_role("button", name="平野バス").first))
        shot(name + "-plan")
        do(name + " 着工", lambda: center(page.get_by_role("button", name="着工する")))
        do(name + " 会社へ戻る", lambda: center(page.get_by_role("radio", name="会社")
           if page.get_by_role("radio", name="会社").count()
           else page.get_by_text("会社", exact=True).first))
        do(name + " 1 年進める", lambda: press("button", "1 年進める"))
        shot(name + "-year")

        def months():
            # 出来事が起きたら 2 つ目を選びながら、20 年進める
            for _ in range(60):
                wait = page.get_by_text("出来事への対応を選んでください")
                if wait.count():
                    shot(name + "-event")
                    for label in ("見送る", "ふだんどおり走らせる", "便を間引いてしのぐ",
                                  "様子を見る", "何もしない"):
                        found = page.get_by_role("button", name=label)
                        if found.count():
                            center(found.first)
                            break
                    assert not wait.count(), "出来事を選べない"
                    return
                press("button", "1 年進める")
        do(name + " 出来事が起きるまで進めて、対応を選ぶ", months)
        shot(name + "-years")

    # ダイヤを手で直す・車両をつくる・乗客の声
    for name, width, height in (("hand", 1280, 1000), ("hand-phone", 390, 844)):
        page = opened("?company=1", width, height)
        page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
        page.wait_for_timeout(2500)
        wide = width > 800
        px, py = (width * 0.85 if wide else width * 0.5), height * 0.85

        def reach(role, label, exact=False):
            """列の中にあるものを、見えるところまで送ってから押す。"""
            page.mouse.move(px, py)
            for _ in range(40):
                found = page.get_by_role(role, name=label, exact=exact)
                box = found.first.bounding_box(timeout=8000) if found.count() else None
                if box and (height * 0.6 if not wide else 220) < box["y"] + box["height"] / 2 < height - 20:
                    page.mouse.click(box["x"] + box["width"] / 2, box["y"] + box["height"] / 2)
                    page.wait_for_timeout(1500)
                    return
                page.mouse.wheel(0, 120 if not box or box["y"] > height / 2 else -120)
                page.wait_for_timeout(350)
            raise AssertionError(label + " が見つからない")

        def top():
            page.mouse.move(px, py)
            page.mouse.wheel(0, -20000)
            page.wait_for_timeout(600)

        do(name + " 路線の画面", lambda: press("radio", "路線", exact=True))
        do(name + " ダイヤ", lambda: center(page.get_by_role("tab", name="ダイヤ")))
        do(name + " 手で直す", lambda: reach("radio", "手で直す"))
        do(name + " 次の便", lambda: reach("button", "次の便"))
        shot(name + "-picked")
        do(name + " 10 分遅く", lambda: reach("button", "10 分遅く"))
        shot(name + "-moved")
        do(name + " 1 時間の本数", lambda: reach("button", "1 時間の本数を決める"))
        shot(name + "-hours")
        page.keyboard.press("Escape")
        page.wait_for_timeout(1500)
        top()
        do(name + " 条件", lambda: center(page.get_by_role("tab", name="条件")))
        do(name + " 車両をつくる", lambda: reach("button", "車両をつくる"))
        shot(name + "-design")
        do(name + " 特急形", lambda: center(page.locator("[aria-label='特急形']").first))
        shot(name + "-express")
        page.keyboard.press("Escape")
        page.wait_for_timeout(1500)
        top()
        do(name + " 結果", lambda: center(page.get_by_role("tab", name="結果")))
        page.mouse.move(px, py)
        page.mouse.wheel(0, 420)
        shot(name + "-voices")

    # 3D：枠の中のページが描けて、時計が進み、見方を変えられる
    for name, width, height in (("scene", 1280, 800), ("scene-phone", 390, 844)):
        page = opened("?company=1", width, height)
        page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
        page.wait_for_timeout(2500)
        do(name + " 開く", lambda: press("button", "3D で見る"))
        page.wait_for_timeout(5000)
        # GPU のない所では描くのが遅いので、軽い画質にしてから確かめる
        do(name + " 軽い画質", lambda: next(
            f for f in page.frames if "scene" in f.url).evaluate("scene.setQuality('low')"))
        page.wait_for_timeout(20000)
        shot(name)

        def moves():
            inner = next(f for f in page.frames if "scene" in f.url)
            ask = "[!!scene.ready, scene.minutes, scene.renderer.info.render.triangles, scene.lines.length, scene.tracks.parts.size, scene.town.tiles.size]"
            before = inner.evaluate(ask)
            # GPU のない所では、1 コマに何秒もかかる
            for _ in range(20):
                page.wait_for_timeout(5000)
                after = inner.evaluate(ask)
                if after[1] > before[1]:
                    break
            print("console: 3D", before, after)
            assert after[0] and after[1] > before[1] and after[3] == 6 and after[4] > 0, (before, after)
            for i in range(6):
                inner.select_option("#line", str(i))
                page.wait_for_timeout(6000)
                assert inner.evaluate("scene.run && scene.run.line === scene.line")
                if name == "scene":
                    shot(f"{name}-{i}")
            for view in ("cab", "side", "free", "follow"):
                inner.click(f"#view [data-value={view}]")
                page.wait_for_timeout(1500)
            inner.click("#next")
            inner.click("#prev")
            # 天気・季節・音。描き直しが終わるまで待つ
            inner.click("#open-looks")
            for sky in ("rain", "snow"):
                inner.select_option("#sky", sky)
                page.wait_for_timeout(4000)
                assert inner.evaluate("scene.weather." + sky + ".visible") in (True, False)
            inner.select_option("#season", "1")
            page.wait_for_timeout(4000)
            assert inner.evaluate("scene.month") == 1
            shot(name + "-looks")
            inner.click("#open-looks")
            assert not inner.is_visible("#looks")
            inner.click("#sound")
            page.wait_for_timeout(4000)
            assert inner.evaluate("scene.sound.on && scene.sound.ctx.state") == "running"
            inner.click("#sound")
        do(name + " 時計・路線・見方", moves)
        do(name + " 地図に戻る", lambda: press("button", "地図に戻る"))
        shot(name + "-back")

    # スマホの大きさで、地図の広さを変える
    context = browser.new_context(viewport={"width": 390, "height": 844},
                                  has_touch=True)
    page = context.new_page()
    page.on("pageerror", lambda e: errors.append(f"スマホ: {e}"))
    page.goto(BASE + "?demo=1&tab=service")
    page.wait_for_timeout(16000)
    shot("phone-service")
    do("地図を広げる", lambda: page.mouse.click(195, 844 * 0.42 + 12))
    shot("phone-map")
    do("駅を押す", lambda: page.mouse.click(120, 420))
    shot("phone-spot")
    context.close()
    browser.close()
if errors:
    sys.exit("\n".join(errors))
