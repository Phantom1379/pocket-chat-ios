# Pocket Chat (iOS)

A personal, private AI chat app for iPhone: runs a language model entirely on
the device, keeps chats in the user's own iCloud Drive folder (no developer
entitlement needed), and falls back to an online model when wanted. The
default on-device model is uncensored (Hermes 3).

## Build
GitHub Actions builds an unsigned IPA on every push (see .github/workflows).
Download it from the run's artifacts or Releases, then sign with your own
method (free Apple ID sideloading works).

## Notes
- Chat backup: user picks an iCloud Drive folder once in Settings; the app
  keeps chats.json there and iCloud syncs it across devices.
- iCloud containers/CloudKit (silent sync) would need a paid Apple Developer
  membership; this design avoids that.
