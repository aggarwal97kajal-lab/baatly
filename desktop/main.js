// BAATLY for Windows: BAATLY Web in a window of its own, plus what a browser can't do. It stays by the
// clock when closed, calls get a window above everything, and messages can be answered from the alert.
const { app, BrowserWindow, Menu, Tray, desktopCapturer, ipcMain, nativeImage, powerMonitor, screen, session, shell } = require('electron');
const { randomBytes, scryptSync, timingSafeEqual } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const SITE = (!app.isPackaged && process.env.BAATLY_SITE) || 'https://web.baatly.workers.dev';
const ORIGIN = new URL(SITE).origin;
const page = (n) => path.join(__dirname, 'pages', n);
const ICON = path.join(__dirname, 'art', 'icon.png');
const ours = (url) => {
  try {
    return new URL(url).origin === ORIGIN;
  } catch {
    return false;
  }
};

app.setAppUserModelId('app.baatly.desktop');
if (process.env.BAATLY_DATA && !app.isPackaged) app.setPath('userData', process.env.BAATLY_DATA);
if (!app.requestSingleInstanceLock()) app.quit();

// ------------------------------------------------------------------ settings
const FILE = () => path.join(app.getPath('userData'), 'settings.json');
const set = { startup: true, keep: true, hideNames: false, lock: false, pin: null, told: false, bounds: null, max: false };
try {
  Object.assign(set, JSON.parse(fs.readFileSync(FILE(), 'utf8')));
} catch {}
const save = () => {
  try {
    fs.writeFileSync(FILE(), JSON.stringify(set));
  } catch {}
};
const shown = () => ({ startup: set.startup, keep: set.keep, hideNames: set.hideNames, lock: set.lock && !!set.pin, version: app.getVersion() });
const atStart = () => app.isPackaged && app.setLoginItemSettings({ openAtLogin: set.startup, args: ['--hidden'] });

// ------------------------------------------------------------------ the window
let win = null, tray = null, quitting = false, inCall = false, locked = false, unread = 0, ready = null;
const toPage = (what, x) => win && !win.isDestroyed() && win.webContents.send(what, x);

/** The page can't know by itself whether it is really in front: hidden, or behind the lock. */
const tellFront = () => win && toPage('front', win.isVisible() && !win.isMinimized() && win.isFocused() && !locked);

function open() {
  if (!win) return create(true);
  if (win.isMinimized()) win.restore();
  win.show();
  win.focus();
}
function create(show) {
  const b = set.bounds, on = b && screen.getAllDisplays().some((d) => b.x < d.workArea.x + d.workArea.width - 80 && b.x + b.width > d.workArea.x + 80 && b.y >= d.workArea.y - 10 && b.y < d.workArea.y + d.workArea.height - 60);
  win = new BrowserWindow({
    width: 1200, height: 780, ...(on ? b : {}), minWidth: 760, minHeight: 540, show: false, icon: ICON, title: 'BAATLY', backgroundColor: '#FBF6EF', autoHideMenuBar: true,
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, sandbox: true, nodeIntegration: false, backgroundThrottling: false, autoplayPolicy: 'no-user-gesture-required', spellcheck: true },
  });
  win.on('page-title-updated', (e) => e.preventDefault());
  if (set.max) win.maximize();
  if (show) win.once('ready-to-show', () => win.show());
  const place = () => {
    if (win.isMinimized() || !win.isVisible()) return;
    set.max = win.isMaximized();
    if (!set.max) set.bounds = win.getBounds();
  };
  for (const e of ['resized', 'moved', 'maximize', 'unmaximize']) win.on(e, () => (place(), save()));
  for (const e of ['focus', 'blur', 'show', 'hide', 'minimize', 'restore']) win.on(e, tellFront);
  win.webContents.on('did-finish-load', tellFront);
  win.on('close', (e) => {
    if (quitting || !set.keep) return;
    e.preventDefault();
    win.hide();
    if (!set.told) {
      set.told = true;
      save();
      card({ id: 'told', title: 'BAATLY keeps running here', body: 'Messages and calls still reach you. Right-click the icon by the clock to quit.', quiet: true });
    }
  });
  win.on('closed', () => {
    win = null;
    if (!quitting) app.quit();
  });
  win.webContents.on('did-fail-load', (_, code, __, url, main) => {
    if (!main || code === -3) return;
    win.loadFile(page('offline.html'));
    setTimeout(load, 6000);
  });
  win.webContents.on('render-process-gone', () => setTimeout(load, 1000));
  load();
}
const load = () => win && !win.isDestroyed() && win.loadURL(SITE).catch(() => {});

