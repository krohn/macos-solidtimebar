#!/usr/bin/env python3
"""
Solidtime Menubar - zeigt die heutige Arbeitszeit aus Solidtime in der macOS Menubar.

Setup:
    python3 -m pip install rumps requests python-dotenv pillow
    python3 solidtime_menubar.py
"""

import os
import datetime as dt
import io
import subprocess
from AppKit import NSImage, NSMakeSize
from Foundation import NSData
from pathlib import Path

import requests
import rumps
from PIL import Image, ImageDraw, ImageFont
from dotenv import load_dotenv

load_dotenv(Path(__file__).resolve().parent / ".env")

REFRESH_SECONDS = 60
TIMEOUT = 10

# Farbschwellen in Sekunden
THRESHOLD_GREEN = int(6.5 * 3600)   # < 6:30 -> grün
THRESHOLD_YELLOW = int(7.5 * 3600)  # < 7:30 -> gelb, sonst rot

COLOR_GREEN = (76, 217, 100, 255)
COLOR_YELLOW = (255, 204, 0, 255)
COLOR_RED = (255, 69, 58, 255)

STATUS_LABELS = {
    "green": "Grün",
    "yellow": "Gelb",
    "red": "Rot",
}

def pick_status(total_seconds):
    if total_seconds < THRESHOLD_GREEN:
        return "green"
    if total_seconds < THRESHOLD_YELLOW:
        return "yellow"
    return "red"

def load_config():
    url = os.environ.get("SOLIDTIME_URL", "").rstrip("/")
    token = os.environ.get("SOLIDTIME_TOKEN", "")
    org_id = os.environ.get("SOLIDTIME_ORG_ID", "")
    return url, token, org_id


def fmt_duration(seconds):
    seconds = int(max(seconds, 0))
    h, rem = divmod(seconds, 3600)
    m, _ = divmod(rem, 60)
    return f"{h}:{m:02d}"


def pick_color(total_seconds):
    if total_seconds < THRESHOLD_GREEN:
        return COLOR_GREEN
    if total_seconds < THRESHOLD_YELLOW:
        return COLOR_YELLOW
    return COLOR_RED


def load_font(size):
    for path in (
        "/System/Library/Fonts/SFNSMono.ttf",
        "/System/Library/Fonts/Menlo.ttc",
        "/System/Library/Fonts/Monaco.ttf",
    ):
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except Exception:
                pass
    return ImageFont.load_default()


def render_badge(text, color):
    scale = 2
    font_size = 13 * scale
    pad_x = 7 * scale
    pad_y = 2 * scale
    radius = 5 * scale

    font = load_font(font_size)

    tw = int(round(font.getlength(text)))
    ascent, descent = font.getmetrics()
    th = ascent + descent

    w = tw + 2 * pad_x
    h = th + 2 * pad_y

    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle((0, 0, w - 1, h - 1), radius=radius, fill=(0, 0, 0, 255))
    draw.text((pad_x, pad_y), text, fill=color, font=font)

    return img, w, h, scale


class SolidtimeApp(rumps.App):
    def __init__(self):
        super().__init__("", quit_button=None)
        self.last_status = None
        self.template = False  # wichtig: sonst würde macOS Farben ignorieren
        self.url, self.token, self.org_id = load_config()

        self.item_today = rumps.MenuItem("Heute: --:--")
        self.item_running = rumps.MenuItem("Kein laufender Timer")
        self.menu = [
            self.item_today,
            self.item_running,
            None,
            rumps.MenuItem("Jetzt aktualisieren", callback=self.manual_refresh),
            None,
            rumps.MenuItem("Beenden", callback=rumps.quit_application),
        ]

        self.session = requests.Session()
        if self.token:
            self.session.headers.update({
                "Authorization": f"Bearer {self.token}",
                "Accept": "application/json",
            })

        self.timer = rumps.Timer(self.refresh, REFRESH_SECONDS)
        self.timer.start()  # feuert kurz nach run() das erste Mal


    def dim(self, color, factor=0.45):
        r, g, b, a = color
        return (int(r * factor), int(g * factor), int(b * factor), a)


    def notify_status(self, status, total_seconds):
        label = STATUS_LABELS[status]
        time_str = fmt_duration(total_seconds)
        title = f"Solidtime: {label}"
        msg = f"Arbeitszeit heute: {time_str}"
        try:
            subprocess.run(
                ["osascript", "-e",
                 f'display notification "{msg}" with title "{title}"'],
                check=False,
            )
        except Exception:
            pass


    def set_badge(self, time_text, color, running):
        if running:
            prefix = "● "
        else:
            prefix = "II "
            color = self.dim(color)

        pil_img, w_px, h_px, scale = render_badge(f"{prefix}{time_text}", color)

        buf = io.BytesIO()
        pil_img.save(buf, format="PNG")
        raw = buf.getvalue()
        data = NSData.dataWithBytes_length_(raw, len(raw))
        nsimg = NSImage.alloc().initWithData_(data)
        nsimg.setSize_(NSMakeSize(w_px / scale, h_px / scale))

        self.title = ""
        if getattr(self, "_nsapp", None) is None:
             return
        button = self._nsapp.nsstatusitem.button()
        button.setImage_(nsimg)


    # --- API ---
    def resolve_org(self):
        if self.org_id:
            return self.org_id
        r = self.session.get(f"{self.url}/api/v1/users/me/memberships", timeout=TIMEOUT)
        r.raise_for_status()
        data = r.json().get("data", [])
        if not data:
            raise RuntimeError("Keine Organisation gefunden")
        m = data[0]
        self.org_id = m.get("organization", {}).get("id") or m.get("organization_id")
        return self.org_id

    def fetch_today(self):
        org = self.resolve_org()
        tz = dt.datetime.now().astimezone().tzinfo
        start = dt.datetime.now(tz).replace(hour=0, minute=0, second=0, microsecond=0)
        end = start + dt.timedelta(days=1)
        params = {
            "start": start.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "end": end.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        }
        r = self.session.get(
            f"{self.url}/api/v1/organizations/{org}/time-entries",
            params=params, timeout=TIMEOUT,
        )
        r.raise_for_status()
        entries = r.json().get("data", [])

        total = 0
        running_desc = None
        now = dt.datetime.now(dt.timezone.utc)
        for e in entries:
            if e.get("duration") is not None and e.get("end"):
                total += int(e["duration"])
            else:
                s = e.get("start")
                if s:
                    s_dt = dt.datetime.fromisoformat(s.replace("Z", "+00:00"))
                    total += (now - s_dt).total_seconds()
                running_desc = e.get("description") or "(ohne Beschreibung)"
        return total, running_desc

    # --- UI ---
    def refresh(self, _):
        if not self.url or not self.token:
            self.set_badge("setup", COLOR_RED, running=False)
            self.item_today.title = "URL/Token fehlen"
            return
        try:
            total, running = self.fetch_today()
            color = pick_color(total)
            status = pick_status(total)
            if self.last_status is not None and status != self.last_status:
                self.notify_status(status, total)
            self.last_status = status
            self.set_badge(fmt_duration(total), color, running=bool(running))
            self.item_today.title = f"Heute: {fmt_duration(total)}"
            self.item_running.title = f"Läuft: {running}" if running else "Kein laufender Timer"
        except Exception as ex:
            self.set_badge("!", COLOR_RED, running=False)
            self.item_today.title = f"Fehler: {ex}"

    def manual_refresh(self, _):
        self.refresh(None)


if __name__ == "__main__":
    SolidtimeApp().run()

