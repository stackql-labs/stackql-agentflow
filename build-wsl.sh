#!/usr/bin/env bash
# Helper: build and test agentflow under the WSL toolchain.
# Run from the project root:  bash build-wsl.sh
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"

echo "== toolchain =="
gleam --version
erl -noshell -eval 'io:format("OTP ~s~n", [erlang:system_info(otp_release)]), halt().'

echo "== clean compiled artefacts and re-resolve dependencies =="
rm -rf build/dev
rm -f manifest.toml
gleam deps download

echo "== gleam test =="
gleam test
