#!/usr/bin/env bash
# Compile the original modules without editing generated Rust. Keep diagnostics
# next to each output for inspection even when another module fails.
set -eu
module=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
viewer=${1:?MoonBit source directory required}
root=${2:?fresh output directory required}
mkdir -- "$root"
root=$(cd "$root" && pwd -P)
mkdir -p "$root/crate/src/generated" "$root/cmd/view"
cp "$viewer"/{model,markdown,ci,git,github_home,operations}.mbt "$root/"
cp "$viewer/cmd/view/main.mbt" "$root/cmd/view/"
cd "$module"
moon build --target native --target-dir "$root/build" cmd/mbt2rs-project
tool="$root/build/native/debug/build/cmd/mbt2rs-project/mbt2rs-project.exe"
cd "$root"
cat > project.json <<'EOF'
{
  "crate_dir": "crate",
  "sources": [
    {"input": "model.mbt", "output": "model.rs"},
    {"input": "markdown.mbt", "output": "markdown.rs"},
    {"input": "ci.mbt", "output": "ci.rs"},
    {"input": "cmd/view/main.mbt", "output": "main.rs"}
  ],
  "interfaces": ["git.mbt", "github_home.mbt", "operations.mbt", "model.mbt"],
  "adapters": [],
  "check": []
}
EOF
"$tool" project.json
status=0
for name in model markdown ci main; do
    file="crate/src/generated/$name.rs"
    if ! rustc --edition 2024 --crate-type lib --emit metadata "$file" 2> "$file.log"; then
        status=1
    fi
    awk '/^\/\/ MoonBit declaration / { items++ }
         /^compile_error!/ { rejected++ }
         END { printf "%s: %d declarations, %d rejected\n", FILENAME, items, rejected }' "$file"
done
exit "$status"
