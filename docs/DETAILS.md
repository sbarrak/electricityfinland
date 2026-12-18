# Electricity Finland – full description

The complete reference: every feature, data source, install option and setting. For a short overview see the [README](../README.md).

[Changelog](../CHANGELOG.md) · [Security](../SECURITY.md) · [License](../LICENSE)

Self-hosted monitor for Finnish electricity spot prices (Nord Pool day-ahead, 15-min), price estimates for the coming week, wind power forecasts and the local weather — with WhatsApp / email alarms. Runs in Docker on a NAS behind a reverse proxy.

## Features
- **Three layouts, one per user**: pick **Signal** (the default), **Studio** or **Calm** in **Settings → Layout**. The choice is saved with your own settings (in the database; in the standalone file, in the browser), so every user keeps their own, on every device. All three have the same features and the same five sections, and follow the light / dark mode of the device.
  - **Signal**: today (or tomorrow) as a 24-hour dial with one wedge per 15 minutes and a hand at now, the price now in its centre, a plain sentence about it, the **cheapest 1, 3 and 6 hours** with a countdown, and the next 48 hours with wind, weather and temperature.
  - **Studio**: a workspace with a sidebar (an icon rail on a tablet), the key numbers in one strip with small trend lines, and the chart with the **price breakdown** always beside it (tap a bar to change it).
  - **Calm**: the price now in large type with one plain sentence, the day's bars (today, tomorrow or the next 7 days), five facts (tap one for what it means).
