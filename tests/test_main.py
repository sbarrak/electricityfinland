"""Backend tests: python -m pytest tests  (needs fastapi, httpx, pytest)."""
import asyncio, os, sys
from datetime import datetime
from pathlib import Path

os.environ["DB_PATH"] = ":memory:"
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "app"))
import main  # noqa: E402

FEES = {**main.DEFAULTS, "margin": 0.6, "transfer_day": 3.0, "transfer_night": 1.0, "tax": 2.827, "night_start": 22, "night_end": 7}
HELSINKI = main.TZ


def ts(y, m, d, h, mi=0):
    return int(datetime(y, m, d, h, mi, tzinfo=HELSINKI).timestamp())


def test_total_includes_vat_margin_transfer_and_tax():
    s = {**FEES, "tax": 0.0}
    night = ts(2026, 11, 10, 5, 15)  # the case of the screenshot: spot 0.92, margin 0.60, night transfer 1.00
    assert round(main.value(s, night, 0.92, "total", True), 2) == 2.75
    assert round(main.value(s, night, 0.92, "total", False), 2) == 2.19
    assert round(main.value(s, night, 0.92, "transfer", True), 2) == 1.00


def test_day_and_night_rate_follow_finnish_time():
    day, night = ts(2026, 11, 10, 12), ts(2026, 11, 10, 23)
    assert main.value(FEES, day, 1.0, "transfer") == 3.0 + 2.827
    assert main.value(FEES, night, 1.0, "transfer") == 1.0 + 2.827


def test_negative_spot_gets_no_vat():
    s = {**FEES, "margin": 0, "transfer_day": 0, "transfer_night": 0, "tax": 0}
    assert main.value(s, ts(2026, 11, 10, 12), -2.0, "total") == -2.0


def test_feed_vat_is_stripped_once():
    assert round(main.ex_vat(1.255), 6) == 1.0
    assert main.ex_vat(-3.0) == -3.0


def recipients(**kw):
    return [{"name": "A", "phone": kw.get("phone", ""), "apikey": kw.get("apikey", ""), "email": kw.get("email", ""), "wa": True, "mail": True}]


def test_can_send_needs_a_real_channel():
    base = {**main.DEFAULTS, "wa_on": True, "email_on": True, "smtp_host": ""}
    assert not main.can_send({**base, "recipients": []})
    assert not main.can_send({**base, "recipients": recipients(phone="+358401234567")})  # phone without API key
    assert not main.can_send({**base, "recipients": recipients(email="a@b.fi")})  # address, but no email server
    assert main.can_send({**base, "recipients": recipients(phone="+358401234567", apikey="k")})
    assert main.can_send({**base, "smtp_host": "smtp.x.fi", "recipients": recipients(email="a@b.fi")})
    assert not main.can_send({**base, "wa_on": False, "recipients": recipients(phone="+358401234567", apikey="k")})


def test_scheduled_message_without_setup_is_skipped_not_failed():
    s = {**main.DEFAULTS, "wa_on": True, "email_on": True, "smtp_host": "",
         "recipients": recipients(phone="+358401234567", email="a@b.fi")}
    out = asyncio.run(main.notify(None, s, {"subject": "x", "wa": "x", "text": "x"}))
    assert out and all(main.skipped(v) for v in out.values()), out
    due = {"slot": "extra:0", "key": "2026-11-10 14:25", "time": "14:25"}
    main.record_send(1, due, out)
    assert main.kv_get("tries:1:extra:0") is None  # nothing counted as a failure, nothing to retry
    assert main.kv_get("last_send:1") is None


def test_test_message_still_explains_what_is_missing():
    s = {**main.DEFAULTS, "smtp_host": "", "recipients": recipients(phone="+358401234567", email="a@b.fi")}
    out = asyncio.run(main.notify(None, s, {"subject": "x", "wa": "x", "text": "x"}, force="all"))
    assert out["A WhatsApp"] == "missing CallMeBot API key" and out["A email"] == "email server not configured"


def test_real_failure_is_still_retried():
    main.record_send(2, {"slot": "extra:0", "key": "k", "time": "14:25"}, {"A email": "failed: boom"})
    assert main.kv_get("tries:2:extra:0")["n"] == 1


