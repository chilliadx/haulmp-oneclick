# HaulMP One-Click for Linux

**One click, and everything is downloaded for you.** Sets up and starts [HaulMP](https://haulmp.com) for Euro Truck Simulator 2 on Linux.

No hunting for files, no Protontricks, no launch options. Run one file and it gets Proton, WebView2 and HaulMP from their official sources. You only confirm Steam's prompts and click through HaulMP's own installer.

**Beta.** Installing HaulMP, signing in and driving on a busy server works on CachyOS with KDE and an AMD graphics card. Other distros, and a first install on a PC without Proton and WebView2, still need testers.

Unofficial. Not affiliated with HaulMP or SCS Software, and HaulMP only supports Windows. No HaulMP, game or Microsoft files are included: they are downloaded from their owners. It does not bypass HaulMP's checks or anti-cheat.

## Use

1. Install Steam (the normal package, not Flatpak), sign in, and own ETS2.
2. Download `haulmp-oneclick.tar.gz` from Releases, extract it and run `haulmp-oneclick.sh`. If your file manager asks, choose **Execute** or **Run**. If it opens as text instead, open a terminal in that folder and run `./haulmp-oneclick.sh`.
3. Agree to the setup, confirm anything Steam asks, and follow HaulMP's own installer window.

After that, open **HaulMP** from your app menu. Start from there, not Steam's Play button.

## What it does

Each step is skipped if it is already done:

1. Asks Steam to install ETS2, Proton Experimental and the Steam runtime
2. Sets ETS2 to Proton Experimental (closes and reopens Steam, and backs up `config.vdf` first)
3. Creates ETS2's Windows environment
4. Downloads and installs Microsoft WebView2 (about 300 MB)
5. Downloads and opens the official HaulMP installer
6. Adds HaulMP to the app menu

Protontricks, Winetricks, terminal commands and a `C:\Games\ETS2` link are not needed.

Needs `python3`, `curl`, and `zenity` or `kdialog` for windows.

## Discord status

![Discord showing HaulMP: truck, location, job and player count](images/discord-status.png)

New in 0.1.3. It works with HaulMP and Vesktop on one PC so far, and shows your truck, location, job and the player count once you are driving. The normal Discord app has not been tested yet.

Off by default. To show your HaulMP status in Discord or Vesktop, right-click **HaulMP** in your app menu and choose **Turn on Discord status**, then start HaulMP. Discord's activity sharing must be on.

It uses a small helper that runs beside HaulMP and passes its status messages to Discord on your PC. It does not touch HaulMP, ETS2 or the anti-cheat, but HaulMP's team has not approved it, so use it at your own risk. The source is in [`discord/`](discord), and `discord/build.sh` rebuilds the same `haulmp-discord.exe`.

## Fix, report, update

New in 0.1.4. Right-click **HaulMP** in your app menu:

- **Fix HaulMP** finds what is missing and repairs it. If nothing is missing, it offers to run HaulMP's official installer again.
- **Copy problem report** copies your distro, graphics card, the check results and the end of the log, ready to paste. It removes names, email and IP addresses, Steam IDs and anything that looks like a key, and shows you the text. Read it before you post it. Nothing is sent anywhere.
- **Check for updates** gets the newest version of this tool from GitHub, after asking you.

When you start HaulMP, it asks GitHub at most once a day if there is a new version, and only tells you. To turn that off, set `HAULMP_NO_UPDATE_CHECK=1`.

## Options

`--check` shows what is ready, `--install` installs without starting HaulMP, `--fix`, `--report` and `--update` do the same as the menu, `--uninstall` removes this tool but keeps HaulMP and ETS2.

HaulMP's embedded browser keeps its normal sandbox. If its window is blank, try `HAULMP_BROWSER_FLAGS="--disable-gpu-compositing" ./haulmp-oneclick.sh`

## Problems

- **Invisible mouse when signing in:** 0.1.3.1 should fix this by turning off Xalia, Proton's controller helper for launcher windows. If it still happens, press `Alt+Tab`, finish signing in, then go back to the game.
- **Controller does not work in HaulMP's windows:** that is Xalia being off. To turn it back on, start with `PROTON_USE_XALIA=1 ./haulmp-oneclick.sh`
- **First start seems stuck:** HaulMP downloads its skins first, which can take several minutes.
- **Stutter on busy servers:** close your browser and other big apps, and lower texture quality. 16 GB of memory can run low.
- **No Discord status:** turn it on first (see above), and open Discord before HaulMP.

Try **Fix HaulMP** first. The full log is `~/.local/share/haulmp-oneclick/haulmp.log`. Remove personal details before sharing it.

When reporting a problem, use **Copy problem report** and paste the result.

## Tests

`tests/run.sh` runs the installer against a fake Steam, Proton and network.

## Credits

- The haulmp-linux contributors, whose launch script this builds on
- Stormzwrld, Pagodah and the author of the HaulMP forum's Linux guide, who worked out the manual steps

## License

MIT, see [LICENSE](LICENSE). Launch logic derived from haulmp-linux.
