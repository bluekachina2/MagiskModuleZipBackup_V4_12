MAGISK MODULE BACKUP TOOL - WEB UI EDITION

Press the module's Action button. A local web page opens in your browser
(address http://127.0.0.1:<port>, reachable only from this phone, protected
by a one-time token). Tick the modules you want, choose the save folder
(Change button) and press Save. Each module becomes a flashable ZIP.

Default folder: /storage/emulated/0/Magisk_Module_Backups
The server stops by itself after 15 minutes without use (or press Quit).

Terminal mode (saves everything): su -c sh /data/adb/modules/magisk_module_backup_tool/backup-all.sh

Zips are written by a bundled tool (no 'zip' command needed) and are not
compressed. Compatibility labels are heuristic only; review before flashing.

KernelSU WebUI: the module can also be opened from the KernelSU WebUI / a WebUI app without pressing
Action first. In that mode there is no web server; the page runs the backend directly as root.

4.5.0: backups now keep symlinks, whiteout files and executable bits (restored
by a generated customize.sh). A backup is a copy of the INSTALLED module: the
module's original installer does not run again. For modules that set things up
during installation (for example Dolby Atmos), keep and flash the original ZIP.
