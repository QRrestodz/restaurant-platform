'use strict';
/* =====================================================================
 * Restaurant Dashboard - Electron shell around the restaurant's admin
 * website (branded per restaurant through ../brand.json + desktop.config.json).
 *
 *  - Loads  <brand.siteUrl>/admin/  in a secure BrowserWindow (no Node in page)
 *  - External links (WhatsApp, maps, phone, ...) open in the default browser
 *  - Web notifications are allowed (new-order alerts + sound)
 *  - window.print() opens the system print dialog (receipts / QR sheets)
 *  - Single instance, remembered window size, optional tray + auto-launch
 * ===================================================================== */

const { app, BrowserWindow, shell, Menu, Tray, nativeImage, dialog, session } = require('electron');
const path = require('node:path');
const fs = require('node:fs');

const ROOT = path.join(__dirname, '..');

function readJson(file, fallback) {
  try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch (e) { return fallback; }
}

const brand = readJson(path.join(ROOT, 'brand.json'), {});
const userCfg = readJson(path.join(__dirname, 'desktop.config.json'), {});
const colors = brand.colors || {};
const siteUrl = String(brand.siteUrl || 'https://example.com').replace(/\/+$/, '');

const cfg = Object.assign({
  adminUrl: siteUrl + '/admin/',
  width: 1280,
  height: 860,
  fullscreen: false,
  kiosk: false,
  autoLaunch: false,
  tray: true,
  closeToTray: false
}, userCfg);
if (process.env.RESTAURANT_ADMIN_URL) cfg.adminUrl = process.env.RESTAURANT_ADMIN_URL;
cfg.adminUrl = String(cfg.adminUrl || '').trim();
if (!cfg.adminUrl) cfg.adminUrl = siteUrl + '/admin/';
if (!/\/admin\/?(\?.*)?$/.test(cfg.adminUrl) && !/^https?:\/\/[^/]+\/?$/.test(cfg.adminUrl)) cfg.adminUrl += '/';
if (!/^https?:\/\//i.test(cfg.adminUrl)) cfg.adminUrl = 'https://' + cfg.adminUrl;

const APP_NAME = (brand.desktop && brand.desktop.productName) || ((brand.name || 'My Restaurant') + ' Dashboard');
const APP_ID = (brand.desktop && brand.desktop.appId) || 'dz.myrestaurant.dashboard';
const PRIMARY = colors.primary || '#8f1d2c';
const CREAM = colors.cream || '#fbf6ee';

const ICON_PNG = path.join(__dirname, 'tools', 'icon.png');
const iconImg = nativeImage.createFromPath(ICON_PNG);
const hasIcon = !iconImg.isEmpty();

app.setAppUserModelId(APP_ID);
app.setName(APP_NAME);
if (!app.requestSingleInstanceLock()) {
  app.quit();
}

// let notification sounds play without a click first
app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required');

let win = null;
let tray = null;
let quitting = false;

const stateFile = () => path.join(app.getPath('userData'), 'window-state.json');
function loadBounds() {
  const st = readJson(stateFile(), null);
  const b = { width: Math.max(900, Number(cfg.width) || 1280), height: Math.max(600, Number(cfg.height) || 860) };
  if (st && Number.isFinite(st.width) && Number.isFinite(st.height) && Number.isFinite(st.x) && Number.isFinite(st.y)) {
    // only reuse the position if it is still on a connected display
    const { screen } = require('electron');
    const onScreen = screen.getAllDisplays().some((d) => {
      const a = d.workArea;
      return st.x < a.x + a.width - 80 && st.x + st.width > a.x + 80 && st.y >= a.y - 10 && st.y < a.y + a.height - 80;
    });
    if (onScreen) return { x: Math.round(st.x), y: Math.round(st.y), width: Math.round(st.width), height: Math.round(st.height) };
  }
  return b;
}
function saveBounds() {
  if (!win || win.isDestroyed()) return;
  try {
    const b = win.getNormalBounds ? win.getNormalBounds() : win.getBounds();
    fs.writeFileSync(stateFile(), JSON.stringify(b));
  } catch (e) {}
}

function isAdminOrigin(url) {
  try { return new URL(url).origin === new URL(cfg.adminUrl).origin; } catch (e) { return false; }
}
function isExternalProto(url) {
  return /^(https?:|mailto:|tel:|sms:|whatsapp:)/i.test(String(url || ''));
}

function offlinePage() {
  const html = `<!doctype html><html><head><meta charset="utf-8"><title>${APP_NAME}</title>
<style>html,body{margin:0;height:100%;background:${CREAM};color:${colors.ink || '#2a1a17'};font-family:'Segoe UI',system-ui,sans-serif}
body{display:flex;align-items:center;justify-content:center;text-align:center}div{padding:30px;max-width:420px}
h1{font-size:22px;margin:0 0 10px;color:${PRIMARY}}p{color:${colors.muted || '#7a6860'};font-size:14px;line-height:1.6;margin:0 0 22px}
button{background:${PRIMARY};color:#fff8e1;border:0;border-radius:10px;padding:12px 32px;font-size:15px;font-weight:600;cursor:pointer}
small{display:block;margin-top:16px;color:${colors.muted || '#7a6860'};word-break:break-all}</style></head>
<body><div><h1>Cannot reach the dashboard</h1>
<p>The dashboard server did not respond. Check the internet connection and try again.</p>
<button onclick="location.href=${JSON.stringify(cfg.adminUrl)}">Try again</button>
<small>${cfg.adminUrl}</small></div></body></html>`;
  return 'data:text/html;charset=utf-8,' + encodeURIComponent(html);
}

function createWindow() {
  const b = loadBounds();
  win = new BrowserWindow({
    x: b.x, y: b.y, width: b.width, height: b.height,
    minWidth: 900, minHeight: 600,
    title: APP_NAME,
    backgroundColor: CREAM,
    icon: hasIcon ? ICON_PNG : undefined,
    show: false,
    autoHideMenuBar: true,
    fullscreen: !!cfg.fullscreen,
    kiosk: !!cfg.kiosk,
    webPreferences: {
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      spellcheck: false,
      backgroundThrottling: false,
      webSecurity: true
    }
  });

  win.once('ready-to-show', () => {
    try { win.show(); } catch (e) {}
  });

  // External links (WhatsApp, maps, phone, ...) open in the default browser; the admin site stays in the app.
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (isAdminOrigin(url)) {
      return { action: 'allow', overrideBrowserWindowOptions: { autoHideMenuBar: true, backgroundColor: CREAM } };
    }
    if (isExternalProto(url)) shell.openExternal(url);
    return { action: 'deny' };
  });
  win.webContents.on('will-navigate', (ev, url) => {
    if (isAdminOrigin(url) || url.startsWith('data:') || url.startsWith('about:')) return;
    ev.preventDefault();
    if (isExternalProto(url)) shell.openExternal(url);
  });

  win.webContents.on('did-fail-load', (ev, code, desc, url, isMainFrame) => {
    if (!isMainFrame || code === -3) return; // -3 = cancelled navigation
    try { win.loadURL(offlinePage()); } catch (e) {}
  });

  // keep the brand window title even if the page changes it (the pending-orders counter is still shown by the page)
  win.on('page-title-updated', (ev) => { ev.preventDefault(); });
  win.on('close', (ev) => {
    saveBounds();
    if (!quitting && cfg.tray && cfg.closeToTray) {
      ev.preventDefault();
      win.hide();
    }
  });
  win.on('closed', () => { win = null; });

  win.loadURL(cfg.adminUrl);
}

