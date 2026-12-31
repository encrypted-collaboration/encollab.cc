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

The POSIX installers are the extensionless files `c` and `s`. They install Linux x86_64 musl archives, and macOS Apple Silicon archives named `encollab-client-<tag>-aarch64-apple-darwin.tar.gz` or `encollab-server-<tag>-aarch64-apple-darwin.tar.gz` when those files are in the release. If a macOS archive is not published yet, the script exits with a message that points at GitHub Releases. The Windows installers are `c.ps1` and `s.ps1`. Each script accepts only release tags matching `vX.Y` or `vX.Y.Z`, verifies `SHA256SUMS-client.txt` or `SHA256SUMS-server.txt`, and ignores drafts, prereleases, and suffixed tags such as `v1.2.3-dev`. Pin a release with `ENCOLLAB_VERSION=v0.1.0`.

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

The [Rust updater](https://github.com/encrypted-collaboration/updater) is opt-in. Set `ENCOLLAB_UPDATER_SHA256` to the trusted lowercase SHA-256 of the platform's raw updater executable before running a managed installer. Obtain the digest independently from the release operator. The installers check that digest before running the bootstrap executable. Keep the variable unset until a keyed updater release and signed manifest are available.

```sh
export ENCOLLAB_UPDATER_SHA256='<trusted Linux digest>'
curl -fsSL https://encollab.cc/c | ENCOLLAB_PERSIST=systemd sh
# Or for the server
curl -fsSL https://encollab.cc/s | ENCOLLAB_SYSTEM_INSTALL=yes sh
```

```powershell
$env:ENCOLLAB_UPDATER_SHA256 = '<trusted Windows digest>'
$env:ENCOLLAB_PERSIST = 'task'
irm https://encollab.cc/c.ps1 | iex
# Or from an administrator shell for the server
$env:ENCOLLAB_SYSTEM_INSTALL = 'yes'
irm https://encollab.cc/s.ps1 | iex
```

The latest updater release must contain `encollab-updater-x86_64-linux-musl` and `encollab-updater-x86_64-windows.exe`. Publish the offline signer's output unchanged as `/up`. Never upload signing state. The initial app installation still uses the existing GitHub release checksum process.

Each managed product gets a separate stable-channel config and self-update entry. Linux uses encollab-client-update.timer under the user manager or encollab-server-update.timer under the system manager. Files live in ~/.local/share/encollab-client-update or /var/lib/encollab-server-update. Windows uses daily tasks encollab-client-update under the current user and encollab-server-update under SYSTEM, with directories of the same names under LocalAppData and Program Files respectively. Protect these directories and preserve config.toml.state. Existing configs are retained. Review the binary path after changing installation prefixes.

macOS, manual startup modes and installs with ENCOLLAB_VERSION set do not create update schedules. To pin an already managed install, first disable its existing timer or task. On Linux use `systemctl --user disable --now encollab-client-update.timer` or `sudo systemctl disable --now encollab-server-update.timer`. On Windows use Disable-ScheduledTask with the corresponding task name.
