#!/usr/bin/env bash
# Run the complete generated CI module against real subprocesses and the
# original package, with deterministic documents supplied by a local CLI.
set -eu
source_dir=${1:?original MoonBit project}
generated=${2:?generated directory}
rust_env=${3:?path to the workspace rust-env launcher}
role=${4:?isolated rust-env role}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/original" "$tmp/src" "$tmp/fixture"
cp "$source_dir"/{moon.mod,moon.pkg,*.mbt,*.c} "$tmp/original/"
cmp "$source_dir/ci.mbt" "$tmp/original/ci.mbt"
cp "$(dirname "$0")/ci-probe.toml" "$tmp/Cargo.toml"
cat "$(dirname "$0")/json-support.rs" "$(dirname "$0")/ci-support.rs" "$generated/ci.rs" > "$tmp/src/main.rs"
cat > "$tmp/fixture/command" <<'SH'
#!/bin/sh
test "$*" = "ci --json --limit 10" || exit 3
test "$GIT_OPTIONAL_LOCKS" = 0 || exit 4
test "$GIT_TERMINAL_PROMPT" = 0 || exit 5
cat response.json
exit 1
SH
cat > "$tmp/fixture/suspend" <<'SH'
#!/bin/sh
echo "$$" > waiting.pid
exec sleep 15
SH
chmod +x "$tmp/fixture/command" "$tmp/fixture/suspend"
cat > "$tmp/fixture/response.json" <<'JSON'
{"command":"ci","read":true,"branch":"topic","commits":[{"sha":"abc123","workflows":[]}]}
JSON
export PROBE_ROOT="$tmp/fixture"
cat > "$tmp/original/comparison_wbtest.mbt" <<'MBT'
async test "CI refresh comparison" {
  let root = @env.get_env_var("PROBE_ROOT").unwrap()
  for tool in ["command", "absent"] {
    let runs = CiRuns::new()
    runs.refresh(root, root + "/" + tool)
    println("OBS " + runs.loading.to_string() + "|" + runs.branch + "|" + runs.commits.unwrap_or([]).length().to_string() + "|" + (runs.read_at > 0.0).to_string())
  }
}
MBT
(
    cd "$tmp/original"
    moon test --target native --filter 'CI refresh comparison' .
) > "$tmp/oracle"
grep '^OBS ' "$tmp/oracle" > "$tmp/moon"
test "$(wc -l < "$tmp/moon")" = 2
cat >> "$tmp/src/main.rs" <<'RS'
fn main() {
    let repo = std::env::var("PROBE_ROOT").unwrap();
    for tool in ["command", "absent"] {
        let mut runs = CiRuns::new(None);
        run(runs.refresh(repo.clone(), format!("{repo}/{tool}")));
        println!("OBS {}|{}|{}|{}", runs.loading, runs.branch, runs.commits.unwrap_or_default().len(), runs.read_at > 0.0);
    }
    // Cancel a live refresh after its second process has started.
    let mut runs = CiRuns::new(None);
    let mut task = Box::pin(runs.refresh(repo.clone(), format!("{repo}/suspend")));
    let waker = Waker::from(Arc::new(WakeThread(std::thread::current())));
    let mut cx = Context::from_waker(&waker);
    let marker = std::path::Path::new(&repo).join("waiting.pid");
    let start = Instant::now();
    while !marker.exists() {
        assert!(start.elapsed() < Duration::from_secs(5), "second process never started");
        assert!(task.as_mut().poll(&mut cx).is_pending());
        std::thread::park_timeout(Duration::from_millis(10));
    }
    drop(task);
    let pid = std::fs::read_to_string(marker).unwrap();
    let process = std::path::Path::new("/proc").join(pid.trim());
    while process.exists() {
        assert!(start.elapsed() < Duration::from_secs(6), "cancelled process was not reaped");
        std::thread::sleep(Duration::from_millis(10));
    }
    assert!(!runs.loading, "defer did not clear loading on cancellation");
}
RS
"$rust_env" "$role" "$tmp" -- cargo run --offline --quiet > "$tmp/rust"
diff -u "$tmp/moon" "$tmp/rust"
# Mutate only this private probe copy. Cancellation must expose a missing Drop.
sed 's/if let Some(action) = self.action.take() { action(self.target) }/drop(self.action.take());/' "$tmp/src/main.rs" > "$tmp/mutated.rs"
mv "$tmp/mutated.rs" "$tmp/src/main.rs"
rm "$tmp/fixture/waiting.pid"
if "$rust_env" "$role" "$tmp" -- cargo run --offline --quiet > "$tmp/mutant" 2>&1; then
    echo 'a cancelled refresh without cleanup unexpectedly passed' >&2
    exit 1
fi
grep -q 'defer did not clear loading on cancellation' "$tmp/mutant"
