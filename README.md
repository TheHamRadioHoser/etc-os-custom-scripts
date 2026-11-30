# ETC OS custom scripts

I put these scripts together with help from ChatGPT to make it easier to install, uninstall, and update the ham radio software I use; specifically on my Panasonic Toughpad FZ-M1 Mk3 running EmComm Tools Community OS by Gaston, KT7RUN. For transparencies sake, I have limited Linux experience and am not a coder.

## Which WS program do I install?

| If you want… | Run this installer |
| --- | --- |
| **Official WSJT-X** | [install_wsjtx-official.sh](scripts/install_wsjtx-official.sh) follows the WSJT-X project's latest full release. It tries the Linux AppImage first. If ETC can't load the libraries it needs, the script builds the same release from source. |
| **WS – Digital Mode Suite** | [install_ws-suite.sh](scripts/install_ws-suite.sh) follows the project formerly called **WSJT-X Improved**. It builds the newest standard-layout Qt5 source release from the project's WS Suite folders on SourceForge. |
| **Legacy WSJT-X Improved** | [install_wsjtx-improved.sh](scripts/install_wsjtx-improved.sh) looks for releases under the old project name. Use the WS Suite installer above for its successor. |

You can keep the WSJT-X that comes with ETC and install both new programs alongside it. Use the **WSJT-X (Official)** or **WS - Digital Mode Suite** launcher to open the copy you want. Each launcher uses its own settings and data directories, so each program can keep its own configuration and ADIF logbook.

The [scripts folder](scripts/) also has install and uninstall pairs for **flrig**, **GridTracker2**, **HAMRS Pro**, and **JS8Call Improved**.

## Install, update, or uninstall

Download the repository using **Code → Download ZIP**, extract it, and open a terminal in the extracted `scripts` folder. Run the installer as your normal ETC user. If a build needs system packages, the script will ask for your password.

For official WSJT-X, run:

```bash
bash ./install_wsjtx-official.sh
```

For WS Suite, run:

```bash
bash ./install_ws-suite.sh
```

To **update**, rerun the same installer. Each add-on lives in its own folder under `~/Applications/`. Its configuration is under `~/.config/` and its data is under `~/.local/share/`. To **uninstall**, run the matching `uninstall_…` script from the same folder. For example, `bash ./uninstall_ws-suite.sh` removes WS Suite and its launchers and **PRESERVES** its settings and logs.

## What I've tested on my Toughpad

| Date | System | Result |
| --- | --- | --- |
| April 28, 2026 | ETC R6 on my FZ-M1 Mk3 | The scripts I had at the time worked on my setup. ETC included WSJT-X 2.7.0, and I could run WSJT-X Improved alongside it. |
| November 30, 2026 | ETC R7 on my FZ-M1 | WS Suite 3.2.1 (build 261010) and official WSJT-X 3.0.2 both installed successfully. The official AppImage couldn't load its libraries on R7, so the installer built 3.0.2 from source. |

The R7 results above come from the installation logs. On-air operation, CAT control, and audio with those two builds still need an on-station check.

### Audio-level workaround I saw on R6

On ETC R6, I had `et-radio` set to **Yaesu FT-891 (DR-891)**. When I opened WSJT-X Improved 3.1.0, the receive audio meter at the bottom left would sometimes sit around 80, in the red. What worked for me was to close Improved, open ETC's bundled WSJT-X 2.7.0, close it, and reopen Improved. The level then came back down. I don't know exactly why that helped, but I'm keeping the note here for anyone using the same setup.
