# Changelog

Format follows [Keep a Changelog](https://keepachangelog.com/); versions follow [SemVer](https://semver.org/).

## [Unreleased]
- WhatsApp messages are short: the summary, the limit lines and the 3 cheapest and 3 most expensive hours, in one part instead of several (CallMeBot's free messages are limited). Email keeps every hour.
- Explore tab: one row of controls (Chart / Estimate / Table, period, chart style, ⋯ menu) and a price card above the chart that follows the pointer; on a phone the breakdown slides up when you tap a bar.
- Explore chart: day summaries above the plot, price axis from 0, wind speed written with its unit, dates in one format.
- Apple app: WhatsApp (CallMeBot) and email (EmailJS) messages with recipients, up to 3 send times, tomorrow's prices 00:00–23:59, custom texts, retries and test messages.
- Apple app: the tomorrow's-prices notification waits until all of tomorrow is stored and lists every hour, 00:00–23:59.
- As soon as tomorrow's prices are fetched (about 14:20), they are sent once, 00:00–23:59, by email and WhatsApp to every recipient. On by default; switch it off in Settings → Schedule.
- Server: older prices (last week, month, …) load again; sahkotin.fi now redirects the request and the server follows it.

## [1.0.2] - 2026-12-01
- Explore chart: temperature axis labels blue at or below 0 °C, red above; the °C title in the text colour.
- Readout box above the bars (Explore and Now): three fixed lines (time, price, weather) that fit a phone screen.
- Readout box text in black (light text in dark mode) instead of grey; on narrow phones the weather words shrink to one word or are left out instead of ending in ….
- Native SwiftUI app for iOS and macOS (`apple/`): prices, alarms, notifications and the daily summary.

## [1.0.1] - 2026-11-13
- Author credit at the end of every page (app, landing page, mockups, README).

## [1.0.0] - 2026-11-13
First public release.
- 15-minute Nord Pool spot prices, week-ahead estimate, wind power and weather.
- Three layouts (Signal, Studio, Calm), price breakdown, cost helper, consumption import.
- WhatsApp and email alarms; Docker, local server and standalone modes.
- Images published to GitHub Container Registry; landing page on GitHub Pages.
