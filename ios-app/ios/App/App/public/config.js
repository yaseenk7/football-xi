/* Football XI online settings.
   Fill in your Supabase project's URL and its "anon public" key
   (Supabase > Project Settings > API). Both are safe to publish.
   NEVER put the service_role key or your database password here.
   Leave them empty and the game runs offline, saving on this device only. */
window.FXI_CONFIG = {
  supabaseUrl: "https://jmmjilyrxhceqpweqotn.supabase.co",
  supabaseAnonKey: "sb_publishable_6CvCqBMkofPQNOQw8mlwCQ_3-aee4dQ",
  emailDomain: "players.footballxi.invalid",
  /* Store (RevenueCat). Both are PUBLIC keys, made to sit in the app and page:
     RevenueCat > Project > API keys. iPhone app: "appl_...". Website (Web Billing
     with Stripe): "rcb_...". Leave them empty and the Store shows "Coming soon".
     NEVER put a RevenueCat secret key ("sk_...") here. */
  revenuecatIosKey: "appl_DQPyYSXxvDjzUgyXebNQADGCzeu",
  revenuecatWebKey: ""
};