// Only our own page runs in here. Everything else opens in the browser.
app.on('web-contents-created', (_, wc) => {
  wc.on('will-navigate', (e, url) => {
    if (ours(url) || url.startsWith('file:')) return;
    e.preventDefault();
    outside(url);
  });
  wc.on('will-attach-webview', (e) => e.preventDefault());
  wc.setWindowOpenHandler(({ url, frameName }) => {
    if (frameName === 'baatly-call' && wc === win?.webContents) return { action: 'allow', overrideBrowserWindowOptions: callLook() };
    outside(url);
    return { action: 'deny' };
  });
  wc.on('did-create-window', (w) => callWindow(w));
  wc.on('context-menu', (_, p) => {
    const t = [];
    for (const s of p.dictionarySuggestions.slice(0, 4)) t.push({ label: s, click: () => wc.replaceMisspelling(s) });
    if (t.length) t.push({ type: 'separator' });
    if (p.isEditable) t.push({ role: 'cut', enabled: p.editFlags.canCut }, { role: 'copy', enabled: p.editFlags.canCopy }, { role: 'paste' }, { role: 'selectAll' });
    else if (p.selectionText.trim()) t.push({ role: 'copy' });
    if (t.length) Menu.buildFromTemplate(t).popup();
  });
  wc.on('before-input-event', (e, k) => {
    if (k.type !== 'keyDown') return;
    const key = k.key.toLowerCase();
    if ((k.control && key === 'r') || key === 'f5') e.preventDefault(), inCall || locked || load();
    else if (k.control && (key === '+' || key === '=')) e.preventDefault(), wc.setZoomLevel(Math.min(4, wc.getZoomLevel() + 0.5));
    else if (k.control && key === '-') e.preventDefault(), wc.setZoomLevel(Math.max(-3, wc.getZoomLevel() - 0.5));
    else if (k.control && key === '0') e.preventDefault(), wc.setZoomLevel(0);
  });
});
const outside = (url) => /^(https?|mailto|tel):/i.test(url) && shell.openExternal(url).catch(() => {});

// ------------------------------------------------------------------ the call window
/** Small, by the clock, above everything else. The page draws in it. */
function callLook() {
  const a = screen.getDisplayNearestPoint(screen.getCursorScreenPoint()).workArea, width = 400, height = 190;
  return { width, height, x: a.x + a.width - width - 18, y: a.y + a.height - height - 18, minWidth: 320, minHeight: 150, frame: false, alwaysOnTop: true, skipTaskbar: false, maximizable: false, fullscreenable: false, show: false, title: 'BAATLY call', icon: ICON, backgroundColor: '#1C1613', autoHideMenuBar: true };
}
let callWc = null;
function callWindow(w) {
  callWc = w.webContents;
  w.on('closed', () => (callWc = null));
  w.setAlwaysOnTop(true, 'screen-saver');
  w.setMenu(null);
  // Doesn't take the keyboard away from what you are typing.
  setTimeout(() => !w.isDestroyed() && w.showInactive(), 120);
}
ipcMain.on('call-size', (e, h) => {
  if (e.sender !== win?.webContents) return;
  const w = BrowserWindow.getAllWindows().find((x) => x.getTitle() === 'BAATLY call' && x !== win);
  if (!w) return;
  const height = Math.max(150, Math.min(700, Number(h) || 190)), b = w.getBounds();
  w.setBounds({ ...b, y: Math.max(0, b.y + b.height - height), height });
});

// ------------------------------------------------------------------ alerts of messages
let cards = null, waiting = [];
/** Our own, because those of Windows can't be answered in. */
function card(x) {
  if (!cards) {
    cards = new BrowserWindow({ width: 420, height: 10, show: false, frame: false, transparent: true, resizable: false, alwaysOnTop: true, skipTaskbar: true, hasShadow: false, fullscreenable: false, webPreferences: { preload: path.join(__dirname, 'card.js'), contextIsolation: true, sandbox: true, backgroundThrottling: false, autoplayPolicy: 'no-user-gesture-required' } });
    cards.setAlwaysOnTop(true, 'screen-saver');
    cards.loadFile(page('cards.html'));
    cards.webContents.once('did-finish-load', () => (waiting.forEach((c) => cards.webContents.send('card', c)), (waiting = null)));
    cards.on('closed', () => ((cards = null), (waiting = [])));
  }
  waiting ? waiting.push(x) : cards.webContents.send('card', x);
}
ipcMain.on('cards-size', (e, h) => {
  if (e.sender !== cards?.webContents) return;
  if (!h) return cards.hide();
  const a = screen.getPrimaryDisplay().workArea, height = Math.min(a.height, Math.round(h));
  cards.setBounds({ x: a.x + a.width - 420, y: a.y + a.height - height, width: 420, height });
  if (!cards.isVisible()) cards.showInactive();
});
ipcMain.on('card-do', (e, x) => {
  if (e.sender !== cards?.webContents) return;
  if (x.do === 'reply') return toPage('reply', { chat: x.chat, text: String(x.text ?? '').slice(0, 5000) });
  if (x.id === 'told') return;
  open();
  if (x.chat) toPage('open', { chat: x.chat });
});