def test_no_built_in_14_00_message_and_14_25_is_only_a_default():
    assert main.schedule_times(main.settings(901)) == [("extra:0", "14:25")]  # a new user: the standard time
    main.kv_set("settings:902", {**main.DEFAULTS, "sched_v2": True, "extra_time_1": ""})  # the user removed it
    assert main.schedule_times(main.settings(902)) == []


def test_settings_saved_before_get_14_25_in_the_first_free_time():
    old = {k: v for k, v in main.DEFAULTS.items() if k != "sched_v2"}
    main.kv_set("settings:903", {**old, "extra_time_1": "07:49", "extra_time_2": ""})
    assert [t for _, t in main.schedule_times(main.settings(903))] == ["07:49", "14:25"]
    main.kv_set("settings:904", {**old, "extra_time_1": "06:00", "extra_time_2": "12:00", "extra_time_3": "20:00"})
    assert [t for _, t in main.schedule_times(main.settings(904))] == ["06:00", "12:00", "20:00"]  # no free time: nothing is replaced


class At(datetime):  # a fixed "now" for due_messages()
    fixed = None

    @classmethod
    def now(cls, tz=None):
        return cls.fixed


def due_at(monkeypatch, send, now, last_price):
    """The messages due at `now` (h, min) for the send time `send`, with prices stored up to `last_price` (a timestamp)."""
    monkeypatch.setattr(main, "datetime", At)
    At.fixed = At(2026, 11, 10, *now, tzinfo=HELSINKI)
    main.db.execute("DELETE FROM prices")
    main.db.execute("DELETE FROM kv WHERE k LIKE 'extra_sent:%' OR k LIKE 'tries:%'")
    main.upsert("prices", [(t, 5.0) for t in range(ts(2026, 11, 10, 0), last_price + 1, 900)])
    s = {**main.DEFAULTS, "sched_v2": True, "tomorrow_on": False, "extra_time_1": send}  # the send time alone
    return [d["time"] for d in main.due_messages(s, 905)]


def test_14_25_message_waits_for_tomorrows_prices(monkeypatch):
    today, tomorrow = ts(2026, 11, 10, 23, 45), ts(2026, 11, 11, 23, 45)
    assert due_at(monkeypatch, "14:25", (14, 24), tomorrow) == []  # not yet time
    assert due_at(monkeypatch, "14:25", (14, 25), today) == []  # tomorrow is not there yet: wait
    assert due_at(monkeypatch, "14:25", (14, 25), tomorrow) == ["14:25"]
    assert due_at(monkeypatch, "14:25", (16, 0), today) == ["14:25"]  # still missing after 90 min: sent with estimates
    assert due_at(monkeypatch, "14:25", (17, 30), tomorrow) == []  # more than 3 h late


def test_a_time_before_14_20_does_not_wait_for_tomorrow(monkeypatch):
    today = ts(2026, 11, 10, 23, 45)
    assert due_at(monkeypatch, "14:19", (14, 19), today) == ["14:19"]
    assert due_at(monkeypatch, "14:20", (14, 20), today) == []


def missing_at(monkeypatch, now, last_price):
    monkeypatch.setattr(main, "datetime", At)
    At.fixed = At(2026, 11, 10, *now, tzinfo=HELSINKI)
    main.db.execute("DELETE FROM prices")
    main.upsert("prices", [(t, 5.0) for t in range(ts(2026, 11, 9, 0), last_price + 1, 900)])
    return main.prices_missing()


def test_prices_are_fetched_only_while_something_published_is_missing(monkeypatch):
    yesterday, today, tomorrow = ts(2026, 11, 9, 23, 45), ts(2026, 11, 10, 23, 45), ts(2026, 11, 11, 23, 45)
    assert missing_at(monkeypatch, (0, 5), today) is False  # after midnight: tomorrow became today, nothing to fetch
    assert missing_at(monkeypatch, (14, 19), today) is False  # tomorrow is still an estimate
    assert missing_at(monkeypatch, (14, 20), today) is True  # released at 14:15: fetch now
    assert missing_at(monkeypatch, (14, 21), tomorrow) is False  # stored: no more checking
    assert missing_at(monkeypatch, (23, 59), tomorrow) is False
    assert missing_at(monkeypatch, (9, 0), yesterday) is True  # today's prices are not there (first start, outage)
    main.db.execute("DELETE FROM prices")
    assert main.prices_missing() is True  # empty database


