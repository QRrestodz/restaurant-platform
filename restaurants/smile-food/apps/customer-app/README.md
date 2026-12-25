# Smile Food — customer Android app (APK)

A tiny Android wrapper around the customer website (`https://qrrestodz.github.io/smile-food-/`). Shown as a
“Get our Android app” card on the welcome page of the website (`index.html` → download
`SmileFood.apk`, served from `apps/customer-app/customer.apk`).

**Download / install:** [`customer.apk`](customer.apk) — open on an Android phone
(allow “Install unknown apps” for the browser once). Requires **Android 7.0+** and internet.
Only permission: internet.

What the app adds on top of the website:

- own launcher icon + full-screen view (no address bar, no browser)
- **Call us** numbers open the phone dialer, **WhatsApp** opens WhatsApp, map links open Maps
- **No internet** → friendly page with a “Try again” button
- **Update prompt:** on launch it checks `apps/customer-app/version.json`; when a newer version
  is published it shows **Update available** → **Update now** opens the new APK download in the
  browser (install over the old app, data kept) or **Later**
- back button support; cart, order history and tracking work exactly as on the site
  (same localStorage, same live menu from Supabase)
- the “Get our Android app” card is hidden inside the app

Like the admin app, it just loads the live website, so menu, prices, ordering and languages
(EN / FR / AR) update automatically without rebuilding the APK.

## Rebuild

Requirements: JDK 17+ (`JAVA_HOME`) and Android SDK `platforms;android-34` + `build-tools;35.0.0`.

```powershell
cd apps\customer-app
pwsh -File build.ps1            # -> customer.apk
```

- Signed with the same key as the admin and table apps: `..\..\signing\smilefood-admin.jks`
  (alias `smilefood`, password `SmileFood-Admin-Keystore-2026`). Keep it backed up.
- Bump `android:versionCode` / `android:versionName` in `AndroidManifest.xml` **and** the same
  values in `version.json` (`notes` is shown in the update dialog) for releases.
- `tools/make-icons.ps1` regenerates the icons from `tools/icon-source.png`.

## Files

```
customer-app/
├── AndroidManifest.xml
├── src/dz/smilefood/app/MainActivity.java   WebView wrapper (dialer/WhatsApp/Maps links, offline page)
├── res/mipmap-*/ic_launcher.png             launcher icons
├── tools/make-icons.ps1, icon-source.png    icon generator
├── version.json                              latest version for the in-app update prompt
├── build.ps1                                build + sign (aapt2, javac, d8, zipalign, apksigner)
└── customer.apk                              built app
```
