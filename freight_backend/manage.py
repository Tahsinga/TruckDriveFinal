import os
import sys

from config import settings


# Ensure the project root is on the Python path.
PROJECT_ROOT = os.path.dirname(os.path.abspath(__file__))
osys_path = PROJECT_ROOT not in sys.path
if osys_path:
    sys.path.insert(0, PROJECT_ROOT)

# Fix stdout/stderr for PyInstaller.
if sys.stdout is None:
    sys.stdout = sys.__stdout__ or open(os.devnull, "w")
if sys.stderr is None:
    sys.stderr = sys.__stderr__ or open(os.devnull, "w")

# Set Django settings.
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")

if len(sys.argv) > 1:
    from django.core.management import execute_from_command_line

    execute_from_command_line(sys.argv)
else:
    import uvicorn
    if settings.LINUX==True:
        port=8987
    else:
        port=8000
    print(f"Starting Freight backend on http://0.0.0.0:{port}")
    print("Press Ctrl+C to stop the server")
    uvicorn.run(
        "config.asgi:application",
        host="0.0.0.0",
        port=port,
        log_level="info",
        access_log=True,
        ws_ping_interval=30,
        ws_ping_timeout=120,
    )