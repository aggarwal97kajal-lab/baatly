# BAATLY Web preview

Use a staging Worker and D1 database with the web migration applied. Install this branch's Flutter build on both phones with API_BASE pointing to that Worker. Visit its HTTPS /web page in a browser that supports Web Crypto X25519. On the phone choose Chats → ⋮ → BAATLY Web, select direct chats and scan the code. Check the address and approve only your own screen.

The phone can now be closed or powered off. Keep the tab open. Refreshing or closing it discards its in-memory key. Disconnect in the browser or from BAATLY Web on the phone. One browser per account, two-minute QR, eight-hour maximum link. Phone session deletion cascades to its link and queued browser copies. The browser checks for changes every three seconds while active. Network loss can delay revocation on the screen.

## Scope and verification

- A browser creates its own X25519 key pair. The QR contains its public key, a hash of the session token and the QR deadline. Approval encrypts recent history to the browser and creates per-contact grants using the phone identity. The browser cannot use the normal phone API or acknowledge the phone inbox.
- Up to 20 selected chats, 30 recent plain texts each, subject to an overall size limit. Notes, locked, archived, blocked, disappearing and vanish chats are excluded during selection. Later edits, deletions and changes to chat locks do not retract browser copies. Revoke before changing privacy settings.
- Test with two updated users. Confirm that incoming mobile text appears in the browser with its paired phone powered off. Send a reply and reopen the phone to check its sent copy. Confirm a second unselected chat stays excluded. Revoke from the phone and check that the tab clears. Test session deletion and expiry.
- Browser copies of mobile sends are best effort. Missed copies have no backfill until relinking. Web sends target the other phone and sync to the sender phone. Direct web-to-web delivery, media, groups, calls, edit/delete sync and receipt updates are outside this preview. Older builds cannot read browser messages.
- Run server typecheck and tests, Flutter analysis and a real two-device staging test before release. Review the device-grant protocol, revocation and privacy behavior before production. The existing main workflows deploy production resources, so keep staging separate.
