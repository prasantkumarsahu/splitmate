# SplitMate

Split household expenses with friends, fully offline. There's no server and no account. Every phone keeps the whole group's data in a local SQLite database. When two phones with the app open are on the same Wi‑Fi, they find each other and merge their changes.

## Features
- Multiple groups (flat, trip, …), each with its own members
- Split equally, by exact amounts, by percentage, or by shares
- Balances, plus a "suggested payments" list that settles everyone in the fewest transfers
- Settle up by recording payments
- Categories and a monthly summary (by category and by person)
- Join a group by scanning its QR code or pasting its invite code

## How sync works
- **Discovery:** each phone advertises `_splitmate._tcp` over mDNS/Bonjour and listens on a random TCP port.
- **Data model:** every group, member, expense and payment is one record with a hybrid logical clock timestamp. The newest version wins, and a delete is stored as a tombstone so it syncs too.
- **Protocol:** a phone sends its version vector (the highest write number it holds from each device). The other phone answers with the records it lacks, then the first phone pushes back what the other lacks. Changes also pass through phones in between: A → B → C works even if A and C never meet.
- **Security:** each group has a random 32‑byte secret inside the invite. Every request and reply is signed with HMAC‑SHA256 using that secret, so phones outside the group can't read or change its data. The traffic is signed but not encrypted, so someone else on the same Wi‑Fi could read amounts as they pass. That's fine on a home network. Avoid syncing on public Wi‑Fi.
- **Background:** sync runs only while the app is open (iOS doesn't allow background local networking of this kind). Open the app on both phones to sync.

Code map: `lib/domain` (split maths, balances, summary), `lib/data` (drift DB and the `Store` with merge logic), `lib/sync` (clock, HTTP peer protocol, discovery service), `lib/ui` (screens).

## Develop
```powershell
$env:Path = "D:\flutter\flutter\bin;$env:Path"
flutter pub get
dart run build_runner build   # after changing lib/data/db.dart
flutter test
flutter run
```

## Download
**[Latest Android APK](https://github.com/prasantkumarsahu/splitmate/releases/latest/download/SplitMate.apk)**. Every push to `main` builds, tests and publishes a new [release](https://github.com/prasantkumarsahu/splitmate/releases). There's also `SplitMate-universal.apk` for unusual phones.

## Release builds and signing
CI (`.github/workflows/release-apk.yml`) runs analyze + tests, then builds signed APKs versioned `1.0.<run number>` and attaches them to a GitHub release. Every build is signed with the same upload key, so a new APK installs over the old one and keeps your data.

- Local: `android/key.properties` (git-ignored) points at the keystore. Without it, release builds fall back to the debug key.
- CI: needs two repository secrets, `ANDROID_KEYSTORE_BASE64` (the .jks file, base64) and `ANDROID_KEYSTORE_PASSWORD`.
- **Back up the keystore and its password.** If you lose them, future APKs can't update installed copies.

```powershell
flutter build apk --release --split-per-abi
```

## App icon
The source is SVG in `assets/icon/src`, rendered to `assets/icon/*.png` with headless Chrome. Regenerate the platform icons with `dart run flutter_launcher_icons`.

## iPhone
You need a Mac with Xcode. Copy the project there, then run `flutter build ios` or open `ios/Runner.xcworkspace`. Set a signing team; a free Apple ID can install it on your own iPhone for 7 days. iOS asks for "Local Network" permission on first launch; tap **Allow** or sync won't work.

## Testing sync on real phones
1. Install on two phones on the same Wi‑Fi. Phone A creates a group and taps the invite icon.
2. Phone B taps the scan button on the home screen and scans A's QR.
3. Within a few seconds both show "1 nearby" and B sees the group with both members.
4. Add an expense on each phone; each should appear on the other within ~5 s.
5. Turn Wi‑Fi off on B, add an expense, turn Wi‑Fi back on: it syncs once both apps are open.
6. Edit the same expense on both while offline; after sync, both phones show the later edit.

If phones never find each other, the router may block device-to-device traffic ("AP/client isolation", common on guest networks). Use a normal home network or one phone's hotspot.
