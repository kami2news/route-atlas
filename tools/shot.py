"""組み立てた Web 版を開いて画面を撮る（CI 用）。エラーがあれば失敗にする。"""
import sys

from playwright.sync_api import sync_playwright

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
]

with sync_playwright() as p:
    browser = p.chromium.launch(args=["--use-angle=swiftshader",
                                      "--enable-unsafe-swiftshader"])
    errors = []
    for name, width, height, query in PAGES:
        context = browser.new_context(
            viewport={"width": width, "height": height},
            color_scheme="dark" if name == "dark" else "light")
        page = context.new_page()
        page.on("pageerror", lambda e, n=name: errors.append(f"{n}: {e}"))
        page.on("console", lambda m, n=name: (
            print("console:", n, m.type, m.text[:400])
            if m.type in ("error", "warning") or "EXCEPTION" in m.text else None))
        page.goto(BASE + query)
        page.wait_for_timeout(22000)
        page.screenshot(path=f"/tmp/shot-{name}.png")
        context.close()
    browser.close()
if errors:
    sys.exit("\n".join(errors))
