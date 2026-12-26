# NordLite

A tiny, unofficial NordVPN launcher for Windows. One window, one big button, nothing running in the background when the VPN is off. English and Italian.

> Not affiliated with, endorsed by or supported by Nord Security. NordVPN is their trademark. You need your own NordVPN subscription.

![NordLite](docs/screenshot.png)

## Why

I wanted to keep using my NordVPN subscription, but the official app had a lot running in the background and kept causing connection problems for me. I only needed to turn the VPN on, pick a country and turn it off, so NordLite does just that.

## Official app vs NordLite

| | Official NordVPN app | NordLite |
|---|---|---|
| Background when off | Typically a service and the app | No OpenVPN process or service running |
| While connected | Several components | `openvpn.exe` (about 15 MB in one measurement), plus the window if left open |
| Protocols | NordLynx, OpenVPN and others | NordLynx or OpenVPN |
| Kill switch | Yes | Yes (NordLynx), plus per-app blocking |
| Ad and malware blocking | Yes | No |
| Specialty servers (P2P, Double VPN) | Yes | No |
| Location choice | Country and city | Country, city and server number |
| Interface | Many options | One button, a search box and a settings page |

The official app was not benchmarked here. If you need ad blocking or specialty servers, use it instead.

## What it does

- Connects to the fastest of NordVPN's recommended servers (ping + load), and tries the next one if it does not answer
- Pick a country, a city or a server number
- NordLynx (WireGuard) with an access token, OpenVPN otherwise
- Kill switch (NordLynx only) and per-app blocking with Windows Firewall rules, in Settings
- Connection quality and speed test
- Turning it off stops the VPN; a padlock sits next to the clock while it is on
- Uses the official [OpenVPN](https://openvpn.net/community/) client and NordVPN's public configuration files
- A terminal version (`nord.ps1`) is included

## Install

Requires Windows 10/11 and winget.

1. Download or clone this repo into a folder you will keep.
2. Install OpenVPN by running the terminal version once, **as administrator**:
   `powershell -ExecutionPolicy Bypass -File .\nord.ps1`
3. Create the desktop shortcut:
   `powershell -ExecutionPolicy Bypass -File .\install.ps1` (English by default; add `-Lang it` for Italian)
4. On first connection paste your **service credentials** (not your account password): my.nordaccount.com > NordVPN > Manual setup.

The installer step sets the OpenVPN services to manual start and removes the OpenVPN GUI from Windows startup. If you already use OpenVPN, check that this suits you.

## Limitations and security

- No ad blocking or specialty servers.
- Blocked apps stay blocked without the VPN even when NordLite is closed; remove them in Settings before deleting NordLite.
- Flags come from `flagcdn.com`, the speed test from `speed.cloudflare.com`.
- The service password and the NordLynx private key are stored encrypted with Windows DPAPI. While connecting they are written in clear text to a temporary file, deleted right afterwards. The access token is used once to fetch the key and is not saved.
- The terminal version (`nord.ps1`) only handles OpenVPN: do not use it while NordLynx is connected.
- The shortcut runs a script **as administrator**. Anyone or anything able to edit these files can gain administrator rights the next time you open it. Keep the folder where only you can write, or move it under `Program Files` and adjust the data paths.
- The app contacts `api.nordvpn.com` (server list and your public IP) and `downloads.nordcdn.com` (server configs).

## Terms of service

NordLite uses your own account and NordVPN's manual setup credentials, but it also calls endpoints on `api.nordvpn.com` that are not documented for third parties and may change. NordVPN's terms restrict automated access; check them and use this at your own risk.

## License

[MIT](LICENSE)

---

## Italiano

Launcher non ufficiale e minimale per NordVPN su Windows: una finestra, un pulsante, niente in background da spenta. L'interfaccia è in inglese: per l'italiano usa `install.ps1 -Lang it`, oppure crea accanto agli script un file `lang.txt` con scritto `it`. L'installazione segue i passi qui sopra; servono le **service credentials** di NordVPN, non la password dell'account.

**Perché:** volevo continuare a usare il mio abbonamento NordVPN, ma l'app ufficiale aveva molta roba in background e mi creava problemi di connessione. Mi bastava accendere, scegliere il paese e spegnere.

**Differenze:** da spenta non resta in esecuzione niente di OpenVPN e da accesa gira `openvpn.exe` (più la finestra, se aperta). Ha NordLynx, kill switch, blocco per singola app e scelta per città o numero di server. Mancano blocco pubblicità e malware e server specialistici. Se ti servono, usa l'app ufficiale.

**Termini di servizio:** usa il tuo account, ma chiama anche endpoint di `api.nordvpn.com` non documentati per terzi. I termini di NordVPN limitano l'accesso automatico: controllali, l'uso è a tuo rischio.
