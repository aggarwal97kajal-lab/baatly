# Community Relay for Android

A phone without internet can use a nearby consenting Baatly phone that has internet. Each offline endpoint needs a volunteer in range. People in different countries can exchange messages through the Baatly server when those connections are available. This path uses no SMS, Meshtastic hardware, public MQTT broker or USB gateway. The helper uses its own data and battery. The earlier radio pilot is separate.

## Set up

1. Install the updated Android build on each phone. Use Google Play services and a matching Baatly backend. Sign in online and first exchange ordinary messages with the intended contact so both phones have cached identity keys.
2. In a personal chat open **⋮ → Community Relay**. Turn on **Use a relay when offline**, grant Nearby permissions and tap **Save** while online. Older Android versions may request location for discovery. Repeat setup after signing into a new session.
3. Volunteers choose **Help others while online** separately. This is off by default. The volunteer can turn it off at any time.
4. Keep Bluetooth, Wi-Fi and Baatly open on the participating phones. An offline phone discovers a volunteer automatically. The volunteer should stay online. A helper need not be in either person's contacts.

## What the status means

- **Looking for a relay** means no phone has connected yet. If discovery fails, check Bluetooth, Nearby permissions, Play services and the volunteer's connection.
- **Relay connected** means a local transport exists. A message with a clock is still waiting. A single tick follows server acceptance. A delivery receipt follows storage by the recipient.
- When Android reports validated internet again the phone stops looking for a helper and resumes normal sync. It offers help only if the user enabled that separate option.

The pilot supports one offline phone at a time per volunteer, in the foreground. Each exchange carries at most one outgoing and one incoming item. Direct texts including emojis are eligible up to 4,096 UTF-8 bytes including the encrypted message's inner JSON fields. The radio pilot's much smaller limit does not apply. Messages older than 24 hours, groups, disappearing messages and rich payloads wait for the usual internet path. Offline mode disables new attachments, GIFs, voice messages and outgoing calls. If no volunteer is available, queued texts remain on the sending phone. The relay does not tunnel arbitrary traffic.

## Deployment and verification

Use staging with real authentication. Apply the Worker D1 migrations, including `server/migrations/20261223_community.sql`, before deploying the matching Worker. Use the actual staging D1 binding, not the placeholder in the repository. No RADIO_CONFIG is needed. Build with the normal Android setup in the APK workflow, pointing API_BASE at staging.

The phone obtains a per-session relay secret via the authenticated link endpoint. It stores it in secure storage. The volunteer forwards only bounded encrypted requests and replies to the Baatly exchange endpoint. The Worker verifies the request, Nearby channel binding, age and replay ID and checks the user session. Chat text remains encrypted with the existing Baatly peer keys. The volunteer can observe a persistent pseudonymous handle, timing and size. The server can associate participants. Review consent, usage limits, D1 write volume and Android power consumption before rollout.

Run `node --test server/radio-check.mjs` with Node 24 and `flutter test test/relay_policy_test.dart test/radio_frame_test.dart`. Then test on physical Android phones before release.

1. With three accounts A, B and H, exchange A/B texts online. Enable offline use on B and volunteering on H.
2. Leave A online. Disconnect B from mobile data and any internet-providing Wi-Fi while keeping the radio switches on. Place H near B. Send a unique Hindi text and emoji from A. Check delivery and reply from B.
3. Turn off help on H. Confirm a new B message waits, then restore B's internet. Confirm exactly one copy each way and no media controls during the outage.
4. Repeat with A and B both offline and separate volunteers near them. Test permission denial, app pause, restart, blocked contacts, group text, long text, over-limit messages and switching accounts. Monitor battery and data use.
