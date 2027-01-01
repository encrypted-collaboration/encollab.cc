# encollab static site

Standalone marketing and download site for [encollab](https://github.com/encrypted-collaboration/encollab). It is plain HTML, CSS, and a small amount of vanilla JavaScript. There is no build step and no runtime backend.

The site first features a one-line installer for the visitor’s OS, detected with `navigator.userAgent`. Linux and macOS share the POSIX `curl | sh` commands. Windows uses PowerShell. The other command set can be revealed with a click.

Linux and macOS:

```bash
curl -fsSL https://encollab.cc/c | sh   # client install
curl -fsSL https://encollab.cc/s | sh   # server install
```

Windows PowerShell:

```powershell
irm https://encollab.cc/c.ps1 | iex   # client install
irm https://encollab.cc/s.ps1 | iex   # server install
```

On Windows Git Bash, the same `curl | sh` commands detect that environment and hand off to the PowerShell installers.

The server installers default `--bind` to `[::]:8443`, which listens on IPv4 and IPv6. `--bind` also accepts a comma-separated list such as `0.0.0.0:443,[::]:443`. Open TCP and UDP on the listen port: TCP carries HTTP/2 and UDP carries QUIC/HTTP/3.

Manual archive downloads remain available later on the page and at:

https://github.com/encrypted-collaboration/encollab/releases

The POSIX installers are the extensionless files `c` and `s`. They install Linux x86_64 musl archives, and macOS Apple Silicon archives named `encollab-client-<tag>-aarch64-apple-darwin.tar.gz` or `encollab-server-<tag>-aarch64-apple-darwin.tar.gz` when those files are in the release. If a macOS archive is not published yet, the script exits with a message that points at GitHub Releases. The Windows installers are `c.ps1` and `s.ps1`. Linux, Apple Silicon macOS and Windows use the signed stable channel by default. Explicit version pins retain the GitHub release checksum flow. Pin a release with `ENCOLLAB_VERSION=v0.1.0`.

`download/index.html` and `releases.html` redirect visitors to that same Releases page.

## Deploy

Copy the files in this repository (except `.git`) to any static host:

- GitHub Pages
- Cloudflare Pages
- Netlify
- nginx
- S3 / object storage
- any other static file server

Open `index.html` locally, or serve the folder:

```bash
python3 -m http.server 8000
```

Then visit `http://127.0.0.1:8000/`.

## Files

| File | Purpose |
|---|---|
| `index.html` | Main site |
| `styles.css` | Self-contained styling |
| `site.js` | Mobile nav and copy buttons |
| `favicon.svg` | Site icon |
| `download/index.html` | Redirect to GitHub Releases |
| `releases.html` | Redirect to GitHub Releases |
| `c` | POSIX client installer served at `/c` (Linux, macOS, Git Bash handoff) |
| `s` | POSIX server installer served at `/s` (Linux, macOS, Git Bash handoff) |
| `c.ps1` | PowerShell client installer served at `/c.ps1` |
| `s.ps1` | PowerShell server installer served at `/s.ps1` |

Product claims on the site are taken from the public encollab repository: README, QUICKSTART, Cargo.toml, crates, web UI, deploy scripts, Dockerfiles, and the release workflow.

## Signed daily updates

The [Rust updater](https://github.com/encrypted-collaboration/updater) is installed by default on unpinned Linux x86_64, Apple Silicon macOS and Windows x86_64 installations. No user-supplied digest is required. Linux needs jq or Python 3 to read the verified payload.

The scripts fetch the signed `https://encollab.cc/up` file and a fixed v0.1.2 verifier from GitHub. They check the verifier against a digest embedded in the installer before executing it. The verifier checks the LMS signature with the embedded production key. Only then do the scripts use the stable channel's URLs and hashes for the application archive and updater. If the updater matches the verifier, the same download is reused. Verification errors stop installation.

Set `ENCOLLAB_UPDATER=no` to skip installing the updater. This still verifies the app against the signed manifest. Manual installs place the updater next to the app as `encollab-updater` or `encollab-updater.exe` without scheduling it. To enable daily checks, choose systemd on Linux, launchd for the Mac client, or scheduled tasks on Windows.

On a Mac, the interactive client installer defaults to a login LaunchAgent. For noninteractive setup in a logged-in desktop session, run `curl -fsSL https://encollab.cc/c | ENCOLLAB_PERSIST=launchd sh`. The client and daily updater jobs are `cc.encollab.client` and `cc.encollab.client-update` in `~/Library/LaunchAgents`. The updater, config and state live under `~/Library/Application Support/encollab-client-update`. The Mac server runs manually as the current user. macOS uses plutil to read the signed payload, with jq or Python 3 as a fallback.

Publish the offline signer's output unchanged as `/up` alongside these scripts. Keep the pinned verifier release available. Never upload signing state.

Each managed product gets a separate stable-channel config and self-update entry. Linux uses encollab-client-update.timer under the user manager or encollab-server-update.timer under the system manager. Files live in ~/.local/share/encollab-client-update or /var/lib/encollab-server-update. Windows uses daily tasks encollab-client-update under the current user and encollab-server-update under SYSTEM, with directories of the same names under LocalAppData and Program Files respectively. Protect these directories and preserve config.toml.state. Existing configs are retained. Review the binary path after changing installation prefixes.

Manual startup modes and installs with ENCOLLAB_VERSION set do not create update schedules. To pin an already managed install, first disable its existing timer or task. On macOS use `launchctl bootout "gui/$(id -u)/cc.encollab.client-update"` and move its plist out of LaunchAgents. On Linux use `systemctl --user disable --now encollab-client-update.timer` or `sudo systemctl disable --now encollab-server-update.timer`. On Windows use Disable-ScheduledTask with the corresponding task name.
