#!/bin/bash
# Source patches for melonDS DS, applied to out-of-tree copies (usage: $0 core <melonds-ds-src> | $0 melonds <melonDS-src>).
# "core" runs before CMake configures, "melonds" after CMake has fetched the melonDS fork it builds against.
#   core:    never compile the "direct" Wi-Fi mode (libpcap on a wired interface, needs privileges and does not exist on iOS/tvOS):
#            Indirect mode (libslirp, userspace) is the only Wi-Fi mode, and needs no permission beyond outbound networking.
#            Upstream builds this configuration on platforms without libpcap, except that NetState::GetAdapters() names
#            melonDS::AdapterData and the libpcap flag formatter (a libpcap type) unconditionally; the later edits guard them.
set -euo pipefail
case "$1" in
  core)
    python3 -I - "$2" <<'PY'
import sys
root = sys.argv[1]
def edit(rel, old, new):
    p = root + "/" + rel; s = open(p).read()
    assert old in s, "melonds_ds patch: %s changed upstream" % rel
    open(p, "w").write(s.replace(old, new, 1))
edit("cmake/ConfigureFeatures.cmake", "if (ENABLE_NETWORKING AND (WIN32 OR UNIX) AND HAVE_DYNAMIC)", "if (FALSE) # Parlor: no direct (libpcap) Wi-Fi mode")
edit("src/libretro/net/net.hpp", "        [[nodiscard]] std::vector<melonDS::AdapterData> GetAdapters() const noexcept;",
     "#ifdef HAVE_NETWORKING_DIRECT_MODE\n        [[nodiscard]] std::vector<melonDS::AdapterData> GetAdapters() const noexcept;\n#endif")
edit("src/libretro/net/net.cpp", "vector<melonDS::AdapterData> MelonDsDs::NetState::GetAdapters() const noexcept\n{",
     "#ifdef HAVE_NETWORKING_DIRECT_MODE\nvector<melonDS::AdapterData> MelonDsDs::NetState::GetAdapters() const noexcept\n{")
edit("src/libretro/net/net.cpp", "    return {};\n}", "    return {};\n}\n#endif")
edit("src/libretro/net/net.cpp", "bool operator==(const melonDS::AdapterData& lhs, const melonDS::AdapterData& rhs)\n{", "#ifdef HAVE_NETWORKING_DIRECT_MODE\nbool operator==(const melonDS::AdapterData& lhs, const melonDS::AdapterData& rhs)\n{")
edit("src/libretro/net/net.cpp", "        strncmp(lhs.DeviceName, rhs.DeviceName, sizeof(lhs.DeviceName)) == 0\n    ;\n}", "        strncmp(lhs.DeviceName, rhs.DeviceName, sizeof(lhs.DeviceName)) == 0\n    ;\n}\n#endif")
edit("src/libretro/format.cpp", "auto fmt::formatter<MelonDsDs::FormattedPCapFlags>::format(", "#ifdef HAVE_NETWORKING_DIRECT_MODE\nauto fmt::formatter<MelonDsDs::FormattedPCapFlags>::format(")
edit("src/libretro/format.cpp", "    return formatter<decltype(flagNames)>::format(flagNames, ctx);\n}", "    return formatter<decltype(flagNames)>::format(flagNames, ctx);\n}\n#endif")
PY
    ;;
  melonds) : ;;
esac
