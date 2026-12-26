// Is the live server healthy? Run after every deploy; a failure rolls the deploy back.
const base = process.argv[2] ?? 'https://baatly-api.pitaragames.workers.dev';
const want = process.argv[3] ?? '';
const get = (p, h = {}) => fetch(base + p, { headers: h, signal: AbortSignal.timeout(15_000) });

async function check() {
  const r = await get('/', { 'accept-encoding': 'br' });
  const h = await r.json();
  if (!r.ok || !h.ok) throw new Error(`health said ${r.status}`); // reads the database too
  if (!r.headers.get('x-request-id')) throw new Error('the old version still answers');
  const me = await get('/v1/me');
  if (me.status !== 401) throw new Error(`/v1/me without login said ${me.status}, not 401`);
  const page = await get('/u/abcdefgh');
  if (page.status !== 200 || !page.headers.get('content-security-policy')) throw new Error('links page is broken');
  return { h, br: r.headers.get('content-encoding') };
}

let last;
for (let i = 0; i < 8; i++) {
  try {
    const { h, br } = await check();
    if (want && h.version && h.version !== want && i < 7) throw new Error(`version ${h.version} answers, waiting for ${want}`);
    const times = [];
    for (let k = 0; k < 20; k++) {
      const t = performance.now();
      await (await get('/')).text();
      times.push(performance.now() - t);
    }
    times.sort((a, b) => a - b);
    console.log(`Healthy. login codes: ${h.otp}, push: ${h.push}, files: ${h.media}, maps: ${h.maps}`);
    console.log(`::notice::Live server healthy · p95 from GitHub ${Math.round(times[18])} ms · compression: ${br ?? 'none (answer too small)'} · login codes: ${h.otp} · maps: ${h.maps}`);
    if (h.otp === 'demo') console.log('::warning::Login codes are in TEST mode: anyone can log in as any number with 123456.');
    process.exit(0);
  } catch (e) {
    last = e;
    console.log(`Try ${i + 1}: ${e.message}`);
    await new Promise((r) => setTimeout(r, 5000));
  }
}
console.log(`::error::Live server is not healthy: ${last.message}`);
process.exit(1);
