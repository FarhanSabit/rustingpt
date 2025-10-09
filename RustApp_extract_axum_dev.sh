#!/usr/bin/env bash
set -euo pipefail
OUT_DIR="RustApp_axum"
echo "Extracting Axum dev project to ./${OUT_DIR} ..."

mkdir -p "${OUT_DIR}"
tail -n +15 "$0" | base64 --decode | tar xz -C "${OUT_DIR}"

echo "Extraction complete. Project is in ./${OUT_DIR}"
echo "Next: cd ${OUT_DIR}, copy .env.example -> .env, start Docker Compose, run migrations, then cargo run."

exit 0

# Base64 tarball starts here
__TARBALL_BASE64_PLACEHOLDER__
