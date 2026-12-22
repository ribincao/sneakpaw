#!/bin/sh
# Build the film tool from the app's own sources and run it from the repo root.
set -e
cd "$(dirname "$0")/.."
mkdir -p build
if [ ! -x build/film ] || [ -n "$(find ./*.swift tools/film -name '*.swift' -newer build/film)" ]; then
  swiftc -O -swift-version 5 -o build/film cat-*.swift props.swift tools/film/*.swift
fi
exec build/film "$@"
