# Desktop dashboard (Windows, Electron)

A small branded desktop app that shows the restaurant's **admin dashboard** in its own
window — so the restaurant can keep orders open on a PC without a browser tab, with sound
alerts and a taskbar/tray icon.

- Loads `https://<restaurant-site>/admin/` (from `../brand.json` -> `siteUrl`, or
  `desktop.config.json` -> `adminUrl`).
- Works exactly like the admin website: orders, channel filters (Delivery / Pickup / Dine-in),
  approve / prepare / mark served, menu, settings, table QR sheet printing and thermal receipt
  printing (`window.print()` opens the system print dialog).
- External links (WhatsApp, phone, maps) open in the default browser.
- Web notifications are allowed (new-order alerts + sound when allowed by the site).
- Remembers window size/position, single instance only.

## Configuration — `desktop.config.json`

| key | default | meaning |
|-----|---------|---------|
| `adminUrl` | `https://example.com/admin/` | URL the window opens (rewritten from `brand.json.siteUrl` by `apply-brand.mjs`) |
| `width`, `height` | `1280`, `860` | initial window size |
| `fullscreen` | `false` | start full screen |
| `kiosk` | `false` | lock the window to the dashboard (no menu/close) |
| `autoLaunch` | `false` | start automatically with Windows (packaged builds only) |
| `tray` | `true` | tray icon (click to show, right-click for menu) |
| `closeToTray` | `false` | if `true`, the X button hides to the tray instead of quitting |

Environment variable `RESTAURANT_ADMIN_URL` overrides `adminUrl` (useful for testing against
the local mock server: `$env:RESTAURANT_ADMIN_URL='http://localhost:54321/admin/'`).

## Run during development

```powershell
npm install
npm start
```

## Build the Windows app

```powershell
pwsh -File build.ps1
# -> dist\<Product Name>-win32-x64\<Product Name>.exe   (+ .zip)
```

The product name, exe icon, window icon and app id come from `brand.json`
(`desktop.productName`, `desktop.appId`, `colors.primary`, `apps/admin-app/tools/icon-source.png`),
all applied by `scripts/apply-brand.mjs` / `scripts/new-restaurant.ps1`.

The first build downloads Electron (~100 MB). `-Arch arm64` builds for Windows on ARM;
`-SkipInstall` reuses an existing `node_modules`.
