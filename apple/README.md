# Electricity Finland — iOS + macOS app

Native SwiftUI app (iPhone, iPad, Mac) for Finnish electricity spot prices. It talks to the same public
sources as the web app's standalone mode, so no server is needed.

- **Now**: price now, today / tomorrow average-lowest-highest, cheapest 1 / 3 / 6 h windows
- **Prices**: Swift Charts bar chart, red / green limits, orange = estimate (not published yet)
- **Weather and wind**: weather now and the next 24 h (Open-Meteo, place of your choice), wind power forecast (MW) and temperature under the price chart, and a readout line when you touch or hover the chart
- **Price breakdown** (touch a bar) and **What would it cost?** (kWh + run time or presets: now vs cheapest vs most expensive start)
- **WhatsApp and email**: tomorrow's prices (00:00–23:59) as soon as they are fetched, plus up to 3 daily send times, to recipients through CallMeBot and EmailJS; custom texts, retries and test messages (Alerts → Messages). Sent when the app fetches prices: while it is open and by the iOS background refresh.
- **Alerts**: local notifications before price periods above / below your limits, plus, once all of tomorrow's prices are fetched, a notification with tomorrow's prices 00:00–23:59 (summary and every hour)
- **Settings**: VAT, margin, transfer (day / night), tax, limits — same price formula as `web/costs.js`

## Build (on a Mac with Xcode 15+)
```bash
brew install xcodegen
cd apple && xcodegen && open ElectricityFinland.xcodeproj
```
Pick *My Mac*, an iPhone simulator, or your iPhone and press Run. For a real iPhone / the App Store,
set `DEVELOPMENT_TEAM` in `project.yml`. Tests: `xcodebuild test -scheme ElectricityFinland -destination 'platform=macOS'`.

Not yet in the app (present in the web app): consumption import, WhatsApp/email messages, price breakdown.

## Compiled apps
The **Apple app** workflow (`.github/workflows/apple.yml`) tests and builds the app on GitHub's macOS runners.
- Every push / pull request that touches `apple/`: the Mac app and the iOS Simulator app are in the run's **Artifacts**.
- Push a tag such as `apple-v1.0.0` to publish them in a GitHub Release.
- The builds are **unsigned**. Mac: unzip, right-click the app, **Open**. iOS: runs in the Xcode Simulator only. An app for a real iPhone, TestFlight or the App Store must be signed with your Apple Developer certificate; that needs your team id and signing secrets added to the repository, which I have not set up.