// ------------------------------------------------------------------ what the page may ask for
const mine = (e) => e.sender === win?.webContents && ours(e.senderFrame?.url ?? '');
ipcMain.handle('settings', (e) => (mine(e) ? shown() : null));
ipcMain.handle('set', (e, k, v) => {
  if (!mine(e)) return null;
  if (['startup', 'keep', 'hideNames'].includes(k)) set[k] = v === true;
  if (k === 'startup') atStart();
  if (k === 'lock') {
    // `v`: a new PIN, or nothing to switch it off.
    if (typeof v === 'string' && /^\d{4,8}$/.test(v)) {
      const salt = randomBytes(16);
      Object.assign(set, { lock: true, pin: `${salt.toString('hex')}:${scryptSync(v, salt, 32).toString('hex')}` });
    } else Object.assign(set, { lock: false, pin: null });
  }
  save();
  return shown();
});
ipcMain.on('alert', (e, x) => {
  if (!mine(e) || !x) return;
  const no = set.hideNames || locked;
  card({ id: String(x.id), chat: no && locked ? null : x.chat, title: no ? 'BAATLY' : String(x.title).slice(0, 80), body: no ? 'New message' : String(x.body).slice(0, 300), pic: no ? null : x.pic, initials: no ? null : x.initials, color: x.color, reply: x.reply && !locked });
});
ipcMain.on('seen', (e, chat) => mine(e) && cards && !waiting && cards.webContents.send('seen', chat));
ipcMain.on('badge', (e, n, png) => {
  if (!mine(e)) return;
  unread = Number(n) || 0;
  tray?.setToolTip(unread ? `BAATLY, ${unread} unread` : 'BAATLY');
  try {
    win.setOverlayIcon(unread && typeof png === 'string' ? nativeImage.createFromDataURL(png) : null, unread ? `${unread} unread chats` : '');
  } catch {}
});
ipcMain.on('in-call', (e, on) => mine(e) && ((inCall = on === true), !inCall && update()));
ipcMain.on('show', (e) => mine(e) && open());

// ------------------------------------------------------------------ showing the screen
let picking = null;
async function pick(cb) {
  const list = await desktopCapturer.getSources({ types: ['screen', 'window'], thumbnailSize: { width: 320, height: 200 }, fetchWindowIcons: false });
  const w = new BrowserWindow({ width: 760, height: 560, parent: win.isVisible() ? win : undefined, modal: win.isVisible(), minimizable: false, maximizable: false, title: 'Share screen', icon: ICON, backgroundColor: '#FBF6EF', autoHideMenuBar: true, webPreferences: { preload: path.join(__dirname, 'card.js'), contextIsolation: true, sandbox: true } });
  w.setMenu(null);
  let said = null;
  picking = { w, take: (id) => ((said = list.find((s) => s.id === id) ?? null), w.close()) };
  w.on('closed', () => ((picking = null), said ? cb({ video: said }) : cb()));
  w.webContents.once('did-finish-load', () => w.webContents.send('sources', list.filter((s) => s.name !== 'BAATLY call' && s.name !== 'Share screen').map((s) => ({ id: s.id, name: s.id.startsWith('screen') ? s.name.replace('Entire screen', 'Whole screen') : s.name, pic: s.thumbnail.isEmpty() ? null : s.thumbnail.toDataURL(), screen: s.id.startsWith('screen') }))));
  w.loadFile(page('pick.html'));
}
ipcMain.on('source', (e, id) => picking && e.sender === picking.w.webContents && picking.take(id));

