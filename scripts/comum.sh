# Variáveis comuns aos scripts (carregado com `source`, não roda sozinho).
#
# O build fica fora da pasta do projeto, que é sincronizada pelo iCloud:
# ~/Library/Caches/2Displays/build/<arch> (ou TWODISPLAYS_BUILD_DIR).

raiz="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cache="${TWODISPLAYS_BUILD_DIR:-$HOME/Library/Caches/2Displays/build}"

# Só com as Command Line Tools (sem Xcode), o Swift Build não acha sozinho o plugin de macros
# do Swift Testing, que fica em lib/swift/host/plugins/testing. Os mesmos flags vão em todo
# build arm64, para todos reaproveitarem o mesmo cache.
plugin_testes="$(dirname "$(xcrun -f swift)")/../lib/swift/host/plugins/testing"
flags_arm64=()
if [[ -d "$plugin_testes" ]]; then
  flags_arm64=(-Xswiftc -plugin-path -Xswiftc "$plugin_testes")
fi

# Onde o Swift Build põe os executáveis.
produtos_arm64="$cache/arm64/out/Products/Debug"
produtos_x86_64="$cache/x86_64/out/Products/Debug"