def tomorrow_at(monkeypatch, now, last_price, **extra):
    monkeypatch.setattr(main, "datetime", At)
    At.fixed = At(2026, 11, 10, *now, tzinfo=HELSINKI)
    main.db.execute("DELETE FROM prices")
    main.db.execute("DELETE FROM kv WHERE k LIKE 'extra_sent:%' OR k LIKE 'tries:%'")
    main.upsert("prices", [(t, 5.0) for t in range(ts(2026, 11, 10, 0), last_price + 1, 900)])
    # no send time from 14:20 on (that one carries tomorrow itself), so the tomorrow message stands alone
    return main.tomorrow_message({**main.DEFAULTS, "sched_v2": True, "extra_time_1": "", **extra}, 906)


def test_tomorrows_prices_are_sent_once_the_whole_day_is_fetched(monkeypatch):
    today, tomorrow = ts(2026, 11, 10, 23, 45), ts(2026, 11, 11, 23, 45)
    assert tomorrow_at(monkeypatch, (14, 19), tomorrow) == []  # before the fetch time
    assert tomorrow_at(monkeypatch, (14, 25), today) == []  # tomorrow is not stored yet
    assert tomorrow_at(monkeypatch, (14, 25), ts(2026, 11, 11, 12)) == []  # only half of it
    assert tomorrow_at(monkeypatch, (14, 25), tomorrow, tomorrow_on=False) == []
    [due] = tomorrow_at(monkeypatch, (14, 25), tomorrow)
    assert due["key"] == "2026-11-11" and due["slot"] == "tomorrow"
    m = due["msg"]
    assert "Wed 11.11. 00:00 – Wed 11.11. 23:59" in m["text"] and m["subject"].endswith("Wed 11.11.")
    assert "00:00  9.10" in m["text"] and "23:00  9.10" in m["text"] and "Tue 10.11." not in m["text"]
    main.record_send(906, due, {"x WhatsApp": "sent"})
    assert main.tomorrow_message({**main.DEFAULTS, "extra_time_1": ""}, 906) == []  # once per day
    assert tomorrow_at(monkeypatch, (23, 59), tomorrow)  # tomorrow_at clears the record; still sent late in the evening


def test_a_14_25_send_time_sends_one_message_with_the_rest_of_today_and_tomorrow(monkeypatch):
    tomorrow = ts(2026, 11, 11, 23, 45)
    monkeypatch.setattr(main, "datetime", At)
    At.fixed = At(2026, 11, 10, 14, 30, tzinfo=HELSINKI)
    main.db.execute("DELETE FROM prices")
    main.db.execute("DELETE FROM kv WHERE k LIKE 'extra_sent:%' OR k LIKE 'tries:%'")
    main.upsert("prices", [(t, 5.0) for t in range(ts(2026, 11, 10, 0), tomorrow + 1, 900)])
    s = {**main.DEFAULTS, "sched_v2": True, "tomorrow_on": True, "extra_time_1": "14:25"}
    [due] = main.due_messages(s, 907)  # exactly one: no separate "tomorrow" message
    assert due["slot"] == "extra:0"
    txt = due["msg"]["text"]
    assert "Tue 10.11. 14:25 – Wed 11.11. 23:59" in txt and "Tue 10.11." in txt and "Wed 11.11." in txt and "23:00" in txt
    assert main.tomorrow_message(s, 907) == []
    s["extra_time_1"] = "09:00"  # an earlier time does not cover tomorrow: the tomorrow message is still its own
    assert [d["slot"] for d in main.tomorrow_message(s, 907)] == ["tomorrow"]


