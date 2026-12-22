> For phone-only Community Relay, use [the Android guide](../COMMUNITY_RELAY.md). The hardware below is optional and belongs to the separate radio pilot.

# Baatly automatic offline texts · Android pilot

This branch adds Android internet detection and a text-only outbox. The optional radio path is off until a private gateway and each receiving phone have been provisioned. No SMS, public MQTT broker or third-party phone relay is used.

## What works where

* Android checks the default network's validated internet capability every three seconds while Baatly runs. A Worker outage alone leaves online mode selected. With no internet, the composer disables attachments, voice, GIFs and call initiation. Without a radio or Community Relay, pending texts stay on the device until normal sync.
* For an online sender, only the recipient needs a paired radio. The online app uses its usual encrypted inbox. After 12 seconds without inbox acknowledgement, a gateway can pull eligible ciphertext for a recently active offline radio. A signed application receipt follows a successful local save. A radio write by itself does not advance the ticks.
* For an offline sender, the phone uses Bluetooth to pass encrypted text to a Meshtastic device. A gateway forwards the packet to the Worker, which stores it and notifies a live socket. Background push for this path is not included. The normal inbox remains available on reconnect.
* Keep Baatly open for the pilot. An offline phone must be in radio range of the configured gateway or its mesh. This version supports one gateway per Worker configuration. Two offline phones need coverage there. There is no worldwide radio coverage bundled with the app.

## Configure an isolated pilot

1. Use two updated Android phones and an isolated Worker with the existing Baatly schema and real authentication. Disable demo OTP before testing real accounts. Apply the server migrations including `20261222_radio.sql` to that Worker’s D1 database. The repository's checked-in D1 identifier is a placeholder. Use the staging database binding. Deploy the Worker code to staging.
2. Prepare at least two Meshtastic radios, one for the gateway and one for each offline phone. Use compatible firmware, a permitted regional preset, suitable airtime settings and a dedicated private primary channel on index 0. Disable public MQTT forwarding. The bridge uses PRIVATE_APP port 256 and direct node addressing. Identify each radio by its eight lowercase hexadecimal digits without the leading exclamation mark.
3. Build the app with the repo's normal Android generation steps and API_BASE pointing to staging. Sign in on both phones and exchange messages online to cache identity keys. For hardware testing only, add `--dart-define=BAATLY_RADIO=true` and open **⋮ → Manage radio** to find the account ID. Confirm ownership with the operator before assigning a node.
4. Set the staging Worker's **RADIO_CONFIG** secret to JSON of this form. Use a fresh random token of at least 32 bytes. Keep all secrets out of source control and logs.

```json
{"token":"REPLACE_WITH_A_PRIVATE_RANDOM_TOKEN","gateway":"12345678","nodes":{"ACCOUNT_ID":"90abcdef"}}
```

5. Connect the gateway radio to an internet-connected host over USB. Use Python 3.11+ in a virtual environment. Install `python -m pip install -r gateway/requirements.txt`. Set the following environment variables through your service manager and run `python gateway/bridge.py`.

| Variable | Value |
| --- | --- |
| BAATLY_API | Staging HTTPS Worker origin |
| BAATLY_GATEWAY_TOKEN | Same secret token as the Worker |
| BAATLY_SERIAL | USB serial device path |
| BAATLY_NODES | Comma-separated phone radio IDs, without spaces |
| POLL_SECONDS | Default 30 seconds between successive round-robin polls |

6. Pair the phone radio in Android Bluetooth settings. Disconnect other Meshtastic clients. Choose the registered radio from **⋮ → Manage radio** on the hardware test build. Community Relay takes priority if both are configured. The link secret is stored in Android secure storage. Use **Unlink radio** while online to revoke it. Remove operator mappings for retired devices.

## Acceptance tests

Run `node --test server/radio-check.mjs` with Node 24 and `flutter test test/radio_frame_test.dart` with Flutter. Check the following on hardware before any production merge.

1. Turn off internet on the recipient only, keeping Bluetooth enabled. Verify the offline banner, missing attachment controls and radio connection. Send “Hello” from the online phone. Allow time for the gateway poll. Confirm the recipient sees one message and the sender receives a delivery tick only after the recipient stores it.
2. Reply from the offline phone. Repeat with both phones offline under the same gateway. Disconnect the gateway, verify the clock stays pending, reconnect internet and check for duplicates. Test blocked contacts, wrong devices, denied Bluetooth permission and expired sessions.
3. Verify an internet-connected phone with only the API unavailable stays in online mode. Test long Hindi text, emoji, media forwarding, calls and app restart. Check the regional airtime budget before continuous use.

## Limits

The 220-byte frame includes 125 bytes of routing, authentication and encryption overhead. At most 95 bytes remain for JSON including message ID and timestamp, typically around 40 bytes of actual text. Unicode may use several bytes per character. Long texts, rich messages, disappearing messages and groups wait for normal delivery. The radio retry window is one hour. Phone and gateway clocks must be accurate. The gateway sees routing metadata. A two-minute heartbeat opens a three-minute downlink window, which may briefly outlast reconnection. The phone disconnects BLE on reconnect. Delivery can be delayed or unavailable if Android suspends Baatly. No physical hardware certification or production rollout is implied.
