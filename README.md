# encollab static site

Standalone marketing and download site for [encollab](https://github.com/encrypted-collaboration/encollab). It is plain HTML, CSS, and a small amount of vanilla JavaScript. There is no build step and no runtime backend.

The site first features the Linux `curl | sh` installers:

```bash
curl -fsSL https://encollab.cc/c | sh   # client install
curl -fsSL https://encollab.cc/s | sh   # server install
```

Manual archive downloads remain available later on the page and at:

https://github.com/encrypted-collaboration/encollab/releases

Those URLs are the extensionless files `c` and `s` in this repository. Each script accepts only release tags matching `vX.Y` or `vX.Y.Z`, verifies `SHA256SUMS-client.txt` or `SHA256SUMS-server.txt`, and ignores drafts, prereleases, and suffixed tags such as `v1.2.3-dev`. Pin a release with `ENCOLLAB_VERSION=v0.1.0`.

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

Product claims on the site are taken from the public encollab repository: README, QUICKSTART, Cargo.toml, crates, web UI, deploy scripts, Dockerfiles, and the release workflow.
