# encollab static site

Standalone marketing and download site for [encollab](https://github.com/encrypted-collaboration/encollab). It is plain HTML, CSS, and a small amount of vanilla JavaScript. There is no build step and no runtime backend.

The site first features a one-line installer for the visitor’s OS, detected with `navigator.userAgent`. The other platform can be revealed with a click.

Linux:

```bash
curl -fsSL https://encollab.cc/c | sh   # client install
curl -fsSL https://encollab.cc/s | sh   # server install
```

Windows PowerShell:

```powershell
irm https://encollab.cc/c.ps1 | iex   # client install
irm https://encollab.cc/s.ps1 | iex   # server install
```

Manual archive downloads remain available later on the page and at:

https://github.com/encrypted-collaboration/encollab/releases

The Linux installers are the extensionless files `c` and `s`. The Windows installers are `c.ps1` and `s.ps1`. Each script accepts only release tags matching `vX.Y` or `vX.Y.Z`, verifies `SHA256SUMS-client.txt` or `SHA256SUMS-server.txt`, and ignores drafts, prereleases, and suffixed tags such as `v1.2.3-dev`. Pin a release with `ENCOLLAB_VERSION=v0.1.0`.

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
| `c` | POSIX client installer served at `/c` |
| `s` | POSIX server installer served at `/s` |
| `c.ps1` | PowerShell client installer served at `/c.ps1` |
| `s.ps1` | PowerShell server installer served at `/s.ps1` |

Product claims on the site are taken from the public encollab repository: README, QUICKSTART, Cargo.toml, crates, web UI, deploy scripts, Dockerfiles, and the release workflow.
