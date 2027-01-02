"""Build the web part of the Football XI iPhone app.

  python3 build.py           copy the game from the website folder (..) into www/,
                             without the website-only Google Analytics, AdSense and
                             cookie banner, and with room for the iPhone notch.
  python3 build.py --vendor  after `npx cap sync ios`: put a real copy of Capacitor's
                             iOS code in the Xcode project in place of the link into
                             node_modules, so the project opens in Xcode with no npm.

`npm run build` does all three steps.
"""
import json, os, re, shutil, sys

HERE = os.path.dirname(os.path.abspath(__file__))
SITE = os.path.dirname(HERE)
WWW = os.path.join(HERE, "www")

COPY = ["index.html", "about.html", "privacy.html", "config.js", "vendor"]
# every career era: its world file and its squads folder (career-world-s1995.js, career-squads-s1995 ...)
COPY += sorted(n for n in os.listdir(SITE) if re.match(r"career-(world(-[a-z0-9]+)?\.js|squads(-[a-z0-9]+)?)$", n))

APP_CSS = ("<style id=\"fxi-app\">"
           "body{padding:env(safe-area-inset-top) env(safe-area-inset-right) calc(env(safe-area-inset-bottom) + var(--fxi-ad,0px)) env(safe-area-inset-left);}"
           # a strip behind the clock and battery, so the page doesn't scroll through them
           "body::before{content:'';position:fixed;top:0;left:0;right:0;height:env(safe-area-inset-top);background:var(--bg);z-index:89;}"
           # and one under the ad banner, only while an ad is showing
           "body::after{content:'';position:fixed;bottom:0;left:0;right:0;height:min(env(safe-area-inset-bottom),var(--fxi-ad,0px));background:var(--bg);z-index:89;}"
           # "body .x": the game's own styles come later in the page, so these must be stronger
           "body .iap-flash{top:calc(18px + env(safe-area-inset-top));}"
           "#fxi-toast .toast{bottom:calc(18px + env(safe-area-inset-bottom) + var(--fxi-ad,0px));}"
           # keep pop-ups clear of the ad banner
           "body .confirm-backdrop,body .neg-wrap{padding-bottom:calc(18px + env(safe-area-inset-bottom) + var(--fxi-ad,0px));}"
           "body .start-bar{bottom:calc(14px + env(safe-area-inset-bottom) + var(--fxi-ad,0px));}"
           "body .car-hint{top:calc(8px + env(safe-area-inset-top));}"
           "body .prof-card{max-height:calc(86vh - 2*var(--fxi-ad,0px));}"
           "</style>")


ADS = json.load(open(os.path.join(HERE, "admob.json"), encoding="utf-8"))
GOOGLE_TEST = "ca-app-pub-3940256099942544"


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
            # the AdMob banner (admob.js): told which screen is open after every render
            text = must_sub(r"(try\{ renderInner\(\); \} finally \{ trkRender\([^\n]*\); \})",
                            r"\1\n  try{ if(window.fxiAds) fxiAds(state.screen, (sb && !isOnline()) || !playerName(), career ? career.season+':'+career.round : '', !!state.careerSkipping); }catch(e){}", text, name, 1)
            text = must_sub(r"</head><body>", '<script src="admob.js"></script></head><body>', text, name, 1)
            text = must_sub(r"</head><body>", APP_CSS + "</head><body>", text, name, 1)
        open(p, "w", encoding="utf-8").write(text)
    ads_js = open(os.path.join(HERE, "admob.js"), encoding="utf-8").read()
    open(os.path.join(WWW, "admob.js"), "w", encoding="utf-8").write(ads_js.replace("__BANNER_ID__", ADS["bannerId"]).replace("__VIDEO_ID__", ADS["videoId"]).replace("__VIDEO_MINUTES__", str(ADS["videoEveryMinutes"])))
    plist = os.path.join(HERE, "ios", "App", "App", "Info.plist")
    text = open(plist, encoding="utf-8").read()
    text = must_sub(r"(<key>GADApplicationIdentifier</key>\s*<string>)[^<]*", r"\g<1>" + ADS["appId"], text, "Info.plist", 1)
    open(plist, "w", encoding="utf-8").write(text)
    if any(GOOGLE_TEST in ADS[k] for k in ("appId", "bannerId", "videoId")):
        print("*** TEST ADS: put the real AdMob IDs in admob.json before uploading to Apple ***")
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

    vendor_admob(spm)


