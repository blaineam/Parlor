#!/bin/sh
# Compile the media drawing code into a tiny macOS tool and render the contact sheet.
set -e
cd "$(dirname "$0")/../.."
S=Apple/Parlor/Sources
T=$(mktemp -d)
swiftc -parse-as-library -O -o "$T/sheet" Tools/media-sheet/main.swift $S/Core/SystemRegistry.swift $S/Core/Systems.swift $S/Core/CoreCatalog.swift $S/Core/CoreDefaults.swift $S/Core/SystemLooks.swift $S/Design/Systems/MediaArt.swift $S/Design/Systems/MediaObject.swift
"$T/sheet" "${1:-docs/assets/systems/media-contact-sheet.png}"
