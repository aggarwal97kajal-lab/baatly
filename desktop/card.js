const { contextBridge, ipcRenderer } = require('electron');
const hear = (what) => (f) => void ipcRenderer.on(what, (_, x) => f(x));
// For the small pages of the app itself: alerts, choosing a screen, the lock.
contextBridge.exposeInMainWorld('own', {
  onCard: hear('card'), onSeen: hear('seen'), onSources: hear('sources'),
  size: (h) => ipcRenderer.send('cards-size', h),
  act: (x) => ipcRenderer.send('card-do', x),
  source: (id) => ipcRenderer.send('source', id),
  pin: (p) => ipcRenderer.invoke('pin', p),
  forgot: () => ipcRenderer.send('forgot'),
});