- **Sections**: **Now** (the chosen layout, the cost helper and the cheapest hours ahead), **Explore** (the full chart, its views, Estimate vs actual and the Table, with the price breakdown above the chart; on a phone it slides up when you tap a bar), **Usage** (the imported consumption), **Alerts** (limits, channels, schedule, recipients, messages) and **Settings** (layout, price colour, costs, monthly fees, weather place, email server, users, account). On a computer or tablet they are in the top bar (Studio: the sidebar), on a phone in the tab bar at the bottom. Each section has its own address (`#now`, `#explore` …), so the back button works.
- **Spot / Total cost** and **Incl. VAT** are at the top of the page and apply to every number and chart (on a phone, tap the pill to change them). The alerts keep their own basis (Alerts → Compare on), so the red / green colours do not change with it.
- On the Now page, tap a bar (or a wedge of the dial, a cheapest window or a row) for its **price breakdown**; it opens as a panel that slides up on a phone.
- **Zoomable chart**: hours on the axis with the day below, 15-minute steps at the closest zoom and up to one point per day when zoomed out. Opens on yesterday … +2 days.
  - Zoom: pinch on the trackpad (or Ctrl + mouse wheel), pinch on iPad/iPhone, or the − / + buttons (⇔ time, ⇕ price). **Reset** returns to the default view.
  - Move: scroll bars under and beside the chart, two-finger swipe on the trackpad, or drag sideways on a touch screen.
  - The **period button** has presets (last week, month, 3 months, year) and **Pick dates…**; it shows your choice, or both dates in full. **Average** shows three averages for the visible period, each over its own part of the chart: past published prices (the price line colour), fixed future prices (violet) and the estimate (orange). The labels move apart when they would overlap.
  - **Spot / Total cost** buttons with an **Incl. VAT** checkbox. Colours: **charcoal** (light grey in dark mode) = published price up to now, or the colour you pick under **Settings → Layout → Published price colour** (click the box, pick a swatch or a custom colour; Cancel or Esc keeps the current one; saved with your settings; the red / green limit colours cannot be changed), **violet** = published future price (fixed), **pale orange** = estimate (not fixed yet; a dashed line in Estimate vs actual). Red / green dashed lines = your high / low limits; where the price is at or above the high limit the bar itself turns red, and at or below the low limit it turns green (for past, fixed and estimated prices; the price is checked on the alarm basis, so the colours stay the same whichever Spot / Total cost and VAT view the chart shows). The Average value has a yellow label.
  - **Chart style** (the bars button, Chart tab, remembered) picks how the prices are shown. The Prices tab no longer has a line chart (Estimate vs actual and Consumption keep their lines).
    - **A · 15-min bars** (the default): one bar per interval (15 min when zoomed in, longer when zoomed out), red at or above the high limit, green at or below the low limit, otherwise the price colour (violet = fixed future price, pale orange = estimate). Wind power gets its own panel under the prices.
    - **B · Hourly + range**: one bar per hour (or longer when zoomed out) with the hourly average, and a pale bar behind it from the lowest to the highest price in that hour. Calmer for planning; single 15-min spikes show only in the pale bar. Wind power in its own panel too.
    - A and B also have: a **price card** above the chart with the price, its parts, wind, temperature and weather of the bar under the mouse (the picked bar or the current 15 minutes otherwise); a phone shows a two-line readout instead, and the card when you tap a bar · **paler bars once the time has passed** · **▲ / ▼** on bars past the high / low limit (readable without telling red from green) · **the price written on the bars** when they are wide enough · a **green band for the cheapest 3 h** (the Cheapest 3h card) · a **summary of each day** at the top (average and highest; up to 14 days in view) · **night shading** for the night transfer rate hours, only when both the day and the night transfer fee are set in Costs and they differ.
    - **C · Heatmap**: one row per day of the period, one cell per hour with the hourly average written in it. Red / green cells cross your limits (darker further past them), violet underline = fixed future price, italic = estimate, outlined = now. Tap a cell for its price breakdown; ⇔ − / + and the scroll bar change and move the days.
    - **D · Cheapest hours**: the published hours from now on, sorted from the cheapest, each with its time, a bar and its price. Tap a row for its price breakdown. It does not depend on the period.
    - **E · Typical day**: the average price of each hour of the day over the published prices of the period, with the lowest to highest behind it. Over a month or more it shows when electricity is usually cheap.
    - **F · Calendar**: one square per day with the daily average, laid out by weeks, coloured by your limits. Good for a month or a year. Tap a day to open its bars.
    - **G · Price vs wind**: one dot per hour, wind power across and price up, with a trend line and how strongly the two are linked (correlation r) under the chart.
  - **What would it cost?** (card on the Now page): enter a device's energy (kWh) and run time, or pick a preset (sauna, dishwasher, washing machine, car charging), and see the cost of starting now, at the cheapest start and at the most expensive start in the published prices, and what waiting saves. It uses the Spot / Total cost and VAT choices above the chart.
  - **Show data point box** (in the **⋯** menu, remembered; not with the bars, which have the price card): turn off the box that follows your finger or mouse when it covers the chart. Tapping a point still shows its breakdown.
  - **Weather** (in the **⋯** menu, remembered, on by default): under the time labels a row of weather icons (sun, moon, clouds, rain, sleet, snow, fog, thunder) with the wind speed in m/s below each icon, for the place picked under **Weather** (Prices tab only). The icons get as many as fit: at the closest zoom each hourly icon repeats in every 15-min slot, when zoomed out one icon sums up several hours (2 h, 3 h, 6 h, 12 h, a day, a week, a month): cloud cover is averaged, sun in some hours and rain in others shows sun, cloud and rain together, rain / sleet / snow shows when at least a fifth of the hours were wet (or it rained enough), rain and snow together give sleet, thunder adds a bolt, and the moon is used when most of the step is dark. The data point box also says the weather, temperature and wind of that point.
  - **Temperature °C** (in the **⋯** menu, remembered): adds the temperature curve with its own axis on the right, next to the MW axis. It is **dotted**, **red above 0 °C and blue below**, switching exactly at a faint 0 °C line.  Wind power is drawn in **yellow** so it does not look like the temperature.
  - Click a point to see its **price breakdown** (spot, VAT, margin, transfer, tax, monthly fees) in the box next to Monthly fees.
  - **Estimate** tab (estimate vs actual) compares the estimate made *before* the price was published with the real price, with the average error.
  - **Table** tab (Grid View) shows the same period as a table: date and time, spot price (no margin or fees), total cost, wind power (MW), temperature (°C), wind speed (m/s), weather and status. It uses the same filters (period, Spot / Total cost, Incl. VAT, Average, alarm limits). Colours: **red ▲** = at or above the high limit, **green ▼** = at or below the low limit (on the Spot or Total cost column picked above, which is underlined), **violet rows** = published future price (fixed), **grey italic rows** = estimate (not fixed), **yellow** = wind power, **red / blue** = temperature above / below 0 °C. The weather of a long row sums up its hours like the chart icons. The status colours are different from the limit colours, so a price crossing a limit stands out (red / green cell), and so do the switches from past to fixed to estimate. About 10 rows are in view, with both scroll bars.
    - **Zoom** (− / + next to ⇔, or pinch / Ctrl + wheel on the table) changes the rows: 15 min, 30 min, 1 h, 2 h, 3 h, 6 h, 12 h, 1 day, 1 week, 1 month, 1 year. Longer rows show the average of the prices in them (1 h = the average of its four 15-min prices).
    - **Select** adjacent cells (drag, or Shift+click / Shift+arrows), rows (the # column) or columns (the headers); on a phone tap one cell, then another. **⧉ Copy** (or Ctrl+C / ⌘C) copies the selection for a spreadsheet; **✕ Deselect** (or Esc) clears it.
    - **⬇ Export CSV / ⬇ Export Excel** (.xlsx, with the colours) save the selection, or the whole period when nothing is selected.
- **Consumption** tab: import your own electricity use and see it with its cost. Oomi (like most Finnish electricity companies) has no public API, so the readings come from a file. **Oomi:** OmaOomi → Kulutus → pick the address and the period → **Lataa (.xls)**, and import that Excel file as it is (it does not name the address, so pick the right one before downloading). **Any company:** download your hourly or 15-minute consumption as CSV from Fingrid's [Oma Datahub](https://oma.datahub.fi) (bank ID login; it has the meter data for every Finnish electricity company). Other Excel (.xlsx) or CSV exports work too; an old binary .xls has to be saved as .xlsx or CSV first. **⬆ Import consumption** reads it in the browser; **✕ Delete imported** removes it. Each user has their own data; importing the same period again replaces it.
  - The chart shows the consumption (violet, kWh per bar, summed when zoomed out) with the price (blue) on the right axis. Tap a bar for its cost.
  - Below the chart: kWh used and the cost in view, **the average price you paid** (weighted by your use) against the plain average price, and how much timing your use saved or cost. The cost is kWh × the price of each hour or 15 minutes (an hourly reading uses the average of its four 15-minute prices), with your Costs settings and the **Spot / Total cost** and **Incl. VAT** choices.
  - Read automatically: .xlsx (first sheet, Excel dates too), `;` `,` or tab separated CSV, decimal comma or point, ISO times (UTC or with a zone, as in Datahub) or Finnish local times (`1.1.2025 0:00`, also a separate hour column), Wh / kWh / MWh. When the file has both consumption and production (Datahub), only the consumption is imported; several metering points are added up.
- **When data is updated**: published prices are fetched only while some are missing (today's, and from 14:20 tomorrow's, every 5 minutes until they are stored), and when the page opens; published prices never change, so after that nothing is fetched until the next day at 14:20. The price estimates, the wind power and the weather are updated every hour, and the price and weather history once a day. **⟳ Refresh prices** fetches prices, estimates and weather on demand. A year of past prices is loaded from [sahkotin.fi](https://sahkotin.fi); when you pick a period (preset or From date) that reaches further back than what is stored, the missing prices are fetched from there on demand (up to about 6 years) and kept.
- **Login and users**: the first login is `admin` / `admin`; you then pick your own username and password and become the **admin** (Settings → Account to change it later). The admin can add users, **reset their password** and remove them in the **Users** box (username + temporary password; the new user chooses their own password at first login). Every user has their **own recipients, email server, alarms, messages and costs**, and their own send times.
- **Alarms and messages** (the Alerts section, saved automatically): the **Above** and **Below** limits are switched on when the page opens. The next day's actual prices are released at 14:15 Finnish time; the app fetches them at **14:20** (then every 5 minutes until they are there) and the page shows them right after. Once they are stored the prices are not fetched again until the next day at 14:20, because published prices do not change. Until then tomorrow is shown as an **estimate**, which is updated every hour; at midnight tomorrow's prices become today's and the new tomorrow is an estimate again. Under Schedule there are **up to 3 send times** (a box with ✕ to turn one off; the boxes shrink with the window instead of overlapping); **14:25 is filled in as the standard time** and can be changed or removed like the others (with no time set, no scheduled message is sent). Each message has the prices from its send time to the same time the next day (that hour included), and is sent as soon as the prices are there if that is later; before 14:20 tomorrow's prices are not fixed yet, so the hours after midnight are listed as **estimates** from the price forecast (marked ~, under *Estimates (forecast, not published yet)*; the summary and the limits use only the published prices).
  - **Every recipient** in the list gets every scheduled message (WhatsApp when phone + key are filled in, email when an address is). The tick box at the start of a row is only for the **Send WhatsApp / Send email** tests.
  - **The message** is plain and easy to read: a short summary (average, lowest, highest) and the **hourly prices**. If a limit is crossed, a line is added for each period at or above the high limit / at or below the low limit (also one that started before the send time), and those hours are marked **▲ / ▼** and shown **bold** in WhatsApp (coloured background in the HTML email). **WhatsApp is short** (CallMeBot's free messages are limited and a long text uses several): the summary, the limit lines and the **3 cheapest and 3 most expensive hours**; the full hourly list is in the email. With no crossing it is just the summary and the hourly prices. Prices are hourly averages (15-minute prices averaged per clock hour) on the alarm basis (total or spot, with or without VAT); a price is compared with the limit as shown, with two decimals. Only a few plain symbols, no emoji.
  - **Reliability**: a message counts as sent only when at least one recipient actually received it. If everything fails (mail server or CallMeBot down) it is retried every 5 minutes, up to 4 tries. A send time is still honoured up to 3 hours late (e.g. after a restart). If prices that should be published are still missing 90 minutes after a send time, the message is sent with what exists (and forecast estimates for the rest) and says so. Under the send times the page shows who gets the messages, warns when both switches are off or a channel has no recipient, and shows how the last scheduled message went. CallMeBot cuts long texts, so a WhatsApp message is sent in several short parts (at most 700 URL-encoded characters each), split between sections or days.
- **Customizable messages** (✉ Customize messages, under Recipients): edit the summary and the high / low period lines with placeholders like `{price}`, `{date}`, `{time}`, `{end}`, `{duration}`, `{limit}`, with a live example of each line and of the whole message. Save or Cancel closes the window.
- The Now page shows today's and tomorrow's average, lowest and highest price, the cheapest 3 h, the wind power and the current transfer fee + tax (Calm: tap one for what it means).
- Costs, monthly fees, recipients and email server settings are **saved automatically** while you type.
- **Several recipients**, each with their own WhatsApp number (CallMeBot key) and/or email: WhatsApp goes to rows with a phone and key, email to rows with an address. Tick the box at the start of a row to select it for a test, then **💬 Send WhatsApp** or **✉️ Send email** to send a test message to the selected rows (scheduled messages go to everyone).
- **Email server menu** for your SMTP relay (server, port, STARTTLS/SSL, username, password) with a test button.
- **Export…** (in the **⋯** menu) downloads the prices as **CSV or Excel** for a whole **year**, a **month**, a **week** (pick any day of it, weeks start on Monday), a **day**, or a **custom** period of up to a year, in rows of 15 min, 1 h or 1 day, with or without VAT. Every row has the spot price, total cost, wind power, temperature, wind m/s, weather and status. A period older than what the page has loaded is fetched first.
- **Weather** place (Settings): search a town or village in **Finland** and pick it from the list; the weather of the last year is loaded for it. Every user has their own place (default Helsinki). Weather is stored like the prices and is not deleted; older weather is fetched when you pick an older period.
- **Chart** also shows the wind power forecast + actuals (MW; in its own panel under the prices with the A / B bars) and a "now" line.
- Total cost = spot + VAT + provider margin + transfer (day/night) + electricity tax + other, optionally plus monthly fees spread per kWh.
- **Notifications**: WhatsApp (free, via CallMeBot) and email (your own SMTP server).
- Responsive layout for iPhone, iPad and desktop (tab bar on a phone, icon rail on a tablet in Studio); light/dark mode; password login.

## Data sources (all free)
| Data | Source | Key |
|---|---|---|
| Day-ahead prices | [spot-hinta.fi](https://spot-hinta.fi), fallback [porssisahko.net](https://porssisahko.net) | none |
| Price history (up to about 6 years) | [sahkotin.fi](https://sahkotin.fi) | none |
| Price estimate + wind forecast (~7 days) | [nordpool-predict-fi](https://github.com/vividfog/nordpool-predict-fi) | none |
| Weather: forecast (16 days), history, place search | [Open-Meteo](https://open-meteo.com) (forecast, archive and geocoding APIs) | none |
| Official wind forecast + actual production (optional) | [Fingrid Open Data](https://data.fingrid.fi) datasets 245 / 75 | free API key |

The estimate is a machine-learning forecast and can be badly off on volatile days; only the published prices (charcoal up to now, violet for the rest of today and tomorrow) are real.

## Three ways to run
| | Docker (NAS) | Local server (test on your computer) | Standalone (double-click) |
|---|---|---|---|
| Start | `docker compose up -d` | `run.bat` (Windows) / `./run.sh` (Mac/Linux) | open `ElectricityFinland.html` |
| Needs | Docker | Python 3.10+ | a browser |
| Alarms | 24/7 on the server | while the script runs | only while the page is open |
| Email | your SMTP server (`stack.env`) | your SMTP server (`stack.env`) | free [EmailJS](https://www.emailjs.com) account |
| Login | admin/admin, then your own; admin adds users | admin/admin, then your own; admin adds users | none (local only, one user) |
| Settings stored | SQLite on the NAS | SQLite in `./data` | browser localStorage |

All three use the same `web/` page and the Docker and local server use the same `app/main.py`. Without nginx, the Python app serves `web/` itself. Opened from disk (`file://`), `web/local.js` takes over the backend's job in the browser.

## Local server (no Docker, no nginx)
Behaves exactly like the NAS version, so it's the best way to test before deploying.
1. Install [Python 3.10+](https://www.python.org/downloads/) (Windows: tick *Add python.exe to PATH*).
2. Download the repo and double-click **`run.bat`** (Windows) or run **`./run.sh`** (Mac/Linux).
3. The first start creates `.env` from `.env.example` (`stack.env` is read too and wins) and installs dependencies into `.venv`. Your browser then opens http://localhost:8000. Log in with `admin` / `admin` and choose your own username and password. Set up the email server in the page.
4. Stop with Ctrl+C or by closing the window. Data is kept in `./data`.

**Dev mode without login:** start **`./run-dev.sh`** (Mac/Linux) or **`run-dev.bat`** (Windows) instead. Same app and data, but no login screen (you are the admin). It only listens on this computer (localhost); never use it on the NAS.

## Standalone (no Docker)
1. Download the repo (Code → Download ZIP) and unzip.
2. Double-click **`ElectricityFinland.html`** (Chrome, Edge, Firefox or Safari; needs internet).
3. Fill in costs/alarms/notifications and Save. Keep the tab open for alarms. Background tabs are checked once a minute, which is enough.

Email in standalone mode: create a free EmailJS account, add an email service (e.g. Gmail/Outlook), and a template with *To* = `{{to_email}}`, subject `{{subject}}`, body `{{message}}`. Enter the service ID, template ID and public key under **Email**. If a data source blocks requests from a local file, the footer shows a ⚠ message.

## Install (Synology / any Docker host)
```sh
git clone https://github.com/sbarrak/electricityfinland.git && cd electricityfinland
cp .env.example stack.env   # optional: FINGRID_API_KEY (.env also works)
docker compose up -d --build
```
Open `http://<nas-ip>:8088`. On Synology you can also do this in **Container Manager → Project → Create** pointing at the folder.

### Portainer (nothing cloned)
Create a stack from **`docker-compose.portainer.yml`** (paste it into the Portainer web editor) and load the variables from `.env.example` as `stack.env` (*Load variables from .env file*), plus `DATA_DIR` (absolute folder on the host that will hold `data/`, `web/` and `nginx/`) and `WEB_PORT`. The images are pulled ready-made from GitHub Container Registry (published by a GitHub Action on every push to `main`; the host needs no `git`; after the first run, set the two packages `electricityfinland-app` and `electricityfinland-setup` to *Public* in GitHub → Packages so the host can pull them without a login). A short-lived `setup` container copies the web files and `nginx/default.conf` into `$DATA_DIR/web` and `$DATA_DIR/nginx` on the NAS, and the user data lives in `$DATA_DIR/data`. Nothing is lost on update: re-deploy the stack with *Re-pull image* and the web files are refreshed, the data is untouched.

### Reverse proxy (HTTPS)
DSM → **Control Panel → Login Portal → Advanced → Reverse Proxy → Create**:
- Source: `HTTPS`, your hostname (e.g. `power.example.com`), port 443
- Destination: `HTTP`, `localhost`, port `8088`

Use HTTPS: the login cookie is marked `Secure` when the proxy forwards `X-Forwarded-Proto: https` (DSM does by default).

### WhatsApp (CallMeBot)
1. Add **+34 644 51 95 23** to your phone contacts, send it the WhatsApp message `I allow callmebot to send me messages`.
2. You receive an API key. Under **Alerts → Recipients** press **+ Add recipient**, enter the name, phone (`+358…`) and key, tick the box at the start of the row and press **💬 Send WhatsApp**. Repeat for every person who should get messages (each needs their own key).

### Email server
Open **Email server** in the page: server, port `587`, security `starttls`, and your relay username and password. Fill in **From address** with a real address on your domain (e.g. `power@example.com`) when the relay username is not an email address, otherwise the server refuses the message. Untick *Verify server certificate* only for a self-signed certificate. Select recipients and press **Test email to selected**; a failure shows the reason (wrong username/password, untrusted certificate, missing From address). The password is stored on the server and never sent back to the browser.

### Blank page or old screens after an update?
The app tells browsers to always check for new files, but a browser that cached an older version before this fix may still show it once. Reload with **Cmd+Option+R** (Safari) or **Ctrl+Shift+R** (Chrome/Edge/Firefox). If the server is not running, the login screen now says so instead of staying blank.

### Forgot the login?
Add `RESET_ADMIN=1` to `stack.env` (or `.env`), restart once, log in with `admin` / `admin` (this resets the admin account; other users are not touched), choose new credentials, then remove the line. A user who forgot their password: the admin presses **Reset password** next to them and gives them a temporary one.

## Costs
Enter all per-kWh fees in **c/kWh including VAT**, as they appear on Finnish invoices. Default electricity tax (class I incl. security-of-supply fee) is 2.827 c/kWh. Monthly fees are shown as €/month; tick *Spread monthly fees* and enter your monthly consumption to include them in the total c/kWh.

## Layout
```
docker-compose.yml   nginx (static + /api proxy) + app
docker-compose.portainer.yml  same for Portainer: pulls the prebuilt images from ghcr.io, keeps data + web files on the NAS
.github/workflows/docker.yml  builds and publishes the app and setup images to ghcr.io on every push to main
setup/Dockerfile     one-shot container that copies web/ and nginx config to the NAS folders
app/main.py          FastAPI: fetchers, cost calc, alarms, notifications, login (SQLite in ./data)
web/                 index.html, app.js (Explore chart, sections, settings), home.js (the Now page: Signal / Studio / Calm), costs.js (price maths, message texts),
                     grid.js (Grid View tab, export), views.js (the extra chart views and the cost helper), consumption.js (Usage import),
                     weather.js (weather icons), local.js (standalone backend), style.css + layout.css (Chart.js)
tests/               test_main.py (backend), web.test.js (frontend)
mockups/             the design mockups the three layouts came from
ElectricityFinland.html  double-click launcher for standalone mode
run.bat / run.sh     local server launcher (no Docker/nginx)
run-dev.bat / run-dev.sh  same without login, for testing
nginx/default.conf
```
Update: `git pull && docker compose up -d --build`.

## Tests

```bash
pip install fastapi httpx pytest tzdata && python -m pytest tests   # backend: price maths, skipped alerts
node --test tests/*.test.js                                          # frontend: price parts, Finnish time, chart / readout rules
```

---
Created by [Sergio Barrak](https://github.com/sbarrak).
