# Electricity Finland — iPhone, iPad and Mac app

A native SwiftUI app for Finnish electricity prices. It uses the same free public sources as the web app, so no server is needed.

## What it does
1. **Live prices**: now, today and tomorrow, with the cheapest 1, 3 and 6 hour windows.
2. **Three looks**: Signal, Studio or Calm, and chart views from bars to heatmap and calendar.
3. **Estimate, wind and weather**: marked estimates until prices are published, plus wind power and weather.
4. **Your costs**: VAT, margin, transfer, tax and monthly fees; price breakdown and "what would it cost?".
5. **Alerts**: notifications before prices go above or below your limits, and tomorrow's prices when they are out.
6. **WhatsApp and email**: tomorrow's prices (00:00–23:59) and up to 3 daily send times, with your own texts.
7. **Your consumption**: import your usage (xlsx/CSV) and see the cost; table with CSV and Excel export.
8. **Widget and menu bar**: home and lock screen widgets, Mac menu bar item. Optional sync with your own server.

## Build (Mac with Xcode 15+)
```sh
brew install xcodegen
cd apple && xcodegen && open ElectricityFinland.xcodeproj
```
Choose *My Mac*, a simulator or your iPhone and press Run. A real iPhone needs your `DEVELOPMENT_TEAM` in `project.yml`.
Tests: `xcodebuild test -scheme ElectricityFinland -destination 'platform=macOS'`.

## Compiled apps
The **Apple app** workflow builds and tests the app on every change to `apple/`; the Mac app and the iOS Simulator app are in the run's Artifacts. A tag like `apple-v1.0.0` publishes them as a GitHub Release.
The builds are **unsigned**: on a Mac, right-click the app and choose Open. A real iPhone, TestFlight or the App Store needs your Apple Developer signing.
