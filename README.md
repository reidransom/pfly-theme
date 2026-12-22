# pfly-theme

Reusable [Jigyll](https://github.com/reidransom/jigyll) theme for pFly websites and documentation, based on [Docside](https://github.com/reidransom/docside).

## Use the published theme

Any Jigyll site (Jigyll `1.19.0` or later) can use a published release without vendoring the theme:

1. **Install Jigyll** (for example in `mise.toml`):

   ```toml
   [tools]
   "github:reidransom/jigyll" = { version = "1.20.1", matching = "jigyll" }
   ```

2. **Pin `remote_theme` in `_config.yml`** (do not set both `theme` and `remote_theme`):

   ```yaml
   title: My Site
   baseurl: ""
   remote_theme: https://pkg.pfly.dev/reid/pfly-theme/v1.1.0/
   navigation:
     - label: Home
       link: /
     - label: Guide
       link: /guide.html
   exclude:
     - _site
   ```

3. **Available layouts:**
   - `default` — documentation pages with sidebar navigation, search, and TOC.
   - `splash` — documentation landing page (supports `hero` front matter).
   - `landing` — dark marketing/landing shell (`pfly.css`, optional `page.stylesheets`, `page.favicon`, `page.noindex`).
   - `brand` — editorial/brand doc layout built on `landing` (configurable via `site.theme_brand`: `home_url`, `home_label`, `logo`, `logo_alt`, `section_url`, `section_label`, `copyright`, `footer_url`, `footer_label`).
   - `not-found` — Docside-styled 404 page.

4. **Preview and build:**

   ```sh
   jigyll serve
   jigyll build                      # or: jigyll build --baseurl /docs
   ```

Jigyll caches `theme.tar.gz`, loads shared CSS, JS, fonts, and palettes from `pkg.pfly.dev`, and writes per-site `assets/search-data.json` and `assets/file-tree-icons.svg` locally. Files in a consumer repo's `_layouts/`, `_includes/`, `_sass/`, or `assets/` override the hosted theme. To upgrade or roll back, change `remote_theme`, restart `jigyll serve`, and rebuild.

## Develop and test

```sh
mise install
mise run test
mise exec -- jigyll serve -s docs
```

- Shared tokens and fonts live in `assets/pfly.css`. After editing `assets/pfly.css` or `_sass/`, rebuild the Docside stylesheet with `python tools/styles/build.py` (requires Dart Sass) and commit the generated assets.
- Upstream Docside updates can be merged from the `upstream` remote (`https://github.com/reidransom/docside.git`).

## Build and publish a release

Commit changes first — packaging exports `_layouts`, `_includes`, `_sass`, and `assets` directly from `HEAD`.

```sh
mise run test
mise run theme-build v1.1.0
(cd _releases/pfly-theme/v1.1.0 && sha256sum -c ../v1.1.0.sha256)
```

Publish with a standalone Dash API token in `TAKEOFF_API_TOKEN` (defaults to owner `reid`; override with `PFLY_THEME_OWNER`):

```sh
mise run theme-publish v1.1.0
```

`theme-publish` rebuilds from `HEAD`, verifies the candidate matches the tested build, publishes via `takeoff artifact publish reid/pfly-theme <version>` (writing `theme.tar.gz` last and verifying every public URL), and checks CORS headers. Published versions are immutable; publish fixes under a new version.

## Attribution

Retains upstream notices beside shipped third-party assets: Starlight (`assets/starlight-LICENSE`), Seti file icons (`assets/file-tree-icons-LICENSE`), Expressive Code (`assets/expressive-code-LICENSE`), Space Grotesk and IBM Plex Mono (`assets/fonts/*-OFL.txt`), and Basecoat (`assets/vendor/basecoat/LICENSE.md`). Search loads [MIT-licensed MiniSearch](https://github.com/lucaong/minisearch/blob/v7.2.0/LICENSE.txt) from jsDelivr.
