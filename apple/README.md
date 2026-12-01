# Electricity Finland — iOS + macOS app

Native SwiftUI app (iPhone, iPad, Mac) for Finnish electricity spot prices. It talks to the same public
sources as the web app's standalone mode, so no server is needed.

- **Now**: price now, today / tomorrow average-lowest-highest, cheapest 1 / 3 / 6 h windows
- **Prices**: Swift Charts bar chart, red / green limits, orange = estimate (not published yet)
- **Weather and wind**: weather now and the next 24 h (Open-Meteo, place of your choice), wind power forecast (MW) and temperature under the price chart, and a readout line when you touch or hover the chart
- **Price breakdown** (touch a bar) and **What would it cost?** (kWh + run time or presets: now vs cheapest vs most expensive start)
- **Alerts**: local notifications before price periods above / below your limits, plus a daily summary of tomorrow's prices
- **Settings**: VAT, margin, transfer (day / night), tax, limits — same price formula as `web/costs.js`

## Build (on a Mac with Xcode 15+)
```bash
brew install xcodegen
cd apple && xcodegen && open ElectricityFinland.xcodeproj
```
Pick *My Mac*, an iPhone simulator, or your iPhone and press Run. For a real iPhone / the App Store,
set `DEVELOPMENT_TEAM` in `project.yml`. Tests: `xcodebuild test -scheme ElectricityFinland -destination 'platform=macOS'`.

Not yet in the app (present in the web app): consumption import, WhatsApp/email messages, price breakdown.
