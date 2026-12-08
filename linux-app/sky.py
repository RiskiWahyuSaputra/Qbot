"""Cuaca (Open-Meteo, tanpa API key) dan jadwal sholat untuk HUD capsule.

Jadwal sholat dihitung lokal (metode Kemenag RI: Subuh 20°, Isya 18°, Ashar
Syafi'i, ihtiyat 2 menit), jadi tidak butuh internet. Yang dikirim ke Open-Meteo
hanya koordinat lokasi (dibulatkan 2 desimal ≈ 1 km) atau nama kota saat mencari.
"""
import datetime
import json
import math
import threading
import time
import urllib.parse
import urllib.request

FAJR_ANGLE = 20.0
ISHA_ANGLE = 18.0
IHTIYAT_MINUTES = 2
PRAYERS = ("Subuh", "Dzuhur", "Ashar", "Maghrib", "Isya")
WEATHER_TTL = 15 * 60
RAIN_PROBABILITY = 60
FORECAST_URL = "https://api.open-meteo.com/v1/forecast"
GEOCODE_URL = "https://geocoding-api.open-meteo.com/v1/search"

# Kode cuaca WMO → (label, ikon Papirus siang, ikon malam)
WMO = {
    0: ("Cerah", "weather-clear", "weather-clear-night"),
    1: ("Cerah berawan", "weather-few-clouds", "weather-few-clouds-night"),
    2: ("Berawan", "weather-clouds", "weather-clouds-night"),
    3: ("Mendung", "weather-overcast", "weather-overcast"),
    45: ("Berkabut", "weather-fog", "weather-fog"),
    48: ("Berkabut", "weather-fog", "weather-fog"),
    51: ("Gerimis", "weather-showers-scattered-day", "weather-showers-scattered-night"),
    53: ("Gerimis", "weather-showers-scattered-day", "weather-showers-scattered-night"),
    55: ("Gerimis lebat", "weather-showers-day", "weather-showers-night"),
    61: ("Hujan ringan", "weather-showers-scattered-day", "weather-showers-scattered-night"),
    63: ("Hujan", "weather-showers-day", "weather-showers-night"),
    65: ("Hujan lebat", "weather-showers", "weather-showers"),
    80: ("Hujan lokal", "weather-showers-scattered-day", "weather-showers-scattered-night"),
    81: ("Hujan lokal", "weather-showers-day", "weather-showers-night"),
    82: ("Hujan deras", "weather-showers", "weather-showers"),
    95: ("Badai petir", "weather-storm-day", "weather-storm-night"),
    96: ("Badai petir", "weather-storm", "weather-storm"),
    99: ("Badai petir", "weather-storm", "weather-storm"),
}
RAIN_CODES = {51, 53, 55, 61, 63, 65, 80, 81, 82, 95, 96, 99}


# ---------- jadwal sholat ----------

def _sin(d): return math.sin(math.radians(d))
def _cos(d): return math.cos(math.radians(d))
def _tan(d): return math.tan(math.radians(d))
def _asin(x): return math.degrees(math.asin(x))
def _acos(x): return math.degrees(math.acos(max(-1.0, min(1.0, x))))
def _atan2(y, x): return math.degrees(math.atan2(y, x))


def _sun(jd):
    """Deklinasi matahari (derajat) dan equation of time (jam) untuk Julian Day."""
    d = jd - 2451545.0
    g = (357.529 + 0.98560028 * d) % 360
    q = (280.459 + 0.98564736 * d) % 360
    lon = (q + 1.915 * _sin(g) + 0.020 * _sin(2 * g)) % 360
    e = 23.439 - 0.00000036 * d
    ra = (_atan2(_cos(e) * _sin(lon), _cos(lon)) / 15.0) % 24
    eqt = q / 15.0 - ra
    eqt = (eqt + 12) % 24 - 12
    return _asin(_sin(e) * _sin(lon)), eqt


def _julian(date):
    y, m, day = date.year, date.month, date.day
    if m <= 2:
        y -= 1
        m += 12
    a = y // 100
    return math.floor(365.25 * (y + 4716)) + math.floor(30.6001 * (m + 1)) + day + 2 - a + a // 4 - 1524.5


def prayer_times(date, lat, lon, tz_hours):
    """Jam lokal (float) tiap waktu sholat pada tanggal itu."""
    jd = _julian(date) - lon / 360.0
    decl, eqt = _sun(jd + 0.5)
    noon = 12 + tz_hours - lon / 15.0 - eqt

    def hour_angle(angle):
        return _acos((-_sin(angle) - _sin(decl) * _sin(lat)) / (_cos(decl) * _cos(lat))) / 15.0

    asr_angle = -math.degrees(math.atan(1.0 / (1 + _tan(abs(lat - decl)))))
    extra = IHTIYAT_MINUTES / 60.0
    return {
        "Subuh": noon - hour_angle(FAJR_ANGLE) + extra,
        "Dzuhur": noon + extra,
        "Ashar": noon + hour_angle(asr_angle) + extra,
        "Maghrib": noon + hour_angle(0.833) + extra,
        "Isya": noon + hour_angle(ISHA_ANGLE) + extra,
    }


