# ETC OS custom scripts

This repository contains per-user installers and uninstallers for amateur radio software on EmComm Tools Community OS (ETC OS). Operators use these add-ons alongside the versions bundled with ETC. Keep both usable on the same machine.

## Writing an installer pair

- Start from the closest existing pair in `scripts/`. Use the Improved installers as references for source builds and HAMRS Pro for AppImage handling. Follow the existing Bash style, including `set -euo pipefail`, the “EDIT THESE” block, helper names, progress messages, and matching `install_<name>.sh` and `uninstall_<name>.sh` filenames. Adapt the download and build steps when the program requires it.
- Give each add-on a distinct name, application directory under `~/Applications/`, launcher, and wrapper. Use the wrapper to direct settings and data to the add-on’s own locations under `~/.config/` and `~/.local/share/`. Preserve the bundled ETC launchers and other add-ons’ profiles.
- Support rerunning the installer to update. Stage and check the new program before replacing the installed copy. Run as the normal user and use elevated privileges only for system steps that need them, such as installing build dependencies.
- Uninstall only the selected add-on’s program, launchers, and build files. Preserve the operator’s settings and logbooks.

## Finding the latest release

Resolve the version at install time. The operator should be able to run the script without editing a version number or choosing a release channel.

- **Official WSJT-X** follows the project’s designated latest full release at `https://api.github.com/repos/WSJTX/wsjtx/releases/latest`. Try the matching Linux AppImage. If the host cannot load its required libraries, build the source archive from that same release.
- **WS – Digital Mode Suite** is the successor to WSJT-X Improved. Use the existing `wsjt-x-improved` SourceForge project. Find the newest numbered `WS_v…` folder and the newest standard-layout Qt5 source archive within it. The older `WSJT-X_v…` folders contain legacy releases.

## Known ETC R7 installation results

On November 30, 2026, both installers exited successfully on a Panasonic FZ-M1 running ETC R7. WS Suite built version 3.2.1 (build 261010). Official WSJT-X selected 3.0.2, detected incompatible AppImage libraries, and successfully built 3.0.2 from source. These versions record what was tested on that date. Radio control and audio operation require a separate on-station check.
