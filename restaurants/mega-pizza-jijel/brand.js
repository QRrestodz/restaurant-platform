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
    phones: ["0600000000","0600000001"],
    whatsapp: "213600000000",
    logo: { wide: "img/logo.webp", icon: "favicon.png" },
    colors: {
      primary: "#8f1d2c", primaryDark: "#64101c", primaryDeep: "#4b0b13", primarySoft: "#a82435",
      accent: "#f0b400", accentLight: "#ffd23f", orange: "#ee6f2d", orangeDark: "#b8470c",
      cream: "#fbf6ee", paper: "#fffdf9", ink: "#2a1a17", muted: "#7a6860", line: "#ead9c3"
    },
    features: {"delivery":true,"pickup":true,"dineIn":true,"dineInAutoApprove":false},
    supabase: { url: "https://rkmwwszkispxkddbuqo.supabase.co", key: "sb_publishable_xb2oCAaG0inOxMkFk2BAgQ_gNSLphMN" },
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
