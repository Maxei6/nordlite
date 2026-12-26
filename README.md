# NordLite

A tiny, unofficial NordVPN launcher for Windows. One window, one big button, nothing running in the background when the VPN is off. English and Italian.

> Not affiliated with, endorsed by or supported by Nord Security. NordVPN is their trademark. You need your own NordVPN subscription.

![NordLite](docs/screenshot.png)

## What it does

- Connects to the server NordVPN recommends, or to any country you search for
- Turning it off closes OpenVPN and the window
- Uses the official [OpenVPN](https://openvpn.net/community/) client and NordVPN's public configuration files
- A terminal version (`nord.ps1`) is included

## Install

Requires Windows 10/11 and winget.

1. Download or clone this repo into a folder you will keep.
2. Install OpenVPN by running the terminal version once, **as administrator**:
   `powershell -ExecutionPolicy Bypass -File .\nord.ps1`
3. Create the desktop shortcut:
   `powershell -ExecutionPolicy Bypass -File .\install.ps1` (add `-Lang en` or `-Lang it` to force a language)
4. On first connection paste your **service credentials** (not your account password): my.nordaccount.com > NordVPN > Manual setup.

The installer step sets the OpenVPN services to manual start and removes the OpenVPN GUI from Windows startup. If you already use OpenVPN, check that this suits you.

## Limitations and security

- No kill switch, ad blocking or NordLynx.
- The password is stored encrypted with Windows DPAPI. While connecting it is written to a temporary file, deleted right afterwards.
- The shortcut runs a script **as administrator**. Anyone or anything able to edit these files can gain administrator rights the next time you open it. Keep the folder where only you can write, or move it under `Program Files` and adjust the data paths.
- The app contacts `api.nordvpn.com` (server list and your public IP) and `downloads.nordcdn.com` (server configs).

## License

[MIT](LICENSE)

---

## Italiano

Launcher non ufficiale e minimale per NordVPN su Windows: una finestra, un pulsante, niente in background da spenta. La lingua segue quella di Windows (`-Lang it` per forzarla). L'installazione segue i passi qui sopra; servono le **service credentials** di NordVPN, non la password dell'account.
