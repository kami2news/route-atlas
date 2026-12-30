"""組み立てた Web 版を開いて画面を撮る（CI 用）。エラーがあれば失敗にする。"""
import sys

from playwright.sync_api import sync_playwright

with sync_playwright() as p:
    browser = p.chromium.launch(args=["--use-angle=swiftshader",
                                      "--enable-unsafe-swiftshader"])
    errors = []
    for width, height in ((1280, 800), (390, 844)):
        page = browser.new_page(viewport={"width": width, "height": height})
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.on("console", lambda m: print("console:", m.type, m.text[:300]))
        page.goto("http://localhost:8000/route-atlas/?demo=1")
        page.wait_for_timeout(30000)
        page.screenshot(path=f"/tmp/shot-{width}.png")
    browser.close()
if errors:
    sys.exit("\n".join(errors))
