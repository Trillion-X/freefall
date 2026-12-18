#!/bin/sh
# Builds the agent-cursor helper into build/agent-cursor (Swift, AppKit; no Xcode project).
set -e
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 -O -o build/agent-cursor \
  Sources/main.swift \
  Sources/CursorCompanion.swift \
  Sources/CursorBezier.swift \
  Sources/CursorSkin.swift \
  Sources/CursorVisibility.swift \
  Sources/CursorTrailOverlay.swift \
  Sources/AgentCursorGlyph.swift \
  Sources/CursorTint.swift \
  Sources/LocalizedRoot.swift
