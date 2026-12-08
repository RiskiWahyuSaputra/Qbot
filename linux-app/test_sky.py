import datetime
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import sky
from sky import Sky, describe, parse_forecast, prayer_schedule, prayer_times, valid_coordinates

WIB = datetime.timezone(datetime.timedelta(hours=7))


def hhmm(hours):
    minutes = int(round(hours * 60))
    return "%02d:%02d" % divmod(minutes, 60)


class PrayerTest(unittest.TestCase):
    def test_jakarta_matches_official_schedule_within_ihtiyat(self):
        # Jadwal Kemenag Jakarta 8 Des: 04:05 11:44 15:10 17:59 19:14 (selisih ≤ 3 menit ke arah aman).
        official = {"Subuh": 4 + 5 / 60, "Dzuhur": 11 + 44 / 60, "Ashar": 15 + 10 / 60,
                    "Maghrib": 17 + 59 / 60, "Isya": 19 + 14 / 60}
        times = prayer_times(datetime.date(2026, 12, 8), -6.2088, 106.8456, 7)
        for name, expected in official.items():
            diff = (times[name] - expected) * 60
            self.assertTrue(-1 <= diff <= 3, "%s %s" % (name, hhmm(times[name])))

    def test_order_and_schedule_for_two_days(self):
        now = datetime.datetime(2026, 12, 8, 10, 0, tzinfo=WIB)
        schedule = prayer_schedule(-6.2, 106.8, now)
        self.assertEqual([p["name"] for p in schedule], list(sky.PRAYERS) * 2)
        stamps = [p["ts"] for p in schedule]
        self.assertEqual(stamps, sorted(stamps))
        self.assertAlmostEqual(schedule[5]["ts"] - schedule[0]["ts"], 86400, delta=120)
        first = datetime.datetime.fromtimestamp(schedule[0]["ts"], WIB)
        self.assertEqual(first.strftime("%H:%M"), schedule[0]["time"])

    def test_coordinates(self):
        self.assertTrue(valid_coordinates(-6.2, 106.8))
        for lat, lon in ((91, 0), (0, 181), ("1", 0), (True, 0), (None, 0)):
            self.assertFalse(valid_coordinates(lat, lon))


class WeatherTest(unittest.TestCase):
    NOW = datetime.datetime(2026, 12, 8, 13, 20, tzinfo=datetime.timezone.utc).timestamp()

    def data(self, chances, codes=None, current_code=1):
        hours = ["2026-12-08T20:00", "2026-12-08T21:00", "2026-12-08T22:00", "2026-12-08T23:00"]
        return {"utc_offset_seconds": 25200,
                "current": {"temperature_2m": 30.6, "weather_code": current_code, "is_day": 1},
                "hourly": {"time": hours, "precipitation_probability": chances,
                           "weather_code": codes or [1, 1, 1, 1]}}

    def test_current_weather(self):
        weather = parse_forecast(self.data([0, 0, 0, 0]), self.NOW)
        self.assertEqual((weather["temp"], weather["label"], weather["icon"], weather["raining"]),
                         (31, "Cerah berawan", "weather-few-clouds", False))
        self.assertIsNone(weather["rain_soon"])

    def test_rain_soon_skips_current_hour_and_looks_two_hours_ahead(self):
        # 20:00 lokal = 13:00 UTC sudah lewat; 21:00 berikutnya berpeluang 70%.
        weather = parse_forecast(self.data([90, 70, 10, 95]), self.NOW)
        self.assertEqual((weather["rain_soon"]["chance"], weather["rain_soon"]["time"][-2:]), (70, "00"))
        self.assertIsNone(parse_forecast(self.data([90, 10, 20, 95]), self.NOW)["rain_soon"])
        self.assertIsNotNone(parse_forecast(self.data([0, 0, 0, 0], codes=[1, 1, 63, 1]), self.NOW)["rain_soon"])

    def test_unknown_code_and_night(self):
        self.assertEqual(describe(2, False), ("Berawan", "weather-clouds-night"))
        self.assertEqual(describe(7)[1], "weather-none-available")


class SkyTest(unittest.TestCase):
    def test_weather_is_cached_and_failure_still_sends_prayers(self):
        calls, events = [], []
        clock = [1000.0]

        def fetch(url, params):
            calls.append(params)
            return {"current": {"temperature_2m": 25, "weather_code": 0, "is_day": 0}, "hourly": {}}
        s = Sky(events.append, fetch=fetch, clock=lambda: clock[0])
        s._status(-6.2, 106.8)
        s._status(-6.2, 106.8)
        self.assertEqual(len(calls), 1)
        self.assertEqual(events[-1]["weather"]["icon"], "weather-clear-night")
        clock[0] += sky.WEATHER_TTL + 1
        s._status(-6.2, 106.8)
        self.assertEqual(len(calls), 2)

        def broken(url, params):
            raise OSError("offline")
        events = []
        Sky(events.append, fetch=broken)._status(-6.2, 106.8)
        self.assertEqual((events[0]["weather"], events[0]["error"]), (None, "Cuaca tidak tersedia"))
        self.assertEqual(len(events[0]["prayers"]), 10)

    def test_locate(self):
        events = []
        place = {"results": [{"name": "Bandung", "admin1": "Jawa Barat", "latitude": -6.92222, "longitude": 107.60694}]}
        Sky(events.append, fetch=lambda url, params: place)._locate("bandung")
        self.assertEqual(events[-1], {"event": "SkyLocation", "ok": True, "name": "Bandung, Jawa Barat",
                                      "lat": -6.9222, "lon": 107.6069})
        Sky(events.append, fetch=lambda url, params: {})._locate("xyz")
        self.assertFalse(events[-1]["ok"])

    def test_bad_input(self):
        s = Sky(lambda e: None, fetch=lambda u, p: {})
        with self.assertRaises(ValueError):
            s.status("a", 1)
        with self.assertRaises(ValueError):
            s.locate("x")


if __name__ == "__main__":
    unittest.main()