function showWindow() {
  if (!win) { createWindow(); return; }
  if (win.isMinimized()) win.restore();
  win.show();
  win.focus();
}

function buildMenu() {
  const template = [
    {
      label: 'File',
      submenu: [
        { label: 'Open dashboard in browser', click: () => shell.openExternal(cfg.adminUrl) },
        { type: 'separator' },
        { label: 'Quit', accelerator: 'Alt+F4', click: () => { quitting = true; app.quit(); } }
      ]
    },
    {
      label: 'View',
      submenu: [
        { label: 'Reload', accelerator: 'F5', click: () => win && win.reload() },
        { label: 'Force reload', accelerator: 'CmdOrCtrl+F5', click: () => win && win.webContents.reloadIgnoringCache() },
        { type: 'separator' },
        { label: 'Zoom in', accelerator: 'CmdOrCtrl+=', click: () => win && win.webContents.setZoomLevel(Math.min(3, win.webContents.getZoomLevel() + 0.5)) },
        { label: 'Zoom out', accelerator: 'CmdOrCtrl+-', click: () => win && win.webContents.setZoomLevel(Math.max(-3, win.webContents.getZoomLevel() - 0.5)) },
        { label: 'Actual size', accelerator: 'CmdOrCtrl+0', click: () => win && win.webContents.setZoomLevel(0) },
        { type: 'separator' },
        { label: 'Full screen', accelerator: 'F11', click: () => win && win.setFullScreen(!win.isFullScreen()) },
        { label: 'Developer tools', accelerator: 'CmdOrCtrl+Shift+I', click: () => win && win.webContents.toggleDevTools() }
      ]
    },
    {
      label: 'Help',
      submenu: [
        {
          label: 'About',
          click: () => {
            dialog.showMessageBox(win || undefined, {
              type: 'info',
              title: APP_NAME,
              message: APP_NAME,
              detail: 'Desktop dashboard ' + app.getVersion() + '\n' + cfg.adminUrl +
                '\nElectron ' + process.versions.electron + ' - Chromium ' + process.versions.chrome,
              buttons: ['OK']
            });
          }
        },
        {
          label: 'Test notification',
          click: () => {
            if (!win) return;
            win.webContents.executeJavaScript(
              "(function(){try{var n=new Notification('" + String(APP_NAME).replace(/'/g, "\\'") + "',{body:'Notifications are working. New orders will alert you like this.'});}catch(e){}})();",
              true
            ).catch(() => {});
          }
        }
      ]
    }
  ];
  try { Menu.setApplicationMenu(Menu.buildFromTemplate(template)); } catch (e) {}
}

function setupTray() {
  if (!cfg.tray) return;
  if (!hasIcon) return;
  try {
    const img = iconImg.resize({ width: 32, height: 32 });
    tray = new Tray(img);
    tray.setToolTip(APP_NAME);
    tray.setContextMenu(Menu.buildFromTemplate([
      { label: 'Open dashboard', click: () => showWindow() },
      { label: 'Open in browser', click: () => shell.openExternal(cfg.adminUrl) },
      { type: 'separator' },
      { label: 'Quit', click: () => { quitting = true; app.quit(); } }
    ]));
    tray.on('click', () => {
      if (win && win.isVisible() && !win.isMinimized()) win.focus(); else showWindow();
    });
  } catch (e) {
    tray = null;
  }
}

function setupPermissions() {
  const ses = session.defaultSession;
  try {
    ses.setPermissionRequestHandler((wc, permission, cb) => {
      cb(permission === 'notifications' || permission === 'fullscreen' || permission === 'clipboard-sanitized-write');
    });
    ses.setPermissionCheckHandler((wc, permission) => permission === 'notifications');
  } catch (e) {}
}

app.on('second-instance', () => {
  showWindow();
});

app.whenReady().then(() => {
  setupPermissions();
  buildMenu();
  createWindow();
  setupTray();
  if (cfg.autoLaunch && app.isPackaged) {
    try { app.setLoginItemSettings({ openAtLogin: true, path: process.execPath }); } catch (e) {}
  }
});

app.on('before-quit', () => { quitting = true; saveBounds(); });
app.on('window-all-closed', () => {
  if (tray && !quitting) return; // keep running in the tray
  if (process.platform !== 'darwin') app.quit();
});
app.on('activate', () => {
  if (BrowserWindow.getAllWindows().length === 0) createWindow();
});
