# better-brave-portable

**Brave Portable Updater** - a small, readable PowerShell script that installs and updates a **portable copy of Brave** on Windows. Pick Stable, Beta or Nightly with one key, choose from the 10 most recent versions, and keep your portable install complete and up to date.

> **Unofficial project.** Not affiliated with, endorsed by, or supported by Brave Software, Inc. "Brave" is a trademark of its owner. This script only downloads Brave's own release builds from the official [brave/brave-browser](https://github.com/brave/brave-browser/releases) GitHub releases.

<!-- Add a real screenshot of the menu here:  ![Menu](docs/screenshot.png) -->

## Features

- **One-key edition menu:** `0` Stable, `1` Beta, `2` Nightly. No Enter needed.
- **Recent versions list:** shows the 10 latest versions with release dates. Your installed version (or the latest, if yours isn't listed) is highlighted in yellow.
- **Pick any version:** press `0`-`9` for a listed version, `C` to type any version number, `R` to refresh the list, `Q` to quit.
- **Fast version lookup:** GitHub pages are fetched in parallel and the list is cached for 30 minutes.
- **File check and repair:** if your version is current, the script checks that every Brave file is present and re-downloads only what is missing.
- **Works in any folder:** paste it anywhere.
  - If `brave-portable.exe` ([Portapps](https://portapps.io/app/brave-portable/)) is in the folder, it updates that install (`app\`).
  - Otherwise it installs Brave into `Brave\` and keeps your profile in `Data\`.
- **Shortcut included:** creates `Brave Portable.lnk` in the folder (and `Start-Brave.bat` in standalone mode).
- **Safe process handling:** only closes the Brave running from *this* folder, never your normal Brave install.

## Requirements

- Windows 10 or 11 (64-bit)
- Windows PowerShell 5.1 (already included in Windows) or newer
- Internet connection
- No administrator rights needed

## Quick start

1. Download this repository (**Code → Download ZIP**) or a zip from the [Releases](https://github.com/opbesay/better-brave-portable/releases) page.
2. Copy `Update-Brave.ps1` and `Update-Brave.bat` into the folder where you want Brave to live.
3. Double-click **`Update-Brave.bat`**.
4. Press `0`, `1` or `2` to choose the edition, then pick a version.
5. Start Brave with **`Brave Portable.lnk`** (or `Start-Brave.bat` in standalone mode).

To update later, run `Update-Brave.bat` again.

## Command-line options

You can skip the menus by calling the script directly:

```powershell
# Latest-version menu for Stable (default menu)
powershell -ExecutionPolicy Bypass -File .\Update-Brave.ps1

# Skip the edition menu
powershell -ExecutionPolicy Bypass -File .\Update-Brave.ps1 -Edition stable

# Install an exact version
powershell -ExecutionPolicy Bypass -File .\Update-Brave.ps1 -Edition stable -Version 1.101.63

# Use another folder
powershell -ExecutionPolicy Bypass -File .\Update-Brave.ps1 -PortableRoot "D:\Apps\Brave"
```

| Option | Values | Description |
| --- | --- | --- |
| `-Edition` | `stable`, `beta`, `nightly` | Skip the edition menu |
| `-Version` | e.g. `1.101.63` | Install this exact version, skip the list |
| `-PortableRoot` | folder path | Install somewhere other than the script's folder |

## What it creates

| Path | Purpose |
| --- | --- |
| `Brave\` (standalone) or `app\` (Portapps) | Brave program files |
| `Data\` (standalone) | Your profile: bookmarks, settings, extensions |
| `Brave Portable.lnk` | Shortcut to start Brave |
| `Start-Brave.bat` (standalone) | Starts Brave with the portable profile |
| `.brave-manifest.txt` | List of installed files, used for the integrity check |
| `.brave-versions-<edition>.json` | 30-minute cache of the version list |

## Privacy and security

- **No telemetry.** The script collects nothing and sends nothing about you.
- **Network access:** it only contacts `api.github.com` (to list releases) and `github.com` (to download the official Brave zip).
- **No admin rights, no registry changes, nothing installed system-wide.** Temporary files go to `%TEMP%` and are deleted afterwards.
- **Read it yourself.** The whole project is one script. Please review `Update-Brave.ps1` before running it.
- **Known limitation:** the script does not currently verify a checksum or signature of the downloaded zip; it relies on HTTPS downloads from Brave's official GitHub releases.
- **Unsigned script:** Windows SmartScreen or antivirus software may show a warning for unsigned scripts. Inspect the code and download only from this repository's Releases.

## Notes and limitations

- Brave's built-in auto-updater does not work in a portable install, which is why this script exists.
- Choosing a version **older** than the one you have may not work with a newer profile. The script warns you.
- Beta and Nightly builds can be unstable.
- GitHub limits unauthenticated API requests (60 per hour). The 30-minute cache keeps normal use well below that.
- 64-bit Windows builds only (`win32-x64`).

## Uninstall

Close Brave and delete the folder. Nothing else on your system is changed.

## Troubleshooting

| Problem | What to try |
| --- | --- |
| Window closes instantly | Open the folder in File Explorer, type `cmd` in the address bar, and run the PowerShell command above to see the error. |
| "Cannot be loaded" / execution policy | Use `Update-Brave.bat`, or the command above with `-ExecutionPolicy Bypass`. |
| Version list fails | You may be rate-limited by GitHub. Wait a while, or reuse the saved list. |
| Brave opens with a blank profile | Start it from `Brave Portable.lnk` or `Start-Brave.bat`, not `brave.exe` directly. |
| Shortcut stopped working after moving the folder | Run `Update-Brave.bat` again to refresh it. |

## Credits

- [Portapps](https://portapps.io/app/brave-portable/) for the Windows portable Brave wrapper.
- [Chaython/Brave-Portable-Updater](https://github.com/Chaython/Brave-Portable-Updater) for the original idea of a script that updates a Portapps Brave install.
- [Brave Software](https://brave.com) for Brave.

## Contributing

[Issues](https://github.com/opbesay/better-brave-portable/issues) and pull requests are welcome. When reporting a problem, include your Windows version, the edition you chose, and the exact text shown in the window.

## License

[MIT](LICENSE)
