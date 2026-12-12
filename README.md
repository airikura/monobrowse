# Monobrowse

Monobrowse is a utility-only, low-dopamine iOS 17+ (Swift 6, SwiftUI) web browser engineered to make the mobile web functional for essential tasks—menus, parking meters, 2FA/OAuth flows, tickets, and quick lookups—while eliminating infinite-scroll habits and visual stimulation.

---

## Architecture

### Targets

| Target | Bundle ID | Purpose |
| --- | --- | --- |
| `Monobrowse` | `com.airikura.monobrowse` | Main iOS SwiftUI application (single-tab, monochrome WebKit engine, time budgeting, friction paywall, built-in QR scanner). |
| `OpenLinkShareExtension` | `com.airikura.monobrowse.share` | Monochrome iOS Share Sheet extension (`Open in Monobrowse`) accepting `public.url` and plain-text `http`/`https` links, forwarding via `monobrowse://open?url=<encoded>` with an App Group handoff fallback (`group.com.airikura.monobrowse.shared`). |
| `MonobrowseTests` | `com.airikura.monobrowse.tests` | XCTest suite covering time budgeting, anti-tampering, WebKit grayscale/blocklist/resolver logic, QR payload parsing, and friction paywall rules. |

### Directory Structure

```text
Monobrowse/
├── App/                  # MonobrowseApp entry point, scenePhase & deep-link wiring, RootCoordinatorView
├── Shared/               # MonobrowseContracts.swift (constants, protocols, deep-link & App Group handoff)
├── Design/               # MonoTheme.swift (strict #000000 / #1C1C1E / #8E8E93 / #F2F2F7 / #FFFFFF palette)
├── Core/
│   ├── Budget/           # DailyLedger, KeychainLedgerStore, CloudKitLedgerSync, BudgetManager
│   ├── Web/              # GrayscaleInjector, DomainBlocklist, URLResolver, WebSessionController, MonochromeWebView
│   └── Paywall/          # PaywallStore (StoreKit 2 consumable override manager)
├── Features/
│   ├── Home/             # Stark blank home screen with URL bar + QR scan CTA
│   ├── Browser/          # MonochromeWebView container, monospace timer pill, [Back][URL][Reload][Close] bar
│   ├── Paywall/          # Hard lockout screen with 5s hold or "I need this" typed friction gate
│   ├── QR/               # VisionKit DataScannerViewController + AVFoundation + Simulator fallback
│   ├── Settings/         # Read-only budget display, search engine selector, lockable domain blocklist
│   └── Onboarding/       # Interactive Screen Time companion setup checklist
├── Assets.xcassets/
│   └── AppIcon.appiconset/
├── Resources/
│   └── Monobrowse.storekit
├── Info.plist
└── Monobrowse.entitlements
OpenLinkShareExtension/
├── ShareViewController.swift
├── Info.plist
└── OpenLinkShareExtension.entitlements
MonobrowseTests/
├── BudgetManagerTests.swift
├── WebEngineTests.swift
└── PaywallAndQRTests.swift
```

### Core Enforcement Design

- **Time Budgeting & Anti-Tampering**
  - Fixed **20-minute (1,200 s)** daily budget (non-editable) resetting at **4:00 AM local time**.
  - Active counting only while a webpage session is open in the foreground; pauses on Home, QR scanner, backgrounding, or screen lock.
  - Monotonic elapsed tracking via `ProcessInfo.processInfo.systemUptime` combined with forward-only `dateKey` progression prevents backward clock-spoofing resets.
  - Ledger persists in iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) to survive uninstall/reinstall, with monotonic secondary sync to CloudKit Private Database when iCloud is available.
- **Session Lifecycle & 2FA Grace**
  - Fixed **5-minute (300 s)** session auto-close with subtle monochrome warning banners at **1m**, **30s**, and **10s** remaining.
  - Backgrounding for **< 30 s** (and up to 60 s) preserves the active session for authenticator/2FA switches; exceeding **60 s** tears down and wipes `WKWebView`.
  - Ephemeral `WKWebsiteDataStore.nonPersistent()` is destroyed and recreated on every session close, timeout, or background wipe.
