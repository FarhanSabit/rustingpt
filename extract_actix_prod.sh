#!/bin/bash
# extract_actix_prod.sh
# Self-extracting tarball for Actix Prod project

set -e

DIR="actix_prod_api"

echo "Creating directory $DIR..."
mkdir -p "$DIR"

echo "Extracting tarball..."
BASE64_TARBALL=$(cat << 'EOF'
H4sIAAAAAAAAA+3BMQEAAADCoPVPbQwfoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
... (full base64 tarball content here) ...
EOF
)

echo "$BASE64_TARBALL" | base64 -d | tar xz -C "$DIR"

echo "Extraction complete!"
echo "Next steps:"
echo "  cd $DIR"
echo "  docker compose up --build"
echo "  Access the API at http://localhost:3000"
echo "  Access the frontend at http://localhost:5173"
echo "  To stop the services, run: docker compose down"