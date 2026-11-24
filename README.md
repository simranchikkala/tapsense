# TapSense

A spending tracker paired with a smart Bluetooth wallet that notices when you pay and buzzes when you're close to your budget.

TapSense is a Flutter + Supabase app. You can log transactions by scanning an SGQR code, entering them by hand, or speaking them. The companion wallet (ESP32-S3, 3D-printed case) sends events to the app over BLE when a card leaves the slot or a payment terminal is nearby. It also records voice notes on its own, so you can log a spend with the phone in your bag and sync it later.

## Features

- **Several ways to log:** SGQR scan, manual entry, voice (Gemini parses the amount, merchant and category), and wallet events
- **Budget buzz:** after each log the wallet vibrates once for normal, twice when you're near your limit, and long when you're over
- **Wallet voice notes:** hold the wallet button and say the spend. The note is stored on the wallet, synced over BLE with a CRC check, and queued in the app for you to review
- **QR payment detection:** a "scan pose" from the wallet, together with a payment app opening, creates a draft log
- **Shared expenses:** mark a transaction as "you owe" or "they owe"
- **Goals and insights,** with light and dark themes
- Android and iOS

## Repository layout

lib/
  app/        theme, router (go_router)
  models/     Transaction, Category
  screens/    home, transactions, confirm_log, scanner, goals, insights,
              wallet_events, pairing, voice_review, qr_detection, settings
  services/   transaction, budget, bluetooth (BLE wallet), ai (Gemini),
              wallet_voice_sync, payment_detector, local_notifications
  config/     env.dart (reads env.json)

## Getting started

1. Install Flutter (stable) and set up a Supabase project.
2. Create `env.json` in the project root. It is git-ignored, so keys stay out of the repo:
   { "SUPABASE_URL": "...", "SUPABASE_ANON_KEY": "...", "GEMINI_API_KEY": "..." }
3. Run:
   flutter pub get
   flutter run --dart-define-from-file=env.json

Voice parsing needs a Gemini key from Google AI Studio. Without one, voice logs still turn into drafts that you complete by hand.

## The wallet

| Part | Choice |
|---|---|
| MCU | Seeed XIAO ESP32-S3 (BLE, 8 MB flash, USB-C charging) |
| Mic | I2S MEMS (INMP441 / ICS-43434) |
| Haptics | 10 mm coin ERM motor driven by a MOSFET |
| Sensors | card-slot switch, push-to-talk button, passive 13.56 MHz terminal-detect coil |
| Case | 64 × 95 × 8 mm, PETG, three flat-printed parts with a snap-fit lid and MagSafe ring groove |

### BLE contract

Service UUID: `12345678-1234-1234-1234-123456789abc`

| Characteristic | Direction | Data |
|---|---|---|
| `…789ab1` Events | notify | `0x01` card removed, `0x02` terminal detected, `0x03`/`0x04` button down/up, `0x05` scan pose |
| `…789ab2` Commands | write | `[0x01, pattern]` buzz, `[0x02, epoch]` time sync, `[0x03]` request note, `[0x04, id]` delete note |
| `…789ab3` Status | read/notify | byte 0 = battery %, byte 1 = notes waiting |
| `…789ab4` Audio | notify | voice-note packets (header / data / end + CRC-32), WAV 16 kHz mono |

The full build plan, pin map, firmware protocol and CAD notes are in `docs/`.

## Status

Prototype. The app runs on Android & iOS and the wallet hardware are being tested.

## Safety note

Take the wallet off the phone before wireless (Qi/MagSafe) charging. The charger's field can damage cards and heat the battery.