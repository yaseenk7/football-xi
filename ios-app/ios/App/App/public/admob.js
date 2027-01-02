/* iPhone app only: a small AdMob banner at the bottom of the screen, and a
   full-screen ad at a natural break once enough minutes have gone by.
   build.py copies this into the app, fills in the ad IDs from admob.json, and makes
   the game call fxiAds(screen, loggedOut, careerRound, skipping) after every render.
   - Never on matches, drafts, packs, the Store or the log-in screens.
   - Never for players who have No Ads (body.noads).
   - Young players use this game: ads are not personalised, are rated for everyone,
     and the app never asks to track anyone. */
(function(){
  var ID = "ca-app-pub-3940256099942544/2435281174";
  var SCREENS = ["home","setup","complete","mysquad","shop","achievements","career","record","friends","leaderboard"];
  var VIDEO = "ca-app-pub-3940256099942544/4411468910", EVERY = 3*60000;
  var last = Date.now(), ready = false, loading = false, readyAt = 0, open = false, round = "";
  var A = null, allowed = false, want = false, shown = false, made = false, busy = false, screen = "", out = true;

  function pad(h){ document.documentElement.style.setProperty("--fxi-ad", (h || 0)+"px"); }
  function update(){
    want = allowed && !out && SCREENS.indexOf(screen)>=0 && !document.body.classList.contains("noads");
    sync();
  }
  /* one native call at a time, then look again: quick taps can't leave it in the wrong state */
  function sync(){
    if(busy || !A || want===shown) return;
    busy = true;
    var go = want, p;
    if(!go) p = A.hideBanner();
    else if(made) p = A.resumeBanner();
    else p = A.showBanner({adId:ID, adSize:"ADAPTIVE_BANNER", position:"BOTTOM_CENTER", margin:0, npa:true});
    p.then(function(){ if(go) made = true; }, function(){ if(go) made = false; }).then(function(){
      shown = go; busy = false;
      if(!go) pad(0);
      sync();
    });
  }
  /* Full-screen ad: only on the way into one of SCREENS, or when a career round has
     just been played. Never in the middle of a match, a draft or a season skip
     (Google's rules: no surprise ads while someone is playing). */
  function loadVideo(){
    if(!allowed || ready || loading || document.body.classList.contains("noads")) return;
    loading = true;
    A.prepareInterstitial({adId:VIDEO, npa:true}).then(function(){ loading = false; ready = true; readyAt = Date.now(); }, function(){ loading = false; });
  }
  function closed(){ open = false; last = Date.now(); }
  function video(){
    if(!want || open || Date.now()-last < EVERY) return;
    if(ready && Date.now()-readyAt > 55*60000) ready = false; /* Google drops them after an hour */
    if(!ready){ loadVideo(); return; } /* not here yet: try again at the next break */
    open = true; ready = false;
    A.showInterstitial().catch(closed);
  }
  window.fxiAds = function(s, loggedOut, r, skipping){
    var brk = (s!==screen && screen!=="") || (s==="career" && r && round && r!==round);
    screen = s; out = !!loggedOut;
    if(!skipping) round = r || "";
    update();
    if(allowed && Date.now()-last > EVERY-60000) loadVideo();
    if(brk && !skipping) video();
  };

  function start(){
    var C = window.Capacitor;
    if(!C || !C.isNativePlatform || !C.isNativePlatform() || !C.Plugins || !C.Plugins.AdMob) return;
    A = C.Plugins.AdMob;
    A.addListener("bannerAdSizeChanged", function(s){ pad(want ? s.height : 0); });
    A.addListener("interstitialAdDismissed", closed);
    A.addListener("interstitialAdFailedToShow", closed);
    /* an ad that arrives after the player has moved on (into a match, say) is put away again */
    A.addListener("bannerAdLoaded", function(){ if(!want) A.hideBanner().then(function(){ pad(0); }); });
    /* no ad to show: start again from nothing at the next screen */
    A.addListener("bannerAdFailedToLoad", function(){ made = false; shown = false; pad(0); });
    /* Google's consent check first. If it says no, or can't be reached, there are no ads. */
    A.requestConsentInfo({tagForUnderAgeOfConsent:true}).then(function(i){
      return i.status==="REQUIRED" && i.isConsentFormAvailable ? A.showConsentForm() : i;
    }).then(function(i){
      if(!i.canRequestAds) return;
      return A.initialize({tagForUnderAgeOfConsent:true, maxAdContentRating:"General"}).then(function(){ allowed = true; update(); });
    }).catch(function(){});
    new MutationObserver(update).observe(document.body, {attributes:true, attributeFilter:["class"]});
  }
  if(document.readyState==="loading") document.addEventListener("DOMContentLoaded", start); else start();
})();
