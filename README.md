# Ego Wallet for iPhone

Ego Wallet for iPhone holds EGOC, shows live Ego storage capacity, has Messenger with Ego AI and your Ego Desktop's contacts, and browses the P2P market. Keys never leave the phone. Every transaction is signed and every message is encrypted on the device.

## What's here

| Path | What it is |
| --- | --- |
| `EgoKit/` | Swift package with keys, addresses, the 24-word phrase, transaction signing, Messenger encryption, gateway discovery and market models. It is byte-compatible with Ego Desktop and the browser extension. |
| `EgoWallet/` | The SwiftUI app, with five tabs: Wallet, Storage, Messenger, Market and Settings. |
| `project.yml` | XcodeGen spec that generates the Xcode project. |

## Build on a Mac

1. Install Xcode 15.3 or newer (iOS 17 SDK), then XcodeGen: `brew install xcodegen`.
2. `xcodegen generate` in this folder
3. `open EgoWallet.xcodeproj`, choose your team under Signing & Capabilities, and run it on a device or simulator.
4. Or run `./run.sh` to build and launch it in the iPhone 16 Pro simulator (`./run.sh "iPhone 16"` picks another).
5. `cd EgoKit && swift test` runs the shared tests. All 74 pass.

The wallet keeps its seed in the Keychain behind Face ID or the passcode. The iPhone needs a passcode set.

## Getting phones online

Phones talk to the network through Ego Desktop computers that choose to serve them:

1. In Ego Desktop, open Settings and turn on **Serve phones**.
2. Forward TCP port 47398 on the router to that computer. The settings card shows when a phone or another gateway has reached it from the internet.

A phone on the same Wi-Fi as a serving desktop doesn't need any of this. The desktop advertises itself over Bonjour (`_ego-gateway._tcp`, with its certificate fingerprint in the TXT record), and the phone tries gateways it finds there before any on the internet. This also covers routers that won't loop their own public address back to the home network.
