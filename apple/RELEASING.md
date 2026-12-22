# Releasing Underss

`scripts/archive-release.sh` builds signed Release archives for macOS and iOS (team 76U6H3M3N6, automatic signing).
Verified: both archives build, and the macOS one passes `codesign --verify --deep --strict` with the hardened runtime on.

Version: set `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` (currently 2.0.0 / 1), then regenerate.

## iOS (TestFlight / App Store)
Open the iOS archive in Xcode Organizer and use Distribute App. The "Apple Distribution" certificate is already in the keychain.

## macOS outside the App Store
The archive is signed with an Apple Development certificate, so Gatekeeper rejects it on other Macs.
To ship a download you need a **Developer ID Application** certificate (not in the keychain yet), then
export with Developer ID signing and notarize: `xcrun notarytool submit Underss.zip --keychain-profile <profile> --wait`,
then `xcrun stapler staple Underss.app`. Needs an Apple notary profile that you create.

## macOS App Store
Not possible as configured: the app runs without the App Sandbox (`com.apple.security.app-sandbox` is false in
`macOS/Underss.entitlements`) because it manages model folders and a local server. The Mac App Store requires the sandbox.