- **Low-Dopamine Rendering & Blocklist**
  - Document-start `WKUserScript` forces `grayscale(100%)` across main frame and subframes with a `MutationObserver` guard against SPA style stripping (without inverting contrast so menus, PDFs, and QR tickets stay legible).
  - Autoplay, Picture-in-Picture, fullscreen video, pull-to-refresh, multi-tab windows (`target="_blank"` redirects in-place), and URL autocomplete suggestions are all disabled.
  - Pre-packaged `WKContentRuleList` + navigation interception blocks infinite-scroll domains (`instagram.com`, `tiktok.com`, `x.com`, `twitter.com`, `reddit.com`, `youtube.com`, `facebook.com`, `threads.net`) with a one-way **Lock Blocklist On** option.
- **Friction Paywall (StoreKit 2)**
  - Consumable IAP `com.airikura.monobrowse.override.10min` (**$1.99 USD** — *"10 Extra Minutes"*, expires at 4:00 AM, no rollover).
  - Requires either a continuous **5.0-second press-and-hold** or typing the exact phrase **`I need this`** (autocorrect disabled) before invoking StoreKit purchase.

---

## Local Xcode & Simulator Build

### Requirements

- Xcode 16+ / Xcode 27 (Swift 6 toolchain)
- iOS 17.0+ Simulator runtime

### Command-Line Build & Unit Tests

Build all targets without requiring a paid Apple Developer Team:

```bash
xcodebuild \
  -project Monobrowse.xcodeproj \
  -scheme Monobrowse \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  CODE_SIGNING_ALLOWED=NO \
  build-for-testing
```

Run the full unit test suite:

```bash
xcodebuild \
  -project Monobrowse.xcodeproj \
  -scheme Monobrowse \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  CODE_SIGNING_ALLOWED=NO \
  test-without-building
```

### Launch Arguments for Simulator Inspection

| Launch Argument | Behavior |
| --- | --- |
| `-monobrowse-open-url <https://...>` | Immediately launches into an active monochrome browsing session at the specified URL. |
| `-monobrowse-locked-out` | Launches directly into the Hard Lockout / Friction Paywall screen (`00:00` remaining). |

### Local StoreKit 2 Testing

The shared `Monobrowse` scheme (`Monobrowse.xcodeproj/xcshareddata/xcschemes/Monobrowse.xcscheme`) is pre-configured with `Monobrowse/Resources/Monobrowse.storekit`, defining:

- **Product ID**: `com.airikura.monobrowse.override.10min`
- **Type**: Consumable
- **Reference / Display Name**: `10 Extra Minutes`
- **Price**: `$1.99 USD`

To test the purchase flow locally in Xcode:
1. Open `Monobrowse.xcodeproj` and select the `Monobrowse` scheme.
2. Confirm **Product → Scheme → Edit Scheme → Run → Options → StoreKit Configuration** is set to `Monobrowse.storekit`.
3. Optionally add `-monobrowse-locked-out` under **Run → Arguments** to jump straight to the paywall.
4. Hold the confirm button for 5 seconds (or type `I need this`), complete the StoreKit Simulator sheet, and verify `+10:00` is credited to the daily budget.
5. Inspect or clear local transactions via **Debug → StoreKit → Manage Transactions**.

---

## Companion Screen Time Setup (Recommended for Users)

To prevent bypassing Monobrowse with Safari or re-installing other browsers, users can complete the in-app **Setup Guide** (`OnboardingChecklistView`):

1. **Disable Safari**
   `Settings → Screen Time → Content & Privacy Restrictions → Allowed Apps & Features → Safari (OFF)`
2. **Protect Screen Time with a Passcode**
   Set a Screen Time passcode held by a trusted friend, partner, or physical lockbox.
3. **Block New Browser Installs**
   `Settings → Screen Time → Content & Privacy Restrictions → iTunes & App Store Purchases → Installing Apps → Don't Allow`
4. **Pin Share Sheet Action / Default Browser**
   Add **Open in Monobrowse** to Share Sheet Favorites (and select Monobrowse under `Settings → Apps → Default Apps → Browser App` once the Default Browser entitlement is approved).

---

## TestFlight & App Store / Default Browser (`com.apple.developer.web-browser`) Checklist

### Quick TestFlight Archive Steps

