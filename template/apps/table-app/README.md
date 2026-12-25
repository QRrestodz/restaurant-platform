# Table app (dine-in tablets)

Android wrapper around the restaurant's `table.html` menu page, made for **tablets placed on
the restaurant tables** (or wall-mounted kiosk tablets).

- **No login.** The tablet is bound to a table number and opens `table.html?table=N` directly.
- **First launch:** a small dialog asks "Which table is this tablet for?". Enter the number
  written on the table (e.g. `5` or `A3`).
- **Changing the table:** tap the **Table** button at the top of the menu and enter the new
  number — the app remembers it for the next launch.
- **Bulk provisioning (optional):** bind a table from ADB or any MDM:
  ```powershell
  adb shell am start -n dz.restaurantplatform.table/.MainActivity --es table 5
  ```
- Keeps the screen on and hides the system bars while the menu is open.
- Back button navigates inside the page; double-press back to close the app.

The menu, tables, prices, settings and branding are **not** inside the APK — they come from the
website and Supabase, so updating the site updates every tablet instantly.

## Build

Requirements: JDK 17+ and Android SDK with `platforms;android-34` + `build-tools;35.0.0`
(same setup as the customer app).

```powershell
cd apps\table-app
pwsh -File build.ps1
# -> table.apk   (signed with ..\..\signing\android.jks, shared with the customer/admin apps;
#                 alias `restaurant`, password `Restaurant-Android-Key-2026`)
```

The site URL, host, app name, package name and colors are filled in by
`scripts/apply-brand.mjs` from `brand.json` (or by `scripts/new-restaurant.ps1` when cloning).
The built APK is served at `apps/table-app/table.apk`; install it on each tablet (or use an
MDM), bind the table (first launch dialog, the Table button, or the ADB command above) and
leave the screen on the menu. The page's Table chip sends the number back to the app through
`AndroidApp.setTable(...)`, so changing the table from the page also rebinds the tablet.

## Install on a tablet

```powershell
adb install -r table.apk
```
