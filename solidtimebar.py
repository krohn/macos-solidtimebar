#!/usr/bin/env python3
"""
Solidtime Menubar - zeigt die heutige Arbeitszeit aus Solidtime in der macOS Menubar.

Setup:
    python3 -m venv .venv
    source .venv/bin/activate
    pip install -r requirements.txt
    python3 solidtime_menubar.py
"""

import os
import datetime as dt
import io
import subprocess
import threading
from AppKit import NSImage, NSMakeSize
from Foundation import NSData
from pathlib import Path

import requests
import rumps
from PIL import Image, ImageDraw, ImageFont
from dotenv import load_dotenv

def _load_env():
    """Lädt die .env robust – im Repo-Betrieb wie im gebauten .app-Bundle.

    Suchreihenfolge (erste existierende Datei gewinnt):
      1. $SOLIDTIMEBAR_ENV – expliziter Pfad
      2. ~/.config/solidtimebar/.env – externe Config, überschreibt die im
         Bundle eingebettete .env (Token ändern ohne Neu-Bauen)
      3. .env neben dem Skript bzw. in den Bundle-Resources
    """
    candidates = []
    override = os.environ.get("SOLIDTIMEBAR_ENV")
    if override:
        candidates.append(Path(override))
    candidates.append(Path.home() / ".config" / "solidtimebar" / ".env")
    candidates.append(Path(__file__).resolve().parent / ".env")
    for path in candidates:
        if path.is_file():
            load_dotenv(path)
            return
    load_dotenv()  # Fallback: Standardsuche im Arbeitsverzeichnis


_load_env()

REFRESH_SECONDS = 60
TIMEOUT = 10

# Label für Projekte ohne zugeordneten Kunden (eigene Gruppe im Menü)
NO_CLIENT_LABEL = "Ohne Kunde"

# Nachfrage-Erinnerung: alle 15 Min Laufzeit desselben Timers per macOS-
# Notification (oben rechts, mit Ping-Ton) daran erinnern, das Projekt zu prüfen.
REMINDER_SECONDS = 15 * 60

# Farbschwellen in Sekunden
THRESHOLD_GREEN = int(6.5 * 3600)  # < 6:30 -> grün
THRESHOLD_YELLOW = int(7.5 * 3600)  # < 7:30 -> gelb, sonst rot

# Feierabend-Nachfragen: sobald die heute getrackte Zeit eine dieser Schwellen
# überschreitet, einmalig per Ping-Notification erinnern. Vorrangig – wird nicht
# durch andere laufende Reminder unterdrückt.
FEIERABEND_THRESHOLDS = sorted(
    {
        THRESHOLD_GREEN,  # 6:30
        THRESHOLD_YELLOW,  # 7:30
        int(7 * 3600 + 42 * 60),  # 7:42
        int(8 * 3600),  # 8:00
    }
)

COLOR_GREEN = (76, 217, 100, 255)
COLOR_YELLOW = (255, 204, 0, 255)
COLOR_RED = (255, 69, 58, 255)

STATUS_LABELS = {
    "green": "Grün",
    "yellow": "Gelb",
    "red": "Rot",
}

STATUS_COLORS = {
    "green": COLOR_GREEN,
    "yellow": COLOR_YELLOW,
    "red": COLOR_RED,
}

