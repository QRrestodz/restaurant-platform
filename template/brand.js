/* My Restaurant - brand configuration (generated from brand.json; do not edit by hand,
 * change brand.json and run scripts/apply-brand.mjs or scripts/new-restaurant.ps1). */
(function () {
  var BRAND = {
    slug: "template",
    name: "My Restaurant",
    namePascal: "MyRestaurant",
    tagline: { en: "Good food, made with care", fr: "Une cuisine généreuse, préparée avec soin", ar: "طعام لذيذ يُحضَّر بعناية" },
    siteUrl: "https://example.com",
    orderPrefix: "ORD",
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
    supabase: { url: "http://localhost:54321", key: "mock-anon-key" },
    android: { packageBase: "dz.restaurantplatform", app: "dz.restaurantplatform.app", admin: "dz.restaurantplatform.admin", table: "dz.restaurantplatform.table" },
    desktop: { appId: "dz.restaurantplatform.dashboard", productName: "My Restaurant Dashboard" }
  };
  window.BRAND = BRAND;
  window.RESTAURANT_CONFIG = { SUPABASE_URL: BRAND.supabase.url, SUPABASE_ANON_KEY: BRAND.supabase.key };
  try {
    var m = document.querySelector('meta[name="theme-color"]');
    if (m && BRAND.colors && BRAND.colors.primary) m.setAttribute('content', BRAND.colors.primary);
  } catch (e) {}
})();
