# encollab static site

Standalone marketing and download site for [encollab](https://github.com/encrypted-collaboration/encollab). It is plain HTML, CSS, and a small amount of vanilla JavaScript. There is no build step and no runtime backend.

Every Download / Get Releases button points at:

https://github.com/encrypted-collaboration/encollab/releases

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

Product claims on the site are taken from the public encollab repository: README, QUICKSTART, Cargo.toml, crates, web UI, deploy scripts, Dockerfiles, and the release workflow.
