#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dest=build/handoff/${1:?stage}
mkdir -p "$dest"
cp -R native persist "$dest/"