# Reihenfolge der Schwellen: höher = mehr Arbeitszeit. Für die Erkennung, ob
# ein Statuswechsel eine Schwelle nach oben überschreitet (Feierabend-Nachfrage).
STATUS_RANK = {"green": 0, "yellow": 1, "red": 2}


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
        self.member_id = None

        # laufender Time-Entry (rohes API-Objekt) bzw. None
        self.active_entry = None
        # heute getrackte Sekunden je Projekt-ID (für Anzeige hinter Projekten)
        self._today_by_project = {}
        # Projekt-Menüpunkte: Titel -> Projekt-Dict, Titel -> MenuItem
        self.projects_by_title = {}
        self.project_items = {}
        # Kunden-Überschriften: Titel -> MenuItem (deaktiviert, nur zur Gruppierung)
        self.client_headers = {}
        # bereits vergebene Menü-Titel (Keys müssen bei rumps eindeutig sein)
        self._used_titles = set()
        self._projects_loaded = False

        # Nachfrage-Popup-Status: für welchen Timer und welches 15-Min-Intervall
        # zuletzt gefragt wurde; _reminder_active verhindert Doppel-Popups.
        self._reminder_entry_id = None
        self._reminder_bucket = 0
        self._reminder_active = False

        # Leerlauf-Erinnerung: Zeitpunkt der nächsten Nachfrage, solange kein
        # Timer läuft. None -> beim nächsten Leerlauf sofort erinnern (u. a. Start).
        self._idle_reminder_next = None

        # Feierabend-Nachfrage: bereits gemeldete Schwellen (Sekunden), damit jede
        # Schwelle pro Tag nur einmal auslöst. Wird beim Tageswechsel (fallende
        # Tageszeit) automatisch wieder freigegeben.
        self._feierabend_fired = set()

        self.item_today = rumps.MenuItem("Heute: --:--")
        self.item_week = rumps.MenuItem("Diese Woche: --:--")
        self.item_running = rumps.MenuItem("Kein laufender Timer")
        # Unsichtbarer Anker: dient nur als stabiler Einfüge-Punkt für die
        # Projektliste (rumps-Key = Titel beim Einfügen). Wird ausgeblendet und
        # nur für Fehler-/Leer-Meldungen wieder eingeblendet.
        self.item_projects_header = rumps.MenuItem("Projekt tracken:")
        self.projects_anchor = "Projekt tracken:"
        self._used_titles.add(self.projects_anchor)
        self.menu = [
            self.item_today,
            self.item_week,
            self.item_running,
            None,
            self.item_projects_header,
            None,
            rumps.MenuItem("Solidtime öffnen", callback=self.open_app),
            rumps.MenuItem("Jetzt aktualisieren", callback=self.manual_refresh),
            None,
            rumps.MenuItem("Beenden", callback=rumps.quit_application),
        ]
        # Anker unsichtbar schalten – er hat im Normalbetrieb keinen Zweck.
        self.item_projects_header._menuitem.setHidden_(True)

        self.session = requests.Session()
        if self.token:
            self.session.headers.update(
                {
                    "Authorization": f"Bearer {self.token}",
                    "Accept": "application/json",
                }
            )

        self.timer = rumps.Timer(self.refresh, REFRESH_SECONDS)
        self.timer.start()  # feuert kurz nach run() das erste Mal

    def dim(self, color, factor=0.45):
        r, g, b, a = color
        return (int(r * factor), int(g * factor), int(b * factor), a)

    def notify(self, title, msg):
        # Anführungszeichen/Backslashes escapen, sonst bricht der AppleScript-String
        def esc(s):
            return str(s).replace("\\", "\\\\").replace('"', '\\"')

        try:
            subprocess.run(
                [
                    "osascript",
                    "-e",
                    f'display notification "{esc(msg)}" with title "{esc(title)}"',
                ],
                check=False,
            )
        except Exception:
            pass

    def notify_status(self, status, total_seconds):
        label = STATUS_LABELS[status]
        time_str = fmt_duration(total_seconds)
        self.notify(f"Solidtime: {label}", f"Arbeitszeit heute: {time_str}")

    def set_badge(self, time_text, color, running):
        if running:
            prefix = "● "
        else:
            prefix = "○ "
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
    @staticmethod
    def now_iso():
        return dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    @staticmethod
    def project_is_archived(project):
        # Solidtime kann is_archived (bool) oder archived_at (Timestamp/None) liefern
        val = project.get("is_archived")
        if val is not None:
            return bool(val)
        return project.get("archived_at") is not None

    @staticmethod
    def project_is_billable(project):
        val = project.get("is_billable")
        if val is None:
            val = project.get("billable")
        return bool(val)

    def get_all(self, url, params=None):
        """GET über alle Seiten der Laravel-Pagination hinweg (meta.last_page)."""
        params = dict(params or {})
        results = []
        page = 1
        while True:
            params["page"] = page
            r = self.session.get(url, params=params, timeout=TIMEOUT)
            r.raise_for_status()
            body = r.json()
            results.extend(body.get("data", []))
            meta = body.get("meta") or {}
            last_page = meta.get("last_page")
            if not last_page or page >= last_page:
                break
            page += 1
        return results

    def resolve_membership(self):
        """Ermittelt org_id und member_id (Membership-ID) und cached beide."""
        if self.org_id and self.member_id:
            return self.org_id, self.member_id
        r = self.session.get(f"{self.url}/api/v1/users/me/memberships", timeout=TIMEOUT)
        r.raise_for_status()
        data = r.json().get("data", [])
        if not data:
            raise RuntimeError("Keine Organisation gefunden")
        # passende Membership zur (evtl. per Env gesetzten) org_id wählen, sonst erste
        m = None
        if self.org_id:
            for cand in data:
                cand_org = cand.get("organization", {}).get("id") or cand.get("organization_id")
                if cand_org == self.org_id:
                    m = cand
                    break
        if m is None:
            m = data[0]
        self.org_id = m.get("organization", {}).get("id") or m.get("organization_id")
        self.member_id = m.get("id")
        return self.org_id, self.member_id

    def resolve_org(self):
        org, _ = self.resolve_membership()
        return org

    @staticmethod
    def _entry_duration(entry, now):
        """Dauer eines Eintrags in Sekunden – abgeschlossen aus ``duration``,
        laufend aus ``start`` bis ``now``."""
        if entry.get("duration") is not None and entry.get("end"):
            return int(entry["duration"])
        s = entry.get("start")
        if s:
            s_dt = dt.datetime.fromisoformat(s.replace("Z", "+00:00"))
            return (now - s_dt).total_seconds()
        return 0

    @staticmethod
    def _entry_key(entry):
        """Gruppierungs-Schlüssel für „aktueller Task“: task_id, sonst project_id."""
        return entry.get("task_id") or entry.get("project_id")

    def _fetch_entries(self, start, end):
        org = self.resolve_org()
        params = {
            "start": start.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "end": end.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        }
        return self.get_all(
            f"{self.url}/api/v1/organizations/{org}/time-entries",
            params=params,
        )

    def fetch_today(self):
        tz = dt.datetime.now().astimezone().tzinfo
        start = dt.datetime.now(tz).replace(hour=0, minute=0, second=0, microsecond=0)
        end = start + dt.timedelta(days=1)
        entries = self._fetch_entries(start, end)

        total = 0
        running_desc = None
        running_entry = None
        now = dt.datetime.now(dt.timezone.utc)
        # kumulierte Zeit je Task/Projekt, um daraus die des laufenden abzuleiten
        by_key = {}
        # heute getrackte Zeit je Projekt-ID (für die Anzeige im Menü)
        by_project = {}
        for e in entries:
            dur = self._entry_duration(e, now)
            total += dur
            key = self._entry_key(e)
            by_key[key] = by_key.get(key, 0) + dur
            pid = e.get("project_id")
            if pid is not None:
                by_project[pid] = by_project.get(pid, 0) + dur
            if e.get("duration") is None or not e.get("end"):
                running_desc = e.get("description") or "(ohne Beschreibung)"
                running_entry = e
        current_task = None
        if running_entry is not None:
            current_task = by_key.get(self._entry_key(running_entry), 0)
        return total, running_desc, running_entry, current_task, by_project

    def fetch_week_total(self):
        """Gesamtarbeitszeit der laufenden Woche (Montag 00:00 bis Sonntag 24:00)."""
        tz = dt.datetime.now().astimezone().tzinfo
        now_local = dt.datetime.now(tz)
        start = (now_local - dt.timedelta(days=now_local.weekday())).replace(
            hour=0, minute=0, second=0, microsecond=0
        )
        end = start + dt.timedelta(days=7)
        entries = self._fetch_entries(start, end)
        now = dt.datetime.now(dt.timezone.utc)
        return sum(self._entry_duration(e, now) for e in entries)

    # --- Projekte / Tracking ---
    def fetch_clients(self):
        """Kunden-ID -> Kundenname (für Gruppierung/Sortierung der Projekte)."""
        org = self.resolve_org()
        clients = self.get_all(f"{self.url}/api/v1/organizations/{org}/clients")
        return {c.get("id"): str(c.get("name", "")) for c in clients}

    def fetch_projects(self):
        """Alle aktiven Projekte, sortiert nach Kunde, dann alphabetisch."""
        org = self.resolve_org()
        clients = self.fetch_clients()
        projects = self.get_all(f"{self.url}/api/v1/organizations/{org}/projects")
        active = [p for p in projects if not self.project_is_archived(p)]
        for p in active:
            p["_client_name"] = clients.get(p.get("client_id"), "")
        active.sort(
            key=lambda p: (
                # Projekte ohne Kunde ans Ende
                0 if p["_client_name"] else 1,
                p["_client_name"].casefold(),
                str(p.get("name", "")).casefold(),
            )
        )
        return active

    def _unique_title(self, base):
        """Eindeutigen Menü-Titel bauen; rumps nutzt den Titel als Key, sonst
        würden sich gleichnamige Einträge gegenseitig überschreiben."""
        base = base or "(ohne Namen)"
        title = base
        n = 2
        while title in self._used_titles:
            title = f"{base} ({n})"
            n += 1
        self._used_titles.add(title)
        return title

    def clear_projects(self):
        """Entfernt alle Projekt- und Kunden-Menüpunkte, damit sie beim nächsten
        ``ensure_projects_loaded`` frisch vom Server aufgebaut werden."""
        for title in list(self.project_items) + list(self.client_headers):
            try:
                del self.menu[title]
            except KeyError:
                pass
        self.projects_by_title.clear()
        self.project_items.clear()
        self.client_headers.clear()
        # nur der Anchor-Titel bleibt vergeben
        self._used_titles = {self.projects_anchor}
        # Header-Anzeige zurücksetzen (Key bleibt der Anchor) und ausblenden
        self.item_projects_header.title = self.projects_anchor
        self.item_projects_header._menuitem.setHidden_(True)
        self._projects_loaded = False

    def _show_projects_message(self, text):
        """Blendet den sonst versteckten Anker als Status-/Fehlermeldung ein."""
        self.item_projects_header.title = text
        self.item_projects_header._menuitem.setHidden_(False)

    def ensure_projects_loaded(self):
        """Lädt einmalig alle aktiven Projekte und baut die Menüpunkte auf –
        gruppiert nach Kunde (deaktivierte Überschrift), Projekte eingerückt."""
        if self._projects_loaded:
            return
        try:
            projects = self.fetch_projects()
        except Exception as ex:
            self._show_projects_message(f"Projekte: Fehler ({ex})")
            return

        if not projects:
            self._show_projects_message("Keine aktiven Projekte")
            self._projects_loaded = True
            return

        anchor = self.projects_anchor
        current_client = None
        for p in projects:
            client_name = p.get("_client_name", "") or NO_CLIENT_LABEL
            if client_name != current_client:
                current_client = client_name
                # Kunden-Überschrift ohne Callback -> von rumps deaktiviert
                htitle = self._unique_title(client_name)
                header = rumps.MenuItem(htitle)
                self.client_headers[htitle] = header
                self.menu.insert_after(anchor, header)
                anchor = htitle

            base = str(p.get("name", "")) or "(ohne Namen)"
            title = self._unique_title(f"   {base}")
            item = rumps.MenuItem(title, callback=self.on_project_click)
            # Projekt am Item hinterlegen: der Titel bekommt später die getrackte
            # Zeit angehängt und taugt dann nicht mehr als Lookup-Schlüssel.
            item._solid_project = p
            self.projects_by_title[title] = p
            self.project_items[title] = item
            self.menu.insert_after(anchor, item)
            anchor = title
        self._projects_loaded = True

    def start_entry(self, project):
        org, member_id = self.resolve_membership()
        payload = {
            "member_id": member_id,
            "start": self.now_iso(),
            "end": None,
            "billable": self.project_is_billable(project),
            "project_id": project.get("id"),
            "task_id": None,
            "description": str(project.get("name", "")),
            "tags": [],
        }
        r = self.session.post(
            f"{self.url}/api/v1/organizations/{org}/time-entries",
            json=payload,
            timeout=TIMEOUT,
        )
        r.raise_for_status()

    def stop_entry(self, entry):
        org, member_id = self.resolve_membership()
        payload = {
            "member_id": entry.get("member_id") or member_id,
            "start": entry.get("start"),
            "end": self.now_iso(),
            "billable": bool(entry.get("billable")),
            "project_id": entry.get("project_id"),
            "task_id": entry.get("task_id"),
            "description": entry.get("description"),
            "tags": entry.get("tags") or [],
        }
        r = self.session.put(
            f"{self.url}/api/v1/organizations/{org}/time-entries/{entry.get('id')}",
            json=payload,
            timeout=TIMEOUT,
        )
        r.raise_for_status()

    def switch_to_project(self, project):
        """Wechselt den laufenden Timer auf ``project``. Ein bereits laufendes
        (gleiches) Projekt wird gestoppt (Toggle), ein anderes ausgetauscht."""
        # frischen Serverstand holen, statt dem bis zu REFRESH_SECONDS alten
        # Cache zu vertrauen (Timer könnte extern gestoppt/gewechselt sein)
        _, _, active, _, _ = self.fetch_today()
        active_running = bool(active) and active.get("end") is None
        same_project = active_running and active.get("project_id") == project.get("id")
        # Laufenden Timer immer zuerst stoppen (Solidtime erlaubt nur einen
        # offenen Timer); scheitert danach start_entry, bleibt kein Timer laufen.
        if active_running:
            self.stop_entry(active)
        # war ein anderes Projekt (oder keins) aktiv, das gewählte starten
        if not same_project:
            self.start_entry(project)

    def on_project_click(self, sender):
        project = getattr(sender, "_solid_project", None)
        if project is None:
            return
        try:
            self.switch_to_project(project)
        except Exception as ex:
            self.notify("Solidtime", f"Aktion fehlgeschlagen: {ex}")
            self.item_running.title = f"Aktion fehlgeschlagen: {ex}"
        finally:
            # der refresh zeigt danach den echten Zustand an
            self.refresh(None)

    # --- Nachfrage-Popup ---
    @staticmethod
    def _osa_escape(s):
        return str(s).replace("\\", "\\\\").replace('"', '\\"')

    @staticmethod
    def _entry_elapsed_seconds(entry):
        s = entry.get("start")
        if not s:
            return 0
        s_dt = dt.datetime.fromisoformat(s.replace("Z", "+00:00"))
        return (dt.datetime.now(dt.timezone.utc) - s_dt).total_seconds()

    def maybe_remind(self, running_entry):
        """Alle REMINDER_SECONDS Laufzeit desselben Timers einmal nachfragen."""
        if not running_entry or running_entry.get("end") is not None:
            self._reminder_entry_id = None
            return
        entry_id = running_entry.get("id")
        bucket = int(self._entry_elapsed_seconds(running_entry) // REMINDER_SECONDS)
        if entry_id != self._reminder_entry_id:
            # neuer/erstmals gesehener Timer: aktuellen Stand übernehmen, ohne
            # für bereits verstrichene Intervalle nachträglich zu erinnern
            self._reminder_entry_id = entry_id
            self._reminder_bucket = bucket
            return
        if bucket > self._reminder_bucket and bucket >= 1 and not self._reminder_active:
            self._reminder_bucket = bucket
            self._reminder_active = True
            threading.Thread(
                target=self._reminder_worker, args=(running_entry,), daemon=True
            ).start()

    def _reminder_worker(self, entry):
        """Zeigt die Erinnerung als macOS-Notification (oben rechts) mit Ping-Ton
        im Hintergrund-Thread, damit der osascript-Aufruf die Menubar nicht
        blockiert. Zum Wechseln öffnet der Nutzer das Menü."""
        try:
            desc = entry.get("description") or "(ohne Beschreibung)"
            minutes = int(self._entry_elapsed_seconds(entry) // 60)
            text = f"„{desc}“ läuft seit {minutes} Min – noch aktuell?"
            script = (
                f'display notification "{self._osa_escape(text)}" '
                'with title "Solidtime" subtitle "Zum Wechseln das Menü öffnen" '
                'sound name "Ping"'
            )
            subprocess.run(["osascript", "-e", script], check=False)
        except Exception:
            pass
        finally:
            self._reminder_active = False

    def maybe_remind_idle(self, running):
        """Erinnert beim Start und danach alle REMINDER_SECONDS daran, zu
        tracken, solange kein Timer läuft. Sobald ein Timer läuft, wird der
        Zeitpunkt zurückgesetzt, damit der nächste Leerlauf sofort erinnert."""
        if running:
            self._idle_reminder_next = None
            return
        now = dt.datetime.now(dt.timezone.utc)
        if self._idle_reminder_next is not None and now < self._idle_reminder_next:
            return
        self._idle_reminder_next = now + dt.timedelta(seconds=REMINDER_SECONDS)
        if self._reminder_active:
            return
        self._reminder_active = True
        threading.Thread(target=self._idle_reminder_worker, daemon=True).start()

    def _idle_reminder_worker(self):
        """Leerlauf-Erinnerung als macOS-Notification (oben rechts) mit Ping-Ton
        im Hintergrund-Thread, damit osascript die Menubar nicht blockiert."""
        try:
            text = "Kein Timer läuft – jetzt tracken?"
            script = (
                f'display notification "{self._osa_escape(text)}" '
                'with title "Solidtime" subtitle "Zum Starten das Menü öffnen" '
                'sound name "Ping"'
            )
            subprocess.run(["osascript", "-e", script], check=False)
        except Exception:
            pass
        finally:
            self._reminder_active = False

    def maybe_remind_feierabend(self, total_seconds):
        """Erinnert einmalig, sobald die heute getrackte Zeit eine Feierabend-
        Schwelle (FEIERABEND_THRESHOLDS) überschreitet. Fällt die Tageszeit unter
        eine bereits gemeldete Schwelle (Tageswechsel-Reset), wird diese wieder
        freigegeben, damit sie erneut auslösen kann."""
        self._feierabend_fired = {t for t in self._feierabend_fired if t <= total_seconds}
        crossed = [
            t
            for t in FEIERABEND_THRESHOLDS
            if total_seconds >= t and t not in self._feierabend_fired
        ]
        if not crossed:
            return
        # Alle überschrittenen Schwellen als gemeldet markieren, aber nur einmal
        # (für die höchste) erinnern – kein Doppel-Ping bei Sprüngen (z. B. nach
        # Aufwachen aus dem Ruhezustand).
        self._feierabend_fired.update(crossed)
        self.remind_feierabend(total_seconds)

    def remind_feierabend(self, total_seconds):
        """Einmalige Feierabend-Nachfrage im Hintergrund-Thread, damit osascript
        die Menubar nicht blockiert. Vorrangig: startet ohne _reminder_active-
        Guard, setzt ihn aber, um überlappende Töne anderer Reminder zu vermeiden."""
        self._reminder_active = True
        threading.Thread(target=self._feierabend_worker, args=(total_seconds,), daemon=True).start()

    def _feierabend_worker(self, total_seconds):
        try:
            time_str = fmt_duration(total_seconds)
            text = f"Schon {time_str} heute – Zeit für Feierabend?"
            script = (
                f'display notification "{self._osa_escape(text)}" '
                'with title "Solidtime" subtitle "Zum Stoppen das Menü öffnen" '
                'sound name "Ping"'
            )
            subprocess.run(["osascript", "-e", script], check=False)
        except Exception:
            pass
        finally:
            self._reminder_active = False

    # --- UI ---
    def refresh(self, _):
        if not self.url or not self.token:
            self.set_badge("setup", COLOR_RED, running=False)
            self.item_today.title = "URL/Token fehlen"
            return
        try:
            self.ensure_projects_loaded()
            total, running, running_entry, current_task, by_project = self.fetch_today()
            week_total = self.fetch_week_total()
            self.active_entry = running_entry
            self._today_by_project = by_project
            status = pick_status(total)
            color = STATUS_COLORS[status]
            if self.last_status is not None and status != self.last_status:
                # Aufwärts-Wechsel erledigt der Feierabend-Reminder über die
                # Schwellen-Liste; nur Abwärts-Wechsel (z. B. Tageswechsel-Reset)
                # als stille Meldung anzeigen.
                if STATUS_RANK[status] < STATUS_RANK[self.last_status]:
                    self.notify_status(status, total)
            self.last_status = status
            # bei laufendem Timer: „Task heute / Tag gesamt“, sonst nur Tag gesamt
            if running:
                badge_text = f"{fmt_duration(current_task or 0)} / {fmt_duration(total)}"
            else:
                badge_text = fmt_duration(total)
            self.set_badge(badge_text, color, running=bool(running))
            self.item_today.title = f"Heute: {fmt_duration(total)}"
            self.item_week.title = f"Diese Woche: {fmt_duration(week_total)}"
            self.item_running.title = f"Läuft: {running}" if running else "Kein laufender Timer"
            self.update_project_states()
            # Feierabend-Reminder zuerst: hat Vorrang und darf die anderen
            # Reminder in diesem Tick durch _reminder_active unterdrücken.
            self.maybe_remind_feierabend(total)
            self.maybe_remind(running_entry)
            self.maybe_remind_idle(bool(running))
        except Exception as ex:
            self.set_badge("!", COLOR_RED, running=False)
            self.item_today.title = f"Fehler: {ex}"

    def update_project_states(self):
        """Setzt das Häkchen beim laufenden Projekt und hängt die heute
        getrackte Zeit in Klammern an; ohne getrackte Zeit ohne Klammer."""
        active_project_id = None
        if self.active_entry and self.active_entry.get("end") is None:
            active_project_id = self.active_entry.get("project_id")
        for title, item in self.project_items.items():
            project = self.projects_by_title.get(title, {})
            pid = project.get("id")
            item.state = 1 if pid == active_project_id and active_project_id else 0
            # `title` ist der stabile Basis-Titel (zugleich Menü-Key); die Zeit
            # wird nur an der Anzeige (item.title) angehängt.
            secs = int(self._today_by_project.get(pid, 0))
            item.title = f"{title} ({fmt_duration(secs)})" if secs >= 60 else title

    def manual_refresh(self, _):
        # Projektliste ebenfalls neu vom Server holen
        self.clear_projects()
        self.refresh(None)

    def open_app(self, _):
        """Öffnet die Solidtime-Weboberfläche im Standardbrowser."""
        if self.url:
            subprocess.run(["open", self.url], check=False)


if __name__ == "__main__":
    SolidtimeApp().run()
