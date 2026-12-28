/* Mega Pizza Jijel - brand configuration (generated from brand.json; do not edit by hand,
 * change brand.json and run scripts/apply-brand.mjs or scripts/new-restaurant.ps1). */
(function () {
  var BRAND = {
    slug: "mega-pizza-jijel",
    name: "Mega Pizza Jijel",
    namePascal: "MegaPizzaJijel",
    tagline: { en: "Hot pizza, made fresh in Jijel", fr: "Pizza chaude, préparée fraîche à Jijel", ar: "بيتزا ساخنة طازجة من جيجل" },
    siteUrl: "https://example.com",
    orderPrefix: "MPJ",
    currency: "DA",
    phones: ["0550501810","0795949447"],
    whatsapp: "213550501810",
    logo: { wide: "img/logo.webp", icon: "favicon.png" },
    colors: {
      primary: "#ff385c", primaryDark: "#e00b41", primaryDeep: "#222222", primarySoft: "#ff385c",
      accent: "#222222", accentLight: "#ffffff", orange: "#ff385c", orangeDark: "#e00b41",
      cream: "#ffffff", paper: "#ffffff", ink: "#222222", muted: "#6a6a6a", line: "#dddddd"
    },
    features: {"delivery":true,"pickup":true,"dineIn":true,"dineInAutoApprove":false},
    supabase: { url: "https://rkmwwszskispxkddbuqo.supabase.co", key: "sb_publishable_xb2oCAaG0inOxMkFk2BAgQ_gNSLphMN" },
    android: { packageBase: "dz.megapizzajijel", app: "dz.megapizzajijel.app", admin: "dz.megapizzajijel.admin", table: "dz.megapizzajijel.table" },
    desktop: { appId: "dz.megapizzajijel.dashboard", productName: "Mega Pizza Jijel Dashboard" }
  };
  window.BRAND = BRAND;
  window.RESTAURANT_CONFIG = { SUPABASE_URL: BRAND.supabase.url, SUPABASE_ANON_KEY: BRAND.supabase.key };
  try {
    var m = document.querySelector('meta[name="theme-color"]');
    if (m && BRAND.colors && BRAND.colors.primary) m.setAttribute('content', BRAND.colors.primary);
  } catch (e) {}
})();
