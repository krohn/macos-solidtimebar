"""
py2app-Build-Konfiguration für SolidtimeBar.

Bauen (siehe build_app.sh für den kompletten Ablauf):
    PIP_USER=0 .venv/bin/python setup.py py2app

Ergebnis: dist/SolidtimeBar.app – ein eigenständiges Menubar-Bundle.
"""

from setuptools import setup

APP = ["solidtimebar.py"]

# Bundle-Icon (aus dem Solidtime-Logo, siehe make_icon.py)
ICON = "assets/solidtime.icns"

# Die .env (mit Token!) wird ins Bundle eingebettet. Sie kann zur Laufzeit von
# ~/.config/solidtimebar/.env überschrieben werden – siehe _load_env().
DATA_FILES = [".env"]

OPTIONS = {
    "iconfile": ICON,
    "argv_emulation": False,
    # charset_normalizer/idna werden von requests nur bedingt importiert und
    # sonst von py2app übersehen -> explizit einbinden.
    "packages": ["rumps", "charset_normalizer", "idna"],
    "plist": {
        "CFBundleName": "SolidtimeBar",
        "CFBundleDisplayName": "SolidtimeBar",
        "CFBundleIdentifier": "io.krohn.solidtimebar",
        "CFBundleShortVersionString": "1.0.0",
        "CFBundleVersion": "1.0.0",
        # Menubar-only: kein Dock-Icon, kein App-Menü in der Menüleiste
        "LSUIElement": True,
        "NSHumanReadableCopyright": "© Karsten Krohn",
    },
}

setup(
    app=APP,
    name="SolidtimeBar",
    data_files=DATA_FILES,
    options={"py2app": OPTIONS},
    setup_requires=["py2app"],
)
