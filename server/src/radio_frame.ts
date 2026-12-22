// Versioned direction byte, seconds, peer, message id, optional E2E box, HMAC.
export const MAX = 220;
const encode = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g,'-').replace(/\//g,'_').replace(/=+$/, '');
function decode(s: string, length?: number) {
  if (typeof s !== 'string' || !/^[\w-]+$/.test(s) || s.length > 400) throw Error('invalid base64url');
  const bytes = Uint8Array.from(atob(s.replace(/-/g,'+').replace(/_/g,'/')), c => c.charCodeAt(0));
  if ((length !== undefined && bytes.length !== length) || encode(bytes) !== s) throw Error('invalid length');
  return bytes;
}
function key(secret: string) {
  return crypto.subtle.importKey('raw',decode(secret,32),{name:'HMAC',hash:'SHA-256'},false,['sign','verify']);
}
export async function down(secret: string, peer: string, id: string, body?: string) {
  const seconds = Math.floor(Date.now()/1000);
  const box = body ? JSON.parse(body) : null;
  if (body !== undefined && box?.v !== 1) throw Error('invalid body');
  const frame = Uint8Array.of(box ? 0x11 : 0x14, seconds>>>24, seconds>>>16, seconds>>>8, seconds,
    ...decode(peer,16), ...decode(id,12),
    ...(box ? [...decode(box.e,32),...decode(box.n,12),...decode(box.m,16),...decode(box.c)] : []));
  if (frame.length + 32 > MAX) return null;
  const tag = await crypto.subtle.sign('HMAC',await key(secret),frame);
  return encode(Uint8Array.of(...frame,...new Uint8Array(tag)));
}
export async function up(secret: string, wire: string) {
  const bytes = decode(wire);
  if (bytes.length > MAX || !(bytes[0] === 0x12 && bytes.length > 125 ||
      (bytes[0] === 0x13 || bytes[0] === 0x15) && bytes.length === 65)) throw Error('wrong frame');
  const data = bytes.slice(0,-32);
  if (!await crypto.subtle.verify('HMAC',await key(secret),bytes.slice(-32),data)) throw Error('bad tag');
  if (Math.abs(Date.now()/1000-new DataView(data.buffer).getUint32(1)) > 600) throw Error('expired');
  return {hello: data[0] === 0x15, timestamp:new DataView(data.buffer).getUint32(1)*1000, peer: encode(data.slice(5,21)), id: encode(data.slice(21,33)),
    body: data[0] !== 0x12 ? null : JSON.stringify({v:1,e:encode(data.slice(33,65)),
      n:encode(data.slice(65,77)),m:encode(data.slice(77,93)),c:encode(data.slice(93))})};
}
