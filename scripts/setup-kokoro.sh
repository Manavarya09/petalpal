#!/bin/zsh
# Installs Kokoro, the free open-source voice Petalpal can talk with (model: Apache-2.0, kokoro-onnx: MIT).
# Puts a Python 3.12 venv, the int8 model (88 MB) and the voice pack (26 MB) in
# ~/Library/Application Support/Petalpal/kokoro. Safe to re-run.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
HERE="$(cd "$(dirname "$0")" && pwd)"
DIR="$HOME/Library/Application Support/Petalpal/kokoro"
REL="https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0"
mkdir -p "$DIR" && cd "$DIR"

echo "• Python environment"
if [[ ! -x venv/bin/python ]]; then
  if command -v uv >/dev/null; then uv venv --quiet --python 3.12 venv
  elif PY=$(command -v python3.12 || command -v python3.13 || command -v python3.11); then "$PY" -m venv venv
  else echo "Need uv (brew install uv) or Python 3.10–3.13." >&2; exit 1; fi
fi
if command -v uv >/dev/null; then uv pip install --quiet --python venv/bin/python "kokoro-onnx>=0.4,<0.7"
else venv/bin/pip install --quiet "kokoro-onnx>=0.4,<0.7"; fi

fetch() { # name url
  if [[ ! -s "$1" ]]; then echo "• Downloading $1"; curl -fL --progress-bar -o "$1.part" "$2"; mv "$1.part" "$1"; fi
}
fetch kokoro.onnx "$REL/kokoro-v1.0.int8.onnx"
fetch voices.bin "$REL/voices-v1.0.bin"

cp "$HERE/kokoro_server.py" server.py
echo "✓ Kokoro is ready"
