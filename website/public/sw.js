// Only for alerts: calls and messages when BAATLY is behind other windows, and what is clicked on them.
addEventListener('install', () => skipWaiting());
addEventListener('activate', (e) => e.waitUntil(clients.claim()));
addEventListener('notificationclick', (e) => {
  const n = e.notification, d = n.data ?? {};
  n.close();
  e.waitUntil(
    (async () => {
      const say = { type: 'call', id: d.id, chat: d.chat, cid: d.cid, do: e.action || (d.id ? 'show' : 'chat') };
      const tabs = await clients.matchAll({ type: 'window', includeUncontrolled: true });
      for (const t of tabs) t.postMessage(say);
      if (e.action === 'decline' && tabs.length) return;
      if (tabs.length) return (tabs.find((t) => t.visibilityState === 'visible') ?? tabs[0]).focus();
      return clients.openWindow('/');
    })(),
  );
});
