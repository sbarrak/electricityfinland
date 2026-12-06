# ⚡ Electricity Finland

[![Publish images](https://github.com/sbarrak/electricityfinland/actions/workflows/docker.yml/badge.svg)](https://github.com/sbarrak/electricityfinland/actions/workflows/docker.yml) [![License: GPL v3](https://img.shields.io/badge/license-GPL--3.0-blue.svg)](LICENSE)

**Know when electricity is cheap in Finland.** A free, self-hosted app that shows the Nord Pool spot price (every 15 minutes), a week-ahead estimate, wind power and the weather — and sends you a WhatsApp or email when the price is high or low.

[Website](https://sbarrak.github.io/electricityfinland/) · [iPhone and Mac app](apple/README.md) · [Full description](docs/DETAILS.md) · [Changelog](CHANGELOG.md) · [Security](SECURITY.md)

<p align="center">
  <img src="docs/img/c-signal-desktop.jpg" alt="Signal layout: today's prices as a 24-hour dial" width="720">
</p>

<p align="center">
  <img src="docs/img/b-studio-desktop.jpg" alt="Studio layout" width="360">
  <img src="docs/img/a-calm-desktop.jpg" alt="Calm layout" width="360">
  <img src="docs/img/c-signal-phone.jpg" alt="On a phone" width="150">
</p>

*Screenshots use example data.*

## What it does
1. **Live prices**: Nord Pool day-ahead, 15-minute steps, with VAT or without, spot or total cost.
2. **Three looks**: Signal (a 24-hour dial), Studio (a workspace) or Calm (big and simple). Light and dark mode.
3. **Cheapest hours**: the best 1, 3 and 6 hour windows, and "what would it cost to run the sauna now?".
4. **Week-ahead estimate**: forecast prices, clearly marked until the real ones are published.
5. **Wind and weather**: wind power forecast and the local weather next to the prices.
6. **Alarms**: WhatsApp and email when the price goes above or below your limits, with your own message texts.
7. **Your own costs**: margin, transfer fee, tax and monthly fees, so you see what you really pay.
8. **Your consumption**: import your usage (Oomi, Fingrid Datahub) and see what timing saved you.
9. **Explore and export**: zoomable chart, heatmap, calendar, table, CSV and Excel export.
10. **Yours to host**: runs in Docker on a NAS, on your computer, or as a single HTML file. Multi-user with login. No keys needed.

## Quick start
**Docker (NAS or server):**
```sh
git clone https://github.com/sbarrak/electricityfinland.git && cd electricityfinland
docker compose up -d --build
```
Open `http://<nas-ip>:8088`, log in with `admin` / `admin` and choose your own username and password.

**On your computer:** run `run.bat` (Windows) or `./run.sh` (Mac/Linux; needs Python 3.10+).
**No install:** double-click `ElectricityFinland.html` (alarms work while the page is open).
**iPhone, iPad and Mac:** a native app, see [apple/README.md](apple/README.md).

Portainer, reverse proxy (HTTPS), WhatsApp / email setup and everything else are in the **[full description](docs/DETAILS.md)**.

## Data sources
All free, no keys: [spot-hinta.fi](https://spot-hinta.fi), [sahkotin.fi](https://sahkotin.fi), [nordpool-predict-fi](https://github.com/vividfog/nordpool-predict-fi) and [Open-Meteo](https://open-meteo.com). The estimate is a machine-learning forecast and can be badly off; only published prices are real.

---
Created by [Sergio Barrak](https://github.com/sbarrak) · [GPL-3.0](LICENSE)
