/* iPhone app only: one small AdMob banner at the bottom of the screen.
   build.py copies this into the app, fills in the ad ID from admob.json, and makes
   the game call fxiAds(screen, loggedOut) after every render.
   - Never on matches, drafts, packs, the Store or the log-in screens.
   - Never for players who have No Ads (body.noads).
   - Young players use this game: ads are not personalised, are rated for everyone,
     and the app never asks to track anyone. */
(function(){
  var ID = "ca-app-pub-3940256099942544/2435281174";
  var SCREENS = ["home","setup","complete","mysquad","shop","achievements","career","record","friends","leaderboard"];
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
  window.fxiAds = function(s, loggedOut){ screen = s; out = !!loggedOut; update(); };

  function start(){
    var C = window.Capacitor;
    if(!C || !C.isNativePlatform || !C.isNativePlatform() || !C.Plugins || !C.Plugins.AdMob) return;
    A = C.Plugins.AdMob;
    A.addListener("bannerAdSizeChanged", function(s){ pad(want ? s.height : 0); });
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
