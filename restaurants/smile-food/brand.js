/* Smile Food - brand configuration (generated from brand.json; do not edit by hand,
 * change brand.json and run scripts/apply-brand.mjs or scripts/new-restaurant.ps1). */
(function () {
  var BRAND = {
    slug: "smile-food",
    name: "Smile Food",
    namePascal: "SmileFood",
    tagline: { en: "Good food, made with a smile", fr: "Une cuisine généreuse, servie avec le sourire", ar: "طعامٌ شهيّ يصنع الابتسامة" },
    siteUrl: "https://qrrestodz.github.io/smile-food-",
    orderPrefix: "SF",
    currency: "DA",
    phones: ["0673455742","0799917014"],
    whatsapp: "213781673388",
    logo: { wide: "img/logo.webp", icon: "favicon.png" },
    colors: {
      primary: "#92101f", primaryDark: "#6a0914", primaryDeep: "#4b0b13", primarySoft: "#a82435",
      accent: "#f5b800", accentLight: "#ffd23f", orange: "#ee6f2d", orangeDark: "#b8470c",
      cream: "#f7f1e6", paper: "#fffdf9", ink: "#2a1a17", muted: "#7a6860", line: "#ead9c3"
    },
    features: {"delivery":true,"pickup":true,"dineIn":true,"dineInAutoApprove":false},
    supabase: { url: "https://wktiaiowiwoiuyejqwgq.supabase.co", key: "sb_publishable_GitDCispBsVKYPPIljapCg_fnEehee7" },
    android: { packageBase: "dz.smilefood", app: "dz.smilefood.app", admin: "dz.smilefood.admin", table: "dz.smilefood.table" },
    desktop: { appId: "dz.smilefood.dashboard", productName: "Smile Food Dashboard" }
  };
  window.BRAND = BRAND;
  window.RESTAURANT_CONFIG = { SUPABASE_URL: BRAND.supabase.url, SUPABASE_ANON_KEY: BRAND.supabase.key };
  try {
    var m = document.querySelector('meta[name="theme-color"]');
    if (m && BRAND.colors && BRAND.colors.primary) m.setAttribute('content', BRAND.colors.primary);
  } catch (e) {}
})();
