"""Build the web part of the Football XI iPhone app.

  python3 build.py           copy the game from the website folder (..) into www/,
                             without the website-only Google Analytics, AdSense and
                             cookie banner, and with room for the iPhone notch.
  python3 build.py --vendor  after `npx cap sync ios`: put a real copy of Capacitor's
                             iOS code in the Xcode project in place of the link into
                             node_modules, so the project opens in Xcode with no npm.

`npm run build` does all three steps.
"""
import os, re, shutil, sys

HERE = os.path.dirname(os.path.abspath(__file__))
SITE = os.path.dirname(HERE)
WWW = os.path.join(HERE, "www")

COPY = ["index.html", "about.html", "privacy.html", "config.js", "vendor"]
# every career era: its world file and its squads folder (career-world-s1995.js, career-squads-s1995 ...)
COPY += sorted(n for n in os.listdir(SITE) if re.match(r"career-(world(-[a-z0-9]+)?\.js|squads(-[a-z0-9]+)?)$", n))

APP_CSS = ("<style id=\"fxi-app\">"
           "body{padding:env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left);}"
           "#fxi-toast .toast{bottom:calc(18px + env(safe-area-inset-bottom));}"
           "</style>")


def must_sub(pattern, repl, text, name, count=0, flags=re.S):
    new, n = re.subn(pattern, repl, text, count=count, flags=flags)
    if not n:
        sys.exit("build.py: could not find %r in %s" % (pattern[:60], name))
    return new


def clean_html(text, name):
    # website-only scripts: Google Analytics, cookie banner, AdSense
    text = must_sub(r"<!-- Google Analytics.*?</script>\s*<script src=\"consent\.js\" defer></script>\s*", "", text, name, 1)
    text = must_sub(r"<script async src=\"https://pagead2\.googlesyndication\.com/[^\"]*\"[^>]*></script>\s*", "", text, name, 1)
    text = must_sub(r" · <a href=\"#\" onclick=\"if\(window\.fxiCookieSettings\)[^\"]*\">Cookie settings</a>", "", text, name)
    # let the page reach under the notch, then pad it back with the safe-area insets
    # and stop pinch / double-tap zoom: in an app it only gets players stuck zoomed in
    text = must_sub(r"(<meta name=\"?viewport\"? content=\"width=device-width,\s*initial-scale=1)\"?", r'\1, maximum-scale=1, user-scalable=no, viewport-fit=cover"', text, name)
    return text


def build():
    if os.path.exists(WWW):
        shutil.rmtree(WWW)
    os.makedirs(WWW)
    for item in COPY:
        src = os.path.join(SITE, item)
        dst = os.path.join(WWW, item)
        if os.path.isdir(src):
            shutil.copytree(src, dst)
        else:
            shutil.copy2(src, dst)
    # the website's Stripe store code: the app buys through Apple instead
    for junk in ["purchases.umd.js", "purchases-LICENSE"]:
        if os.path.exists(os.path.join(WWW, "vendor", junk)):
            os.remove(os.path.join(WWW, "vendor", junk))
    for name in ["index.html", "about.html", "privacy.html"]:
        p = os.path.join(WWW, name)
        text = clean_html(open(p, encoding="utf-8").read(), name)
        if name == "index.html":
            # the game's own play counter (Supabase) only runs on footballxi.co: let it run in the app too
            text = must_sub(r"!/\(\^\|\\\.\)footballxi\\\.co\$/\.test\(location\.hostname\)",
                            r"(!/(^|\\.)footballxi\\.co$/.test(location.hostname) && !window.Capacitor)", text, name, 1)
            text = must_sub(r"</head><body>", APP_CSS + "</head><body>", text, name, 1)
        open(p, "w", encoding="utf-8").write(text)
    left = [n for n in ["index.html", "about.html", "privacy.html"]
            if re.search(r"googlesyndication|googletagmanager|consent\.js", open(os.path.join(WWW, n), encoding="utf-8").read())]
    if left:
        sys.exit("build.py: website-only scripts still in " + ", ".join(left))
    print("www/ built from", SITE)


def vendor():
    link = os.path.join(HERE, "ios", "App", "CapApp-SPM", "symlinks", "capacitor-ios")
    src = os.path.join(HERE, "node_modules", "@capacitor", "ios")
    if os.path.islink(link) or os.path.isfile(link):
        os.remove(link)
    elif os.path.isdir(link):
        shutil.rmtree(link)
    shutil.copytree(src, link, ignore=shutil.ignore_patterns("*.podspec", "scripts", "package.json"))
    print("Capacitor iOS code copied into", link)
    # the RevenueCat purchases plugin (Store): copy it next to Capacitor too, point
    # it at that copy, and drop its test target (its tests aren't shipped on npm)
    spm = os.path.join(HERE, "ios", "App", "CapApp-SPM")
    rc_src = os.path.join(HERE, "node_modules", "@revenuecat", "purchases-capacitor")
    rc_dst = os.path.join(spm, "symlinks", "revenuecat-purchases-capacitor")
    if os.path.isdir(rc_src):
        if os.path.islink(rc_dst) or os.path.isfile(rc_dst):
            os.remove(rc_dst)
        elif os.path.isdir(rc_dst):
            shutil.rmtree(rc_dst)
        os.makedirs(rc_dst)
        shutil.copytree(os.path.join(rc_src, "ios"), os.path.join(rc_dst, "ios"))
        shutil.copy2(os.path.join(rc_src, "LICENSE"), rc_dst)
        pkg = open(os.path.join(rc_src, "Package.swift"), encoding="utf-8").read()
        pkg = must_sub(r'path: "[^"]*symlinks/capacitor-ios"', 'path: "../capacitor-ios"', pkg, "plugin Package.swift", 1)
        pkg = must_sub(r",\s*\.testTarget\(.*?path: \"ios/Tests/[^\"]*\"\)", "", pkg, "plugin Package.swift", 1)
        open(os.path.join(rc_dst, "Package.swift"), "w", encoding="utf-8").write(pkg)
        app_pkg = os.path.join(spm, "Package.swift")
        text = open(app_pkg, encoding="utf-8").read()
        text = must_sub(r'path: "[^"]*node_modules/@revenuecat/purchases-capacitor"', 'path: "symlinks/revenuecat-purchases-capacitor"', text, "Package.swift", 1)
        open(app_pkg, "w", encoding="utf-8").write(text)
        print("RevenueCat plugin copied into", rc_dst)


if __name__ == "__main__":
    vendor() if "--vendor" in sys.argv else build()
