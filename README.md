# Synchronichat

[Español](README.es.md)

[![Tests and APK](https://github.com/AleReyes77/synchronichat/actions/workflows/ci.yml/badge.svg)](https://github.com/AleReyes77/synchronichat/actions/workflows/ci.yml)
[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-4fd1a5)](LICENSE)
![Android 10+](https://img.shields.io/badge/Android-10%2B-7db2ff)
![Flutter 3.50](https://img.shields.io/badge/Flutter-3.50-f2b441)

Encrypted messaging that keeps working **with no internet and no cell signal**. Messages hop from phone to phone
over Bluetooth, local Wi-Fi, Wi-Fi Direct or an external LoRa radio, and the app picks the path by itself. There is no
account, phone number, email or server: your identity is a pair of keys created on your phone.

> **This is a prototype (0.1.0).** The protocol has not been audited by a third party, and it has not been tested on a
> wide range of phones or with real LoRa hardware. It does not replace emergency services. Do not trust your life to it.

## What it does

- **Mesh with store and forward.** If the recipient is out of reach, nearby phones carry the sealed message until they
  meet them, for up to 7 days. They cannot read it or tell who sent it.
- **End-to-end encryption** with X3DH and a Double Ratchet with encrypted headers, built on libsodium.
- **Verification without internet:** scan a QR code in person, or check four spoken words over a radio.
- **SOS:** hold for two seconds to send your GPS position, encrypted, to your trusted contacts, with updates.
- **Private groups, public channels, voice notes, small files, live location and self-deleting messages.**
- **Offline map** with country outlines built in, plus your own MBTiles files for detail.
- **Diagnostics:** a node map, the state of each radio, and what every message is waiting for.

## How a message travels

```mermaid
flowchart LR
  A[Ana writes] --> B[Compress] --> C[Encrypt for Beto] --> D[(Encrypted mailbox)]
  D --> E{Who is nearby?}
  E -->|Beto| F[Deliver directly]
  E -->|Someone who reaches Beto| G[Hand it to them]
  E -->|Someone else| H[Give them a few copies]
  E -->|Nobody| D
  F & G & H --> I[Beto opens it] --> J[Receipt travels back and erases every copy]
```

## Try it

You need Android 10 or later. Two phones are enough to chat; with three you can watch one relay for the others.

1. Build the APK (below) or download it from the latest run of [Tests and APK](https://github.com/AleReyes77/synchronichat/actions/workflows/ci.yml).
2. Install it on both phones, create a name on each, and scan each other's QR code from **My code**.
3. Turn on airplane mode, turn Bluetooth back on, and write.

With a single phone, run a second node on your computer on the same Wi-Fi: `dart run herramientas/nodo_pc.dart --eco`.

## Build it

```
flutter pub get
flutter test
flutter build apk --release
```

Setup without Android Studio is described step by step in [docs/INSTALAR.md](docs/INSTALAR.md) (Spanish).

## Code layout

| Folder | What is there |
| --- | --- |
| `lib/nucleo` | The core in pure Dart: cryptography, packets, routing, database. It knows nothing about screens or Android. |
| `lib/nucleo/transportes` | Local Wi-Fi and LoRa radio. |
| `lib/plataforma` | The bridge to Android. |
| `lib/interfaz` | Screens. |
| `android/app/src/main/kotlin` | Bluetooth LE, Wi-Fi Direct, USB, GPS, voice and the key vault. |
| `test`, `integration_test` | Simulated networks, official crypto vectors, and a run on an Android emulator. |

Code and comments are in Spanish.

## Known limits

- Android only. iOS restricts Bluetooth in the background and needs a Mac to build.
- The mesh works only where there are other phones with the app. Bluetooth reaches tens of meters.
- Radio works with LoRa boards running RNode firmware. Use the frequency allowed in your country.
- Someone who records the air can tell that Synchronichat is being used, though not by whom or what is said.
- If you lose the phone or use **Erase everything**, the identity cannot be recovered.

## Security

Report problems privately: see [SECURITY.md](SECURITY.md), which also describes the threat model.

## License

[AGPL-3.0](LICENSE). Atkinson Hyperlegible is used under the [SIL Open Font License](assets/fuentes/OFL.txt). Country
outlines are from Natural Earth (public domain). The word list is the Spanish BIP-39 list (MIT).
