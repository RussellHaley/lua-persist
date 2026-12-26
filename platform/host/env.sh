if [[ $(uname) == Darwin ]] && command -v brew >/dev/null; then
    export PKG_CONFIG_PATH="$(brew --prefix sqlite)/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
fi