def vendor_admob(spm):
    """Copy the AdMob plugin in without its "native ads" part. We only use banners,
    and that part needs webview-native-ui/engine, which uses a private Apple API by
    default: a reason for App Review to say no."""
    src = os.path.join(HERE, "node_modules", "@capacitor-community", "admob")
    dst = os.path.join(spm, "symlinks", "capacitor-community-admob")
    if os.path.islink(dst) or os.path.isfile(dst):
        os.remove(dst)
    elif os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(os.path.join(src, "ios", "Sources"), os.path.join(dst, "ios", "Sources"), ignore=shutil.ignore_patterns("NativeAds"))
    shutil.copy2(os.path.join(src, "LICENSE"), dst)
    p = os.path.join(dst, "ios", "Sources", "AdMobPlugin", "AdMobPlugin.swift")
    t, n = open(p, encoding="utf-8").read(), "AdMobPlugin.swift"
    t = must_sub(r"import WebViewNativeUIEngine\n", "", t, n, 1)
    t = must_sub(r" *CAPPluginMethod\(name: \"\w*NativeAd\w*\"[^\n]*\n", "", t, n)
    t = must_sub(r" *private let nativeAdExecutor[^\n]*\n *private var nativeAdDocument[^\n]*\n", "", t, n, 1)
    t = must_sub(r"    deinit \{.*?\n    \}\n\n", "", t, n, 1)
    t = must_sub(r" *nativeAdExecutor\.plugin = self\n", "", t, n, 1)
    t = must_sub(r"\n    // MARK: Native ads research preview.*\Z", "}\n", t, n, 1)
    open(p, "w", encoding="utf-8").write(t)
    pkg = open(os.path.join(src, "Package.swift"), encoding="utf-8").read()
    n = "AdMob Package.swift"
    pkg = must_sub(r" *\.package\(url: \"[^\"]*webview-native-ui[^\n]*\n", "", pkg, n, 1)
    pkg = must_sub(r" *\.product\(name: \"WebViewNativeUIEngine\"[^\n]*\n", "", pkg, n, 1)
    pkg = must_sub(r"\.package\([^\n]*(ionic-team/capacitor|capacitor-ios)[^\n]*\),", '.package(name: "capacitor-ios", path: "../capacitor-ios"),', pkg, n, 1)
    pkg = must_sub(r'(name: "Capacitor", package: )"[^"]*"', r'\1"capacitor-ios"', pkg, n, 1)
    pkg = must_sub(r",\s*\.testTarget\(.*?path: \"ios/Tests/[^\"]*\"\)", "", pkg, n, 1)
    open(os.path.join(dst, "Package.swift"), "w", encoding="utf-8").write(pkg)
    for root, _, files in os.walk(dst):
        for f in files:
            if f.endswith(".swift") and re.search(r"NativeUI|nativeAd|NativeAd|webview-native", open(os.path.join(root, f), encoding="utf-8").read()):
                sys.exit("build.py: native ads code still in " + f)
    app_pkg = os.path.join(spm, "Package.swift")
    text = open(app_pkg, encoding="utf-8").read()
    text = must_sub(r'path: "[^"]*node_modules/@capacitor-community/admob"', 'path: "symlinks/capacitor-community-admob"', text, "Package.swift", 1)
    open(app_pkg, "w", encoding="utf-8").write(text)
    print("AdMob plugin copied into", dst)


if __name__ == "__main__":
    vendor() if "--vendor" in sys.argv else build()