def prayer_schedule(lat, lon, now=None):
    """Waktu sholat hari ini dan besok sebagai [{name, time "HH:MM", ts}] (zona waktu sistem)."""
    now = now or datetime.datetime.now().astimezone()
    result = []
    for offset in (0, 1):
        day = (now + datetime.timedelta(days=offset)).date()
        midnight = datetime.datetime.combine(day, datetime.time(), tzinfo=now.tzinfo)
        tz_hours = (now.utcoffset() or datetime.timedelta()).total_seconds() / 3600
        for name, hours in prayer_times(day, lat, lon, tz_hours).items():
            minutes = int(round(hours * 60))
            moment = midnight + datetime.timedelta(minutes=minutes)
            result.append({"name": name, "time": moment.strftime("%H:%M"), "ts": int(moment.timestamp())})
    return result


# ---------- cuaca ----------

def describe(code, is_day=True):
    label, day_icon, night_icon = WMO.get(int(code), ("Cuaca tidak diketahui", "weather-none-available",
                                                     "weather-none-available"))
    return label, day_icon if is_day else night_icon


def parse_forecast(data, now_ts=None):
    current = data.get("current") or {}
    hourly = data.get("hourly") or {}
    code = int(current.get("weather_code", -1))
    label, icon = describe(code, bool(current.get("is_day", 1)))
    weather = {"temp": round(float(current.get("temperature_2m", 0))), "code": code, "label": label,
               "icon": icon, "raining": code in RAIN_CODES, "rain_soon": None}
    now_ts = time.time() if now_ts is None else now_ts
    times = hourly.get("time") or []
    chances = hourly.get("precipitation_probability") or []
    codes = hourly.get("weather_code") or []
    offset = int(data.get("utc_offset_seconds") or 0)
    for index, stamp in enumerate(times):
        try:
            moment = datetime.datetime.fromisoformat(stamp).replace(tzinfo=datetime.timezone.utc).timestamp() - offset
            chance = int(chances[index] or 0)
            hour_code = int(codes[index]) if index < len(codes) else 0
        except (ValueError, TypeError, IndexError):
            continue
        # Jam berikutnya saja (sampai 2 jam ke depan); jam yang sedang berjalan sudah tercermin di "current".
        if not now_ts < moment <= now_ts + 2 * 3600:
            continue
        if chance >= RAIN_PROBABILITY or hour_code in RAIN_CODES:
            weather["rain_soon"] = {"ts": int(moment), "chance": chance,
                                    "time": datetime.datetime.fromtimestamp(moment).strftime("%H:%M")}
            break
    return weather


def _get_json(url, params, opener=urllib.request.urlopen):
    request = urllib.request.Request(url + "?" + urllib.parse.urlencode(params),
                                     headers={"User-Agent": "qbot-island"})
    with opener(request, timeout=10) as response:
        return json.loads(response.read(512 * 1024).decode("utf-8"))


def valid_coordinates(lat, lon):
    numbers = all(isinstance(v, (int, float)) and not isinstance(v, bool) for v in (lat, lon))
    return numbers and -90 <= lat <= 90 and -180 <= lon <= 180


class Sky:
    def __init__(self, emit, fetch=_get_json, clock=time.time):
        self.emit = emit
        self.fetch = fetch
        self.clock = clock
        self.cache = {}   # (lat, lon) -> (waktu, cuaca)
        self.lock = threading.Lock()

    def status(self, lat, lon):
        if not valid_coordinates(lat, lon):
            raise ValueError("Koordinat lokasi tidak valid")
        threading.Thread(target=self._status, args=(round(lat, 2), round(lon, 2)), daemon=True).start()
        return "Memperbarui cuaca"

    def weather(self, lat, lon):
        key = (lat, lon)
        with self.lock:
            cached = self.cache.get(key)
            if cached and self.clock() - cached[0] < WEATHER_TTL:
                return cached[1]
        data = self.fetch(FORECAST_URL, {"latitude": lat, "longitude": lon, "timezone": "auto",
                                         "current": "temperature_2m,weather_code,is_day",
                                         "hourly": "precipitation_probability,weather_code",
                                         "forecast_hours": 4})
        weather = parse_forecast(data, self.clock())
        with self.lock:
            self.cache[key] = (self.clock(), weather)
        return weather

    def _status(self, lat, lon):
        event = {"event": "SkyStatus", "prayers": prayer_schedule(lat, lon), "weather": None, "error": ""}
        try:
            event["weather"] = self.weather(lat, lon)
        except Exception:  # jaringan/format; jadwal sholat tetap dikirim
            event["error"] = "Cuaca tidak tersedia"
        self.emit(event)

    def locate(self, name):
        if not isinstance(name, str) or not 2 <= len(name.strip()) <= 80:
            raise ValueError("Nama kota tidak valid")
        threading.Thread(target=self._locate, args=(name.strip(),), daemon=True).start()
        return "Mencari lokasi…"

    def _locate(self, name):
        try:
            data = self.fetch(GEOCODE_URL, {"name": name, "count": 1, "language": "id", "format": "json"})
            place = (data.get("results") or [None])[0]
        except Exception:
            place = None
        if not place:
            self.emit({"event": "SkyLocation", "ok": False, "message": "Lokasi tidak ditemukan: " + name})
            return
        label = ", ".join(p for p in (place.get("name"), place.get("admin1")) if p)
        self.emit({"event": "SkyLocation", "ok": True, "name": label,
                   "lat": round(float(place["latitude"]), 4), "lon": round(float(place["longitude"]), 4)})
