# Football XI iPhone app

The iPhone app is the same game as footballxi.co, packed inside a real app with
[Capacitor](https://capacitorjs.com). The game files live inside the app, so it
opens instantly and works offline (online accounts, ranked and friends still need
internet).

Differences from the website:

- No AdSense, Google Analytics or cookie banner. Ads come from AdMob instead: a
  banner, and a full-screen ad at the first break after every 3 minutes
  (`videoEveryMinutes`). Never on matches, drafts, packs, the Store or log-in, and
  gone with No Ads (`admob.js`).
- The page leaves room for the iPhone notch and home bar.
- The game's own play counter (the dashboard) also counts app players.

## Open it on your Mac

1. Install **Xcode** from the Mac App Store (free, large download).
2. On GitHub, open the `ios-app` branch, press **Code → Download ZIP**, and unzip it.
3. Double-click `ios-app/ios/App/App.xcodeproj`. Xcode opens the app.
4. Click **App** in the left-hand list, then the **Signing & Capabilities** tab, and
   pick your **Team** (your Apple ID; sign in with Xcode → Settings → Accounts).
5. At the top, choose an iPhone simulator (or your own iPhone on a cable) and press ▶.

## Put it on the App Store

Needs an Apple Developer account ($99 a year, developer.apple.com).

1. In App Store Connect (appstoreconnect.apple.com) → Apps → **+** → New App:
   name *Football XI*, bundle ID **co.footballxi.app**, SKU `footballxi`.
2. In Xcode choose **Any iOS Device (arm64)** at the top, then **Product → Archive**.
3. In the window that opens, press **Distribute App → App Store Connect → Upload**.
4. Back in App Store Connect, fill in the description, screenshots (6.9" iPhone),
   privacy policy URL `https://footballxi.co/privacy.html`, age rating, then
   **Add for Review**.

## Ads: before you upload

`admob.json` starts with Google's **test** IDs, which show pretend ads and earn
nothing. In AdMob (the account owner does this):

1. Add the iPhone app, then make one **Banner** and one **Interstitial** ad unit.
2. Put the app ID (`ca-app-pub-...~...`) banner ID and interstitial ID (`ca-app-pub-.../...`, as `videoId`) in
   `admob.json`, then run `npm run build`. It warns you while test IDs are in there.
3. In AdMob → Privacy & messaging, set up the European consent message. The app
   shows no ads when Google's consent check fails.
4. Publish the updated `privacy.html` on the website, and update App Privacy in App
   Store Connect for AdMob (see `app-store/LISTING.md`).

## Updating the app after the game changes

The app has its own copy of the game, so website changes reach the app only when a
new version is built. On a computer with Node 24 or newer, from this folder:

```
npm install
npm run build
```

Then in Xcode raise the **Build** number (App → General), Archive and upload again.
