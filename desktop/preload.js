const { contextBridge, ipcRenderer } = require('electron');
const hear = (what) => (f) => void ipcRenderer.on(what, (_, x) => f(x));
// What BAATLY's page can use in the desktop app, and nothing more.
contextBridge.exposeInMainWorld('baatly', {
  settings: () => ipcRenderer.invoke('settings'),
  set: (k, v) => ipcRenderer.invoke('set', k, v),
  alert: (x) => ipcRenderer.send('alert', x),
  seen: (chat) => ipcRenderer.send('seen', chat),
  badge: (n, png) => ipcRenderer.send('badge', n, png),
  inCall: (on) => ipcRenderer.send('in-call', on),
  callSize: (h) => ipcRenderer.send('call-size', h),
  show: () => ipcRenderer.send('show'),
  onFront: hear('front'),
  onOpen: hear('open'),
  onReply: hear('reply'),
});
