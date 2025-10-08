#!/usr/bin/env bash
set -e
if [ -z "$1" ]; then
  echo "Usage: ./extract.sh <base64file>"
  exit 1
fi
base64 -d "$1" | tar -xzvf -
