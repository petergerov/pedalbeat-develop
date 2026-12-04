#!/usr/bin/env bash
# Publishes the website (docs/index.html, faq.html, privacy.html, 404.html, sitemap.xml, images/web/, Google's
# verification file) to the
# public repo petergerov/pedalbeat, into its docs/ folder (GitHub Pages: main / docs), with .nojekyll so Pages serves
# the files as they are: https://petergerov.github.io/pedalbeat/.
# Only the website: the developer docs in docs/ (rights.md, plans, marketing/) stay private.
#
# Usage: ./Tools/publish-site.sh ["commit message"]       (needs push access to the site repo)
#   SITE_REPO=petergerov/pedalbeat                        the repo (default)
#   SITE_DIR=docs                                         the folder Pages serves ("." for the repo's root)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SITE_REPO="${SITE_REPO:-petergerov/pedalbeat}"
SITE_DIR="${SITE_DIR:-docs}"
MESSAGE="${1:-Website update}"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

git clone -q "https://github.com/${SITE_REPO}.git" "${WORK}/site"
cd "${WORK}/site"
REPO_TOP="$(pwd)"
mkdir -p "${SITE_DIR}" && cd "${SITE_DIR}"
# The site's own files are replaced; anything else (README, CNAME) stays.
rm -rf index.html faq.html privacy.html 404.html sitemap.xml images/web google*.html
touch .nojekyll
mkdir -p images
cp "${ROOT}/docs/index.html" "${ROOT}/docs/faq.html" "${ROOT}/docs/privacy.html" "${ROOT}/docs/404.html" \
   "${ROOT}/docs/sitemap.xml" .
cp -R "${ROOT}/docs/images/web" images/web
find images -name .DS_Store -delete
# Google Search Console: the file must have the exact name its content names ("google-site-verification: <name>").
for f in "${ROOT}"/docs/google*.html; do
  [[ -f "$f" ]] || continue
  name="$(sed -n 's/^google-site-verification: *//p' "$f" | tr -d '[:space:]')"
  [[ -n "$name" ]] && cp "$f" "$name"
done

cd "${REPO_TOP}"
git add -A
if git diff --cached --quiet; then echo "The site is up to date."; exit 0; fi
git commit -q -m "${MESSAGE}"
git push -q origin HEAD
echo "Published $(git rev-parse --short HEAD) to https://github.com/${SITE_REPO} (https://petergerov.github.io/pedalbeat/ in a minute)"
