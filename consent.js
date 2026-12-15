/* Cookie consent for visitors in Europe and the UK.
   Google Analytics starts with cookies off for them (see the head of each page).
   This shows a small Accept / Reject bar to visitors whose device is set to a
   European time zone, remembers the choice on this device, and tells Google.
   Anyone can change their mind with the "Cookie settings" link in the footer. */
(function(){
  var KEY = "fxi_consent";
  function stored(){ try{ return localStorage.getItem(KEY); }catch(e){ return null; } }
  function inEurope(){
    try{
      var tz = Intl.DateTimeFormat().resolvedOptions().timeZone || "";
      return /^Europe\//.test(tz) || /^Atlantic\/(Reykjavik|Canary|Madeira|Azores|Faroe)$/.test(tz);
    }catch(e){ return false; }
  }
  function apply(choice){
    var v = choice==="yes" ? "granted" : "denied";
    if(typeof window.gtag==="function"){
      window.gtag("consent", "update", {analytics_storage:v, ad_storage:v, ad_user_data:v, ad_personalization:v});
    }
  }
  function choose(choice){
    try{ localStorage.setItem(KEY, choice); }catch(e){}
    apply(choice);
    var bar = document.getElementById("fxi-consent");
    if(bar) bar.parentNode.removeChild(bar);
  }
  function show(){
    if(document.getElementById("fxi-consent")) return;
    var bar = document.createElement("div");
    bar.id = "fxi-consent";
    bar.setAttribute("role", "dialog");
    bar.setAttribute("aria-label", "Cookie choices");
    bar.innerHTML =
      '<p>Football XI uses cookies to count visits and, in future, to show ads. Is that OK? '+
      '<a href="privacy.html">Privacy policy</a></p>'+
      '<div><button type="button" data-c="no">Reject</button><button type="button" data-c="yes" class="yes">Accept</button></div>';
    bar.addEventListener("click", function(e){
      var c = e.target && e.target.getAttribute && e.target.getAttribute("data-c");
      if(c) choose(c);
    });
    var css = document.createElement("style");
    css.textContent =
      '#fxi-consent{position:fixed;left:12px;right:12px;bottom:12px;z-index:9999;max-width:620px;margin:0 auto;'+
      'display:flex;flex-wrap:wrap;align-items:center;gap:10px 16px;padding:14px 16px;border-radius:14px;'+
      'background:#121810;color:#eef2ea;border:1px solid rgba(214,224,206,.18);box-shadow:0 10px 30px rgba(0,0,0,.35);'+
      'font:14px/1.45 system-ui,-apple-system,"Segoe UI",sans-serif;}'+
      '#fxi-consent p{margin:0;flex:1 1 260px;}#fxi-consent a{color:#7fd39c;}'+
      '#fxi-consent div{display:flex;gap:8px;}'+
      '#fxi-consent button{font:inherit;font-weight:700;padding:8px 16px;border-radius:999px;cursor:pointer;'+
      'border:1px solid rgba(214,224,206,.35);background:transparent;color:inherit;}'+
      '#fxi-consent button.yes{background:#2f8f55;border-color:#2f8f55;color:#fff;}';
    bar.appendChild(css);
    document.body.appendChild(bar);
  }
  window.fxiCookieSettings = show;
  function start(){
    var s = stored();
    if(s) apply(s);
    else if(inEurope()) show();
  }
  if(document.readyState==="loading") document.addEventListener("DOMContentLoaded", start);
  else start();
})();