// ------------------------------------------------------------------ the lock
let lockWin = null;
function lock() {
  if (locked || !set.lock || !set.pin || inCall || !win) return;
  locked = true;
  tellFront();
  const { WebContentsView } = require('electron');
  lockWin = new WebContentsView({ webPreferences: { preload: path.join(__dirname, 'card.js'), contextIsolation: true, sandbox: true } });
  win.contentView.addChildView(lockWin);
  const fit = () => {
    const { width, height } = win.getContentBounds();
    lockWin?.setBounds({ x: 0, y: 0, width, height });
  };
  fit();
  win.on('resize', fit);
  lockWin.off = () => win?.off('resize', fit);
  lockWin.webContents.loadFile(page('lock.html'));
  lockWin.webContents.once('did-finish-load', () => locked && win.isFocused() && lockWin.webContents.focus());
}
function unlock() {
  locked = false;
  tellFront();
  lockWin?.off();
  if (win && lockWin) win.contentView.removeChildView(lockWin);
  lockWin?.webContents.close();
  lockWin = null;
  win?.webContents.focus();
}
let wrong = 0, notBefore = 0;
ipcMain.handle('pin', (e, pin) => {
  if (e.sender !== lockWin?.webContents) return null;
  if (Date.now() < notBefore) return { wait: Math.ceil((notBefore - Date.now()) / 1000) };
  const [salt, hash] = set.pin.split(':').map((x) => Buffer.from(x, 'hex'));
  if (timingSafeEqual(scryptSync(String(pin), salt, 32), hash)) return (wrong = 0), setTimeout(unlock, 0), { ok: true };
  if (++wrong % 5 === 0) notBefore = Date.now() + 30_000 * (wrong / 5);
  return { ok: false, ...(Date.now() < notBefore ? { wait: Math.ceil((notBefore - Date.now()) / 1000) } : {}) };
});
/** Forgotten: BAATLY is logged out here, and linked again with the phone. */
ipcMain.on('forgot', async (e) => {
  if (e.sender !== lockWin?.webContents) return;
  Object.assign(set, { lock: false, pin: null });
  save();
  await win.webContents.executeJavaScript("fetch('/v1/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).then(()=>1,()=>1)").catch(() => {});
  await session.defaultSession.clearStorageData();
  unlock();
  load();
});

// ------------------------------------------------------------------ updates
function update(first) {
  if (!app.isPackaged) return;
  const { autoUpdater } = require('electron-updater');
  if (first) {
    autoUpdater.autoInstallOnAppQuit = true;
    autoUpdater.on('update-downloaded', () => ((ready = autoUpdater), menu()));
    autoUpdater.on('error', () => {});
    const look = () => autoUpdater.checkForUpdates().catch(() => {});
    setTimeout(look, 20_000);
    setInterval(look, 4 * 3600_000);
  }
}
function restart(quiet) {
  quitting = true;
  if (quiet) fs.writeFileSync(path.join(app.getPath('userData'), 'quiet'), '');
  ready.quitAndInstall(true, true);
}
let since = Date.now();
setInterval(() => {
  const idle = powerMonitor.getSystemIdleTime();
  if (idle >= 300) lock();
  // Nobody is here: a good moment for a new version, of the app or of the page in it.
  if (inCall || idle < 900 || win?.isFocused() || win?.isVisible()) return;
  if (ready) restart(true);
  else if (Date.now() - since > 24 * 3600_000 && !locked) (since = Date.now()), load();
}, 20_000).unref?.();

// ------------------------------------------------------------------ by the clock
function menu() {
  tray?.setContextMenu(Menu.buildFromTemplate([
    { label: 'Open BAATLY', click: open },
    ...(set.lock && set.pin ? [{ label: 'Lock now', click: () => (open(), lock()) }] : []),
    ...(ready ? [{ label: 'Restart to update', click: () => restart(false) }] : []),
    { type: 'separator' },
    { label: 'Quit BAATLY', click: () => ((quitting = true), app.quit()) },
  ]));
}

app.on('second-instance', open);
app.on('before-quit', () => (quitting = true));
app.on('window-all-closed', () => app.quit());
app.whenReady().then(() => {
  Menu.setApplicationMenu(null);
  const s = session.defaultSession;
  s.setUserAgent(`${s.getUserAgent().replace(/ (Electron|baatly-desktop|BAATLY)\/[\d.]+/g, '')} BAATLY-Desktop/${app.getVersion()}`);
  const MAY = new Set(['media', 'notifications', 'display-capture', 'fullscreen', 'clipboard-sanitized-write', 'clipboard-read']);
  // The call window has no address of its own; nothing but our page can open it.
  const from = (url, wc) => ours(url || wc?.getURL() || '') || (!!callWc && wc === callWc);
  s.setPermissionRequestHandler((wc, what, cb, d) => cb(MAY.has(what) && from(d.requestingUrl, wc)));
  s.setPermissionCheckHandler((wc, what, origin) => MAY.has(what) && from(origin, wc));
  s.setDisplayMediaRequestHandler((r, cb) => (ours(r.securityOrigin) ? pick(cb).catch(() => cb()) : cb()));

  let quiet = process.argv.includes('--hidden');
  try {
    fs.unlinkSync(path.join(app.getPath('userData'), 'quiet'));
    quiet = true;
  } catch {}
  create(!quiet);
  tray = new Tray(nativeImage.createFromPath(ICON).resize({ width: 16, height: 16, quality: 'best' }));
  tray.setToolTip('BAATLY');
  tray.on('click', open);
  menu();
  atStart();
  update(true);
  powerMonitor.on('lock-screen', lock);
  if (set.lock && set.pin) lock();
});
