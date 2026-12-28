/** BAATLY's public pages: about, terms, privacy. Keep them true to what the server really stores. */
const UPDATED = '28 December 2026';

const MARK = '<svg viewBox="0 0 36 64" width="24" height="42" aria-hidden="true"><path fill="#fff" d="M0 30.5V15.25a15.25 15.25 0 1 1 15.25 15.25zM0 64V48.75A15.25 15.25 0 0 1 15.25 33.5h5.5a15.25 15.25 0 0 1 0 30.5z"/></svg>';

const page = (title: string, body: string) => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title>
<style>:root{--bg:#fbf6ef;--text:#2a211c;--muted:#6f6056;--line:#e6dacd;--link:#a8412c;color-scheme:light dark}
@media(prefers-color-scheme:dark){:root{--bg:#120e0c;--text:#f5ede4;--muted:#b3a396;--line:#2e2622;--link:#ee8a70}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:17px/1.6 system-ui,sans-serif}
main{max-width:680px;margin:0 auto;padding:32px 22px 56px}header{display:flex;align-items:center;gap:14px;margin-bottom:36px;font-size:26px;font-weight:700;letter-spacing:-.5px}
.m{width:56px;height:56px;border-radius:17px;background:#c8553d;display:flex;align-items:center;justify-content:center}
h1{font-size:34px;line-height:1.15;letter-spacing:-1px;margin:0 0 8px}h2{font-size:20px;letter-spacing:-.3px;margin:34px 0 6px}p,ul{margin:0 0 12px}ul{padding-left:22px}li{margin:5px 0}
.d{color:var(--muted)}a{color:var(--link)}.b{display:inline-block;margin:14px 0 4px;padding:15px 28px;border-radius:28px;background:#b84a33;color:#fff;text-decoration:none;font-weight:600}
footer{margin-top:44px;padding-top:18px;border-top:1px solid var(--line);display:flex;gap:22px;flex-wrap:wrap}</style></head>
<body><main><header><span class="m">${MARK}</span>BAATLY</header>${body}<footer><a href="/about">About</a><a href="/terms">Terms</a><a href="/privacy">Privacy</a></footer></main></body></html>`;

const ABOUT = `<h1>Say it. Only they hear it.</h1>
<p>BAATLY is a messenger for Android. Messages, calls, photos and stories are end-to-end encrypted, so only you and the people you talk to can open them.</p>
<a class="b" href="/get">Download for Android</a>`;

const TERMS = `<h1>Terms of Service</h1><p class="d">Last updated ${UPDATED}</p>
<p>These terms apply when you use BAATLY. If you don't agree with them, please don't use it.</p>
<h2>Your account</h2><p>You need a phone number that belongs to you. Keep your PIN and your phone safe: what is done with your account counts as done by you. Tell us if someone else got into it.</p>
<h2>Using BAATLY fairly</h2><p>Don't use BAATLY to:</p>
<ul><li>send spam or run scams</li><li>pretend to be someone else</li><li>threaten or harass people</li><li>share illegal content, or anything that sexualises or harms children</li><li>break into BAATLY, overload it, or collect other people's data from it</li></ul>
<p>We can limit or remove accounts that do this.</p>
<h2>What you share</h2><p>It stays yours. You are responsible for it, and for having the right to share it. You let us store and pass it on only as far as needed to deliver it to the people you chose.</p>
<h2>Calls to emergency services</h2><p>BAATLY can't call the police, an ambulance or any other emergency number. Use your phone's normal calling for that.</p>
<h2>The service</h2><p>BAATLY is new and still changing. We work to keep it running, but we can't promise it will always be available or free of mistakes, and features may change or end. Messages live on your phone, so keep a backup of what matters to you. The law where you live may give you rights that these terms don't take away.</p>
<h2>Leaving</h2><p>You can stop at any time and delete your account in You, Account, Delete my account.</p>
<h2>Changes</h2><p>If these terms change, the new version appears here with a new date.</p>
<h2>Contact</h2><p>In BAATLY, open You, Help, Contact us.</p>`;

const PRIVACY = `<h1>Privacy Policy</h1><p class="d">Last updated ${UPDATED}</p>
<p>What BAATLY keeps about you, why, and what you can do about it.</p>
<h2>What we can't read</h2><p>Your messages, calls, photos, voice messages, files, shared locations and stories are end-to-end encrypted. Our server passes them on without being able to open them.</p>
<h2>What we keep</h2>
<ul><li><b>Your phone number</b>, to sign you in and so people who have it can find you.</li>
<li><b>Your profile</b>: name, username, about, photos and, if you add it, your birthday. This includes other versions you set up in Split Identity.</li>
<li><b>Who you are connected to</b>: which of your contacts use BAATLY, your groups and their names, the people you blocked, and who may see your stories.</li>
<li><b>When things happen</b>: when you were last online, who a message goes to and when, who viewed or liked a story, and your calls (with whom, when and how long).</li>
<li><b>Your devices</b>: the phone model you signed in with, sign-in times, and a code that lets us send notifications.</li>
<li><b>Sign-in records</b>: the number and internet (IP) address used when a code is asked for, to stop misuse.</li>
<li><b>Channels</b>: posts there are public and are not end-to-end encrypted.</li>
<li><b>Help requests and reports</b>: what you write to us, and messages someone chooses to send us with a report.</li></ul>
<h2>Your contacts</h2><p>If you allow it, BAATLY sends the phone numbers from your phone book to our server to find who is here. We keep the matches, not the rest of the list.</p>
<h2>BAATLY Web</h2><p>If you link a computer, your phone sends it your key and recent chats, encrypted so that only that browser can open them. We pass this on without being able to read it. We keep the browser's name, when it was linked and when it was last used. We remove the encrypted history as soon as the browser has it, or after 7 days. BAATLY's own stickers are loaded from our website when they are shown there.</p>
<p>A copy of your chats is kept, encrypted, in that browser until you log it out. Locked chats, chats in vanish mode and chats where sharing is stopped stay on your phone. Log a computer out any time in Settings, Linked devices. It is logged out by itself after 30 days without use, or if your phone is away for 14 days.</p>
<h2>How long</h2><p>Encrypted messages wait on our server until they are delivered, then they are removed. Messages nobody collects go after 60 days, call records after 30. Encrypted photos and files stay up to 30 days, so they can still be downloaded. Stories go after 24 hours. Profile and account details stay until you change or delete them.</p>
<h2>Who helps us</h2><p>These companies handle some data so that BAATLY works. We don't sell your data and there are no ads.</p>
<ul><li>Cloudflare: our server and storage</li><li>Google: notifications (who wrote to you, and the message still encrypted), and your backup if you choose Google Drive</li>
<li>StartMessaging or Message Central (SMS companies): your number, to send the sign-in code</li><li>Truecaller: if you choose to sign in with it, it gives us your verified number and name</li>
<li>Ola Maps: the map areas you look at when you use a map</li><li>Klipy: what you type when you search for GIFs</li><li>Resend: help requests you send us by e-mail</li></ul>
<h2>Your choices</h2>
<ul><li>In Privacy you decide who sees your number, last seen, photo, about and stories, and whether people can find you by username.</li>
<li>You, Account, Delete my account removes your account, profile, contacts, stories and scheduled messages from our server. Encrypted files you sent go within 30 days. Messages you already sent stay with the people who received them. Sign-in records, reports and help requests may be kept longer to prevent misuse and meet legal duties.</li>
<li>To see or correct what we have about you, or to complain, contact us.</li></ul>
<h2>Children</h2><p>BAATLY isn't meant for children under 13. Under 18, use it only if a parent or guardian agrees.</p>
<h2>Changes</h2><p>If this policy changes, the new version appears here with a new date.</p>
<h2>Contact</h2><p>In BAATLY, open You, Help, Contact us.</p>`;

const PAGES: Record<string, string> = {
  '/about': page('BAATLY, a private messenger', ABOUT),
  '/terms': page('Terms of Service, BAATLY', TERMS),
  '/privacy': page('Privacy Policy, BAATLY', PRIVACY),
};

export function publicPage(path: string): Response | null {
  const html = PAGES[path];
  return html ? new Response(html, { headers: { 'content-type': 'text/html; charset=utf-8' } }) : null;
}
