# BAATLY Web preview

Use a staging Worker with D1 migrations 9990 and 9991 and the corresponding Flutter build on both phones. An older selected-chat link needs fresh approval. Open the Worker's HTTPS /web page in a trusted, regular browser profile with Web Crypto X25519 and IndexedDB support. Go to Chats → ⋮ → BAATLY Web on the phone, scan the QR and approve. The two-minute QR deadline applies only to pairing.

## Session and chat access

The link has no automatic time limit. A non-exportable browser private key and a device token are saved in IndexedDB. Reloading or closing the tab leaves the link intact. The phone identity stays on the phone. Each browser load authenticates with the Worker before rebuilding the view from encrypted records.

Log out on the web or use Disconnect browser on the phone. Deleting the approving phone session also revokes the link. One browser profile per account is supported. Clearing site data, private browsing, storage eviction or replacing device keys can require pairing again. If the site is offline during logout, revoke on the phone as well.

All eligible personal, archived, group and broadcast conversations sync in batches, with no conversation count cap. Each phone snapshot contains up to 30 recent text messages per conversation within the encrypted payload budget. Group and broadcast views are read-only. Conversations missing a peer key are read-only until a key is available. Locked, blocked, disappearing, vanish-mode and private Notes conversations are excluded. Turning on global screenshot blocking excludes all conversations.

The paired phone can be off during direct texting. Both users need updated clients. New conversations, changes to privacy settings, and group snapshots require the phone to sync. Mobile copies are best effort. Recent snapshots refresh on phone saves. Use Sync chats on the phone to retry. Previously shared copies can survive edits and deletion. Disconnect before changing sensitive settings. Direct browser-to-browser delivery, calls, attachments and complete history are outside this preview.

## Release checks

Run server typecheck, tests and Flutter analysis in a configured environment. Use an isolated staging database. Verify large chat lists, relaunch, offline paired phone, both logout paths, read-only conversations and account switching on actual devices. Review device grants, privacy and data retention before production. The main workflows target production resources.

## Windows branch APK test

1. Use the ARM64 test artifact from the feature branch checks. Extract the ZIP and install baatly-web-test.apk on your test phone. The launcher label is BAATLY Test and the Android package ends in .webtest.
2. Extract the BAATLY-Local-Test-Server ZIP (or the branch source ZIP) on your PC. Install Node.js 24 and Android platform-tools. Put adb on PATH or set ANDROID_HOME. Connect one phone to your own PC, turn on USB debugging and accept the PC on the test device.
3. Run Start-BAATLY-Test.cmd from the extracted folder. It installs server packages on first launch, applies local migrations and connects the phone to the loopback Worker via adb reverse. Accept local database initialization if prompted. Keep the window and USB connection open. The test Worker requires no Cloudflare login.
4. Use fictional data only. For example enter +1 2025550137 and local demo code 123456. Finish setup and open Chats → ⋮ → BAATLY Web. Scan the QR from http://127.0.0.1:8787/web on the PC. This isolated database starts empty. Close the phone app and restart the browser to check the link.
5. Log out, stop the helper with Ctrl+C and turn off USB debugging when finished. Local test data stays in server/.wrangler/state. The test app only reaches a local server. It does not load production chats.