1. **Create the App Record in App Store Connect**
   - Register Bundle IDs `com.airikura.monobrowse` (app) and `com.airikura.monobrowse.share` (Share Extension) with App Group `group.com.airikura.monobrowse.shared` and Keychain Sharing group `$(AppIdentifierPrefix)com.airikura.monobrowse.shared` in the Apple Developer Portal.
   - Create an App Store Connect app record bound to `com.airikura.monobrowse`.
   - Create Consumable In-App Purchase `com.airikura.monobrowse.override.10min` (`10 Extra Minutes`, `$1.99` USD).
2. **Select Signing Team in Xcode**
   - Open `Monobrowse.xcodeproj`, select **Signing & Capabilities** on both `Monobrowse` and `OpenLinkShareExtension`, and assign your Apple Developer Team (Automatic Signing is pre-configured).
   - Ensure `MARKETING_VERSION` (`1.0`) and `CURRENT_PROJECT_VERSION` (`1`) stay matched across both targets when bumping builds.
3. **Archive & Upload**
   - Select **Any iOS Device (arm64)** and run **Product → Archive** (or `xcodebuild -project Monobrowse.xcodeproj -scheme Monobrowse -configuration Release -destination 'generic/platform=iOS' archive -archivePath build/Monobrowse.xcarchive`).
   - Open Xcode **Organizer → Distribute App → App Store Connect → Upload**. (`ITSAppUsesNonExemptEncryption = false` and the opaque 1024×1024 monochrome `AppIcon` are already configured.)
   - Once processed in App Store Connect, add internal/external testers under **TestFlight**.

### Default Browser (`com.apple.developer.web-browser`) Submission Checklist

Apple requires explicit approval for the Default Browser entitlement (`com.apple.developer.web-browser`). Before submitting for App Store review:

### 1. Entitlements & Signing
- [ ] Set your Apple Developer `DEVELOPMENT_TEAM` in Xcode Signing & Capabilities for `Monobrowse` and `OpenLinkShareExtension`.
- [ ] Register App Group `group.com.airikura.monobrowse.shared` and Keychain Sharing group in the Apple Developer Portal and associate both targets.
- [ ] Request the `com.apple.developer.web-browser` entitlement via Apple's [Default Browser Entitlement Request](https://developer.apple.com/contact/request/default-browser-entitlement/) and add `<key>com.apple.developer.web-browser</key><true/>` to `Monobrowse/Monobrowse.entitlements` once granted.
- [ ] Enable iCloud / CloudKit capability (Private Database) for cross-reinstall / cross-device ledger sync.

### 2. Strict Default Browser Privacy Compliance
Apple automatically rejects Default Browser candidates that declare restricted privacy usage descriptions or unrelated capabilities. Verify `Monobrowse/Info.plist` complies:
- [x] `CFBundleURLTypes` registers custom scheme `monobrowse` as well as `http` and `https`.
- [x] `ITSAppUsesNonExemptEncryption` is set to `false` for TestFlight / App Store export compliance.
- [x] `NSCameraUsageDescription` is present and scoped strictly to QR code scanning.
- [x] **No** `NSPhotoLibraryUsageDescription` or `NSPhotoLibraryAddUsageDescription`.
- [x] **No** always-on Location usage (`NSLocationAlwaysAndWhenInUseUsageDescription` / `NSLocationAlwaysUsageDescription`).
- [x] **No** HealthKit (`NSHealthShareUsageDescription`, `NSHealthUpdateUsageDescription`) or HomeKit (`NSHomeKitUsageDescription`).
- [x] **No** background audio/location/VoIP modes.

### 3. Default Browser Functional Criteria
- [x] Launches directly into a text/URL search field on the Home screen so users can enter a URL or search query immediately.
- [x] Opens incoming `http`/`https` links directly in the active browser session (`onOpenURL` + `MonobrowseDeepLink`).
- [x] Does not display third-party ads, tracking SDKs, or non-browser content feeds.

### 4. StoreKit 2 & App Store Connect Configuration
- [ ] Create Consumable In-App Purchase `com.airikura.monobrowse.override.10min` (`10 Extra Minutes`, Tier / $1.99 USD) in App Store Connect.
- [ ] Include clear review notes explaining the intentional 20-minute daily budget, 5-minute ephemeral sessions, forced grayscale rendering, and deliberate 5-second hold / `"I need this"` confirmation friction before the optional `$1.99` override purchase.
- [ ] Attach the privacy nutrition label declaring zero third-party tracking and non-persistent browsing data.
