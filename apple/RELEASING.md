# Releasing Underss

`scripts/archive-release.sh` builds signed Release archives for macOS and iOS (team 76U6H3M3N6, automatic signing).
Verified: both archives build, and the macOS one passes `codesign --verify --deep --strict` with the hardened runtime on.

Version: set `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` (currently 2.0.0 / 1), then regenerate.

## iOS (TestFlight / App Store)
Open the iOS archive in Xcode Organizer and use Distribute App. The "Apple Distribution" certificate is already in the keychain.

## macOS outside the App Store (notarized download)
The development-signed archive is rejected by Gatekeeper on other Macs, so a download needs Developer ID signing and notarization.
One-time setup, by the account owner:
1. Create a **Developer ID Application** certificate: Xcode > Settings > Accounts > select the team > Manage Certificates > + > Developer ID Application.
2. Store a notary login: `xcrun notarytool store-credentials underss-notary` (it asks for the Apple ID, team 76U6H3M3N6 and an app-specific password
   from appleid.apple.com; or pass an App Store Connect API key instead).
Then run `scripts/release-macos.sh`. It archives, exports with Developer ID (`scripts/ExportOptions-DeveloperID.plist`), notarizes, staples,
checks with `spctl`, and writes `build/release/Underss-notarized.zip`. The script stops early with a clear message if either prerequisite is missing.
The script has not been run end to end, because the certificate and profile don't exist yet.

## macOS App Store
Not possible as configured: the app runs without the App Sandbox (`com.apple.security.app-sandbox` is false in
`macOS/Underss.entitlements`) because it manages model folders and a local server. The Mac App Store requires the sandbox.