def test_history_backfill_follows_the_sahkotin_redirect(monkeypatch):
    """sahkotin.fi answers 302 with the start rounded to the half hour (#72); the backfill must follow it, not fail."""
    import httpx
    monkeypatch.setattr(main, "BACKFILLED_FROM", [main.time.time()])
    main.db.execute("DELETE FROM prices")
    now = int(main.time.time()) // 900 * 900
    main.db.execute("INSERT INTO prices VALUES(?,?)", (now, 5.0))
    calls = []

    def answer(req):
        calls.append(str(req.url))
        if "rounded" not in req.url.params:
            return httpx.Response(302, headers={"location": str(req.url.copy_add_param("rounded", "1"))})
        return httpx.Response(200, json={"prices": [{"date": "2026-11-01T10:00:00.000Z", "value": 42.0}]})

    async def run():
        async with httpx.AsyncClient(transport=httpx.MockTransport(answer)) as c:
            return await main.backfill(c, 30)

    assert asyncio.run(run()) == 1
    assert len(calls) == 2
    assert main.db.execute("SELECT spot FROM prices WHERE ts=?", (main.ts_of("2026-11-01T10:00:00.000Z"),)).fetchone()[0] == 4.2


def test_a_failed_whatsapp_shows_callmebots_reason_not_the_echoed_message():
    reply = ("<p>Message to: +358401234567<p>Text to send: " + "01:00 5.00\n" * 40 +
             '<p style="color:red"><b>APIKey is invalid.</b> Please create a new one.')

    class Client:
        async def get(self, url, params):
            return type("R", (), {"status_code": 203, "text": reply})()

    s = {**main.DEFAULTS, "recipients": [{"name": "Me", "phone": "+358401234567", "apikey": "1", "email": ""}]}
    out = asyncio.run(main.notify(Client(), s, {"subject": "x", "wa": "x", "text": "x"}, force="whatsapp"))
    assert out["Me WhatsApp"] == "failed: 203 APIKey is invalid. Please create a new one."


def test_a_refused_message_is_not_sent_even_when_the_status_is_200():
    reply = "<p>Message to: +358000000000<p>Text to send: x<p>You have 0 messages left.<p>Message not sent"

    class Client:
        async def get(self, url, params):
            return type("R", (), {"status_code": 200, "text": reply})()

    s = {**main.DEFAULTS, "recipients": [{"name": "Me", "phone": "+358000000000", "apikey": "1", "email": ""}]}
    out = asyncio.run(main.notify(Client(), s, {"subject": "x", "wa": "x", "text": "x"}, force="whatsapp"))
    assert out["Me WhatsApp"] == "failed: 200 You have 0 messages left. Message not sent"


def test_whatsapp_lists_only_the_cheapest_and_most_expensive_hours_email_lists_all():
    a = int(datetime(2026, 12, 16, 0, 0, tzinfo=main.TZ).timestamp())
    spot = [9, 11, 10, 9.5, 10, 10, 12, 13, 12, 13, 14, 15, 17, 15, 13, 12, 12, 12, 13, 13, 14, 13, 14, 14]
    rows = [(a + 3600 * i, v / main.VAT_FEED) for i, v in enumerate(spot)]
    m = main.compose({**main.DEFAULTS, "alarm_basis": "spot", "alarm_vat": True, "high_on": False, "low_on": False}, rows, a, a + 86400)
    wa = m["wa"]
    assert "*Cheapest hours*\n00:00  9.00\n03:00  9.50\n02:00  10.00" in wa
    assert "*Most expensive hours*\n12:00  17.00\n11:00  15.00\n13:00  15.00" in wa
    assert "Hourly prices" not in wa and "07:00" not in wa
    assert "Hourly prices" in m["text"] and "07:00  13.00" in m["text"] and "Cheapest hours" not in m["text"]
    assert main.wa_len(wa) < main.WA_CHUNK and len(main.wa_parts(wa)) == 1


def test_whatsapp_hours_name_the_day_when_the_period_has_two_days():
    a = int(datetime(2026, 12, 16, 0, 0, tzinfo=main.TZ).timestamp())
    rows = [(a + 3600 * i, 10.0 + i) for i in range(48)]
    wa = main.compose({**main.DEFAULTS}, rows, a, a + 2 * 86400)["wa"]
    assert "*Cheapest hours*\nWed 16.12. 00:00  " in wa and "*Most expensive hours*\nThu 17.12. 23:00  " in wa
