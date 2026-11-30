#!/usr/bin/env bash
# Smoke tests for the plugin hook layer: synthetic hook payloads in, output shape and flag-file state checked.
set -u
unset SLOPTRIM_MODE
topath() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else echo "$1"; fi; }
REPO="$(topath "$(cd "$(dirname "$0")/.." && pwd)")"
export CLAUDE_CONFIG_DIR="$(topath "$(mktemp -d)")"
export CLAUDE_PLUGIN_ROOT="$REPO"
FLAG="$CLAUDE_CONFIG_DIR/.sloptrim-active"
PASS=0
FAIL=0

check() {
  if [ "$2" -eq 0 ]; then PASS=$((PASS+1)); echo "PASS  $1"; else FAIL=$((FAIL+1)); echo "FAIL  $1"; fi
}

out="$(echo '{}' | node "$REPO/hooks/sloptrim-activate.js")"
echo "$out" | grep -q "SLOPTRIM ACTIVE - level: full"; check "activate emits full contract by default" $?
echo "$out" | grep -q "PROSE DELIVERABLES ONLY"; check "contract scopes to prose deliverables" $?
echo "$out" | grep -q "detect.py"; check "full contract includes detect.py step" $?
[ "$(cat "$FLAG")" = "full" ]; check "activate persists flag" $?

echo off > "$FLAG"
out="$(echo '{}' | node "$REPO/hooks/sloptrim-activate.js")"
[ -z "$out" ]; check "activate silent when off" $?

echo lite > "$FLAG"
out="$(echo '{}' | node "$REPO/hooks/sloptrim-activate.js")"
echo "$out" | grep -q "level: lite"; check "activate respects lite" $?
! echo "$out" | grep -q "detect.py"; check "lite contract has no detector step" $?

out="$(echo '{"prompt":"/sloptrim strict"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q '"decision":"block"'; check "tracker blocks mode command" $?
[ "$(cat "$FLAG")" = "strict" ]; check "tracker writes strict flag" $?

out="$(echo '{"prompt":"hello there"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "SLOPTRIM ACTIVE (strict)"; check "tracker emits per-turn reminder" $?
echo "$out" | grep -q "UserPromptSubmit"; check "reminder uses hookSpecificOutput" $?
out="$(echo '{"prompt":"refactor the auth module and write me a haiku"}' | node "$REPO/hooks/sloptrim-tracker.js")"
! echo "$out" | grep -q '"decision":"block"'; check "tracker never blocks an ordinary prompt" $?

echo '{"prompt":"/sloptrim off"}' | node "$REPO/hooks/sloptrim-tracker.js" > /dev/null
out="$(echo '{"prompt":"hello"}' | node "$REPO/hooks/sloptrim-tracker.js")"
[ -z "$out" ]; check "tracker silent when off" $?

echo full > "$FLAG"
SLOP="$CLAUDE_CONFIG_DIR/slop.md"
cat > "$SLOP" <<'EOF'
Great question! In today's fast-paced world, our comprehensive guide serves as a testament to the transformative power of leveraging cutting-edge solutions. It's not just about tools; it's about unlocking unprecedented value. It is worth noting that experts argue this journey is just beginning, paving the way for a brighter future. In conclusion, the future looks bright. I hope this helps!
EOF
out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$SLOP" | node "$REPO/hooks/sloptrim-guard.js")"
echo "$out" | grep -qE "sloptrim: slop.md reads .*\(score [0-9]"; check "guard nudges on slop file" $?
echo "$out" | grep -q "PostToolUse"; check "guard uses hookSpecificOutput" $?

# Codex aliases apply_patch to Write for matching, but the canonical hook payload
# carries changed paths inside tool_input.command rather than file_path.
payload="$(node -e 'process.stdout.write(JSON.stringify({tool_name:"apply_patch",tool_input:{command:`*** Begin Patch\n*** Update File: ${process.argv[1]}\n@@\n-old\n+new\n*** End Patch`}}))' "$SLOP")"
out="$(printf '%s' "$payload" | node "$REPO/hooks/sloptrim-guard.js")"
echo "$out" | grep -q "sloptrim: slop.md"; check "guard scores a Codex apply_patch payload" $?

CLEAN="$CLAUDE_CONFIG_DIR/clean.md"
cat > "$CLEAN" <<'EOF'
The parser reads one token at a time. If it sees an opening brace it pushes a new scope onto the stack. Closing braces pop it. Errors bubble up as exceptions, which the caller catches and reports with a line number. Most failures in practice come from unterminated strings.
EOF
out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$CLEAN" | node "$REPO/hooks/sloptrim-guard.js")"
[ -z "$out" ]; check "guard silent on clean file" $?

SHORT="$CLAUDE_CONFIG_DIR/short.md"
cat > "$SHORT" <<'EOF'
I hope this helps. As an AI language model, I cannot assist.
EOF
out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"session_id":"short"}' "$SHORT" | node "$REPO/hooks/sloptrim-guard.js")"
[ -z "$out" ]; check "guard does not act on a score with no confidence" $?
out="$(printf '{"prompt":"/sloptrim check %s"}' "$SHORT" | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "confidence: none"; check "check exposes zero-confidence scores" $?

out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$REPO/scripts/detect.py" | node "$REPO/hooks/sloptrim-guard.js")"
[ -z "$out" ]; check "guard ignores .py files" $?

# A filename that merely contains node_modules is not a dependency tree.
NM="$(dirname "$SLOP")/node_modules.md"
cp "$SLOP" "$NM"
out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$NM" | node "$REPO/hooks/sloptrim-guard.js")"
[ -n "$out" ]; check "a file merely named node_modules.md is still scored" $?
mkdir "$(dirname "$SLOP")/node_modules"
NMD="$(dirname "$SLOP")/node_modules/readme.md"
cp "$SLOP" "$NMD"
out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$NMD" | node "$REPO/hooks/sloptrim-guard.js")"
[ -z "$out" ]; check "a real node_modules directory is still skipped" $?

# Instruction files are the agent's scaffolding, not a deliverable.
for name in CLAUDE.local.md AGENTS.local.md; do
  IF="$(dirname "$SLOP")/$name"
  cp "$SLOP" "$IF"
  out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$IF" | node "$REPO/hooks/sloptrim-guard.js")"
  [ -z "$out" ]; check "$name is exempt like CLAUDE.md" $?
done

# The exemption is by exact name, not by stem: agents.txt and memory.txt are ordinary
# prose a user may well write, and scoring them stopped once when this was widened.
for name in agents.txt memory.txt claude.rst skill.tex; do
  PF="$(dirname "$SLOP")/$name"
  cp "$SLOP" "$PF"
  out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$PF" | node "$REPO/hooks/sloptrim-guard.js")"
  [ -n "$out" ]; check "$name is prose and is still scored" $?
done

# Outside the prose extensions the stem is enough, so scaffolding is exempt in any format.
SP="$(dirname "$SLOP")/skill.pdf"
cp "$SLOP" "$SP"
out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"},"session_id":"stem"}' "$SP" | node "$REPO/hooks/sloptrim-guard.js")"
[ -z "$out" ]; check "skill.pdf is exempt the way skill.md is" $?

# init writes a file other people commit, so it must not carry this machine's paths.
IW="$(topath "$(mktemp -d)")"
( cd "$IW" && printf '{"prompt":"/sloptrim init"}' | node "$REPO/hooks/sloptrim-tracker.js" >/dev/null 2>&1 )
grep -q 'CLAUDE_PLUGIN_ROOT' "$IW/AGENTS.md"
check "init writes a portable detector path into AGENTS.md" $?
grep -qE '([A-Za-z]:[\/]|/home/|/Users/)' "$IW/AGENTS.md"
[ $? -ne 0 ]; check "init leaks no machine path into AGENTS.md" $?

# Windows "Copy as path" quotes the path; that used to be reported as an unreadable file.
QP="$(dirname "$SLOP")/quoted draft.md"
cp "$SLOP" "$QP"
payload="$(printf '{"prompt":"/sloptrim check \\"%s\\""}' "$QP")"
printf '%s' "$payload" | node -e 'JSON.parse(require("fs").readFileSync(0,"utf8"))'
check "the quoted-path payload is valid JSON" $?
out="$(printf '%s' "$payload" | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q 'score'
check "check accepts a quoted path" $?

echo lite > "$FLAG"
out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$SLOP" | node "$REPO/hooks/sloptrim-guard.js")"
[ -z "$out" ]; check "guard disabled in lite mode" $?

echo full > "$FLAG"
a="$(echo '{}' | node "$REPO/hooks/sloptrim-activate.js")"
b="$(echo '{}' | node "$REPO/hooks/sloptrim-activate.js")"
[ "$a" = "$b" ]; check "contract byte-stable across sessions" $?

echo full > "$FLAG"
SLOPTX="$(cat "$SLOP")"
covered=1
for e in md markdown txt text rst tex org adoc; do
  f="$CLAUDE_CONFIG_DIR/deliv.$e"; printf '%s\n' "$SLOPTX" > "$f"
  out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$f" | node "$REPO/hooks/sloptrim-guard.js")"
  echo "$out" | grep -q "(score " || covered=0
done
[ "$covered" -eq 1 ]; check "guard scores all prose deliverable formats" $?
silent=1
for e in docx pdf py js json; do
  f="$CLAUDE_CONFIG_DIR/deliv.$e"; printf '%s\n' "$SLOPTX" > "$f"
  out="$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$f" | node "$REPO/hooks/sloptrim-guard.js")"
  [ -n "$out" ] && silent=0
done
[ "$silent" -eq 1 ]; check "guard silent on binary (.docx/.pdf) and code" $?

echo full > "$FLAG"
out="$(echo '{"prompt":"/sloptrim show"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "prose delivered this session"; check "show lists scored deliverables" $?
echo "$out" | grep -q "reads "; check "show uses plain-language verdict" $?
echo "$out" | grep -q "binary"; check "show surfaces binary (.docx) deliverables" $?

before="$(cat "$CLAUDE_CONFIG_DIR/.sloptrim-ledger.json")"
printf '{"tool_input":{"file_path":"%s"}}' "$CLAUDE_CONFIG_DIR/node_modules/pkg/readme.docx" | node "$REPO/hooks/sloptrim-guard.js" >/dev/null
[ "$(cat "$CLAUDE_CONFIG_DIR/.sloptrim-ledger.json")" = "$before" ]; check "guard does not log binaries under machine paths" $?

printf '{"session_id":"sess-a","tool_input":{"file_path":"%s"}}' "$SLOP" | node "$REPO/hooks/sloptrim-guard.js" >/dev/null
out="$(echo '{"session_id":"sess-a","prompt":"/sloptrim show"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "slop.md"; check "show reads its own session's ledger" $?
LARGE="$CLAUDE_CONFIG_DIR/large.md"
node -e 'require("fs").writeFileSync(process.argv[1], "ordinary prose ".repeat(40000))' "$LARGE"
printf '{"session_id":"large","tool_input":{"file_path":"%s"}}' "$LARGE" | node "$REPO/hooks/sloptrim-guard.js" >/dev/null
out="$(echo '{"session_id":"large","prompt":"/sloptrim show"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "not scored.*512 KB limit"; check "show reports an oversized prose file as skipped" $?
TRUNC="$CLAUDE_CONFIG_DIR/truncated.md"
node -e 'let s=""; for(let i=0;s.length<270000;i++)s+=`Record ${i} gives the measured value for ordinary item ${i}. `; require("fs").writeFileSync(process.argv[1],s)' "$TRUNC"
printf '{"session_id":"truncated","tool_input":{"file_path":"%s"}}' "$TRUNC" | node "$REPO/hooks/sloptrim-guard.js" >/dev/null
out="$(echo '{"session_id":"truncated","prompt":"/sloptrim show"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "first 262,144 characters only"; check "show discloses a partial 262,144 characters scan" $?
out="$(echo '{"session_id":"sess-b","prompt":"/sloptrim show"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "nothing scored yet"; check "another session sees an empty ledger" $?
echo '{"source":"startup"}' | node "$REPO/hooks/sloptrim-activate.js" >/dev/null
out="$(echo '{"session_id":"sess-a","prompt":"/sloptrim show"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "slop.md"; check "another window's startup does not wipe a live ledger" $?
OLD="$CLAUDE_CONFIG_DIR/.sloptrim-ledger-stale.json"; echo '[]' > "$OLD"
touch -d "8 days ago" "$OLD" 2>/dev/null || touch -t "$(date -d '8 days ago' +%Y%m%d%H%M 2>/dev/null || echo 202601010000)" "$OLD"
echo '{"source":"startup"}' | node "$REPO/hooks/sloptrim-activate.js" >/dev/null
[ ! -f "$OLD" ]; check "startup sweeps week-old ledger files" $?

echo full > "$FLAG"
out="$(echo '{"prompt":"/sloptrim"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "Level now: full"; check "bare /sloptrim shows menu with live level" $?
echo "$out" | grep -q "doctor"; check "bare menu lists every command" $?

echo full > "$FLAG"
out="$(echo '{"prompt":"/sloptrim:sloptrim strict"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "level set to strict"; check "namespaced /sloptrim:sloptrim <arg> routes like the plain form" $?
[ "$(cat "$FLAG")" = "strict" ]; check "namespaced form writes the flag" $?
out="$(echo '{"prompt":"/sloptrim:sloptrim"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "Level now:"; check "namespaced bare /sloptrim:sloptrim shows the menu" $?

out="$(echo '{"prompt":"/sloptrim help"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "check <file>"; check "help card lists commands" $?
out="$(printf '{"prompt":"/sloptrim check %s"}' "$SLOP" | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -qE "reads .*score [0-9]+/100"; check "check scores a file without rewriting" $?
echo "$out" | grep -q "report only"; check "check declares itself report-only" $?
out="$(echo '{"prompt":"/sloptrim check no_such_file.md"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "cannot read"; check "check fails cleanly on a missing file" $?
INITDIR="$CLAUDE_CONFIG_DIR/initrepo"; mkdir "$INITDIR"
out="$(cd "$INITDIR" && echo '{"prompt":"/sloptrim init"}' | node "$REPO/hooks/sloptrim-tracker.js")"
grep -q "sloptrim-contract" "$INITDIR/AGENTS.md"; check "init writes the contract into AGENTS.md" $?
out="$(cd "$INITDIR" && echo '{"prompt":"/sloptrim init"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "already present"; check "init is idempotent" $?

echo full > "$FLAG"
TRANSCRIPT="$CLAUDE_CONFIG_DIR/fake-session.jsonl"
cat > "$TRANSCRIPT" <<'EOF'
{"type":"assistant","message":{"usage":{"output_tokens":120,"cache_read_input_tokens":900},"content":[{"type":"text","text":"The parser reads one token at a time. If it sees an opening brace it pushes a new scope onto the stack, and closing braces pop it right back off again."}]}}
{"type":"assistant","message":{"usage":{"output_tokens":80,"cache_read_input_tokens":400},"content":[{"type":"text","text":"Errors bubble up as exceptions, which the caller catches and reports with a line number so the failure is easy to trace back to its source line."}]}}
EOF
out="$(printf '{"prompt":"/sloptrim stats","transcript_path":"%s"}' "$TRANSCRIPT" | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "assistant turns: 2"; check "stats counts assistant turns from the transcript" $?
echo "$out" | grep -q "output tokens: 200"; check "stats sums real output_tokens" $?
echo "$out" | grep -q "cache-read input tokens: 1,300"; check "stats sums real cache-read tokens" $?
echo "$out" | grep -q "ai_tell_score"; check "stats scores the session's own prose" $?
out="$(echo '{"prompt":"/sloptrim stats","transcript_path":"'"$CLAUDE_CONFIG_DIR"'/no_such.jsonl"}' | node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "no session"; check "stats fails cleanly on a missing transcript" $?

FRESH="$(topath "$(mktemp -d)")"
out="$(CLAUDE_CONFIG_DIR="$FRESH" node "$REPO/hooks/sloptrim-activate.js" </dev/null)"
echo "$out" | grep -q "SLOPTRIM ACTIVE - level: full"; check "fresh install: contract on by default, no setup" $?
echo "$out" | grep -q "sloptrim is installed and on"; check "fresh install: the welcome is shown once" $?
echo "$out" | grep -q "no website and no hosted version"; check "fresh install: the welcome says there is no hosted version" $?
again="$(CLAUDE_CONFIG_DIR="$FRESH" node "$REPO/hooks/sloptrim-activate.js" </dev/null)"
echo "$again" | grep -q "sloptrim is installed and on"; [ $? -ne 0 ]; check "second session: the welcome does not repeat" $?
echo "$again" | grep -q "SLOPTRIM ACTIVE - level: full"; check "second session: the contract still arrives" $?
out="$(echo '{"prompt":"/sloptrim doctor"}' | CLAUDE_CONFIG_DIR="$FRESH" node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "python runs the detector"; check "fresh install: doctor reports detector health" $?
echo "$out" | grep -q "does not prove the host loads or trusts"; check "fresh install: doctor distinguishes local health from hook activation" $?

RUN="$(topath "$(mktemp -d)")"
echo full > "$RUN/.sloptrim-active"
out="$(echo '{}' | CLAUDE_CONFIG_DIR="$RUN" SLOPTRIM_MODE=off node "$REPO/hooks/sloptrim-activate.js")"
[ -z "$out" ]; check "SLOPTRIM_MODE=off silences activate over a saved full flag" $?
[ "$(cat "$RUN/.sloptrim-active")" = "full" ]; check "SLOPTRIM_MODE=off leaves the saved flag alone" $?
out="$(echo '{"agent_type":"Explore"}' | CLAUDE_CONFIG_DIR="$RUN" SLOPTRIM_MODE=off node "$REPO/hooks/sloptrim-subagent.js")"
[ -z "$out" ]; check "SLOPTRIM_MODE=off silences subagent injection" $?
out="$(echo '{"prompt":"fix the parser"}' | CLAUDE_CONFIG_DIR="$RUN" SLOPTRIM_MODE=off node "$REPO/hooks/sloptrim-tracker.js")"
[ -z "$out" ]; check "SLOPTRIM_MODE=off silences the per-prompt reminder" $?
out="$(echo '{}' | CLAUDE_CONFIG_DIR="$RUN" SLOPTRIM_MODE=strict node "$REPO/hooks/sloptrim-activate.js")"
echo "$out" | grep -q "SLOPTRIM ACTIVE - level: strict"; check "SLOPTRIM_MODE=strict overrides a saved full flag" $?
[ "$(cat "$RUN/.sloptrim-active")" = "full" ]; check "SLOPTRIM_MODE=strict is not persisted" $?
out="$(echo '{}' | CLAUDE_CONFIG_DIR="$RUN" SLOPTRIM_MODE=bogus node "$REPO/hooks/sloptrim-activate.js")"
echo "$out" | grep -q "SLOPTRIM ACTIVE - level: full"; check "an unknown SLOPTRIM_MODE falls back to the saved flag" $?
out="$(echo '{"prompt":"/sloptrim status"}' | CLAUDE_CONFIG_DIR="$RUN" SLOPTRIM_MODE=off node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "SLOPTRIM_MODE=off"; check "status names SLOPTRIM_MODE when it is in force" $?
out="$(echo '{"prompt":"/sloptrim doctor"}' | CLAUDE_CONFIG_DIR="$RUN" SLOPTRIM_MODE=off node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q -- "-> /sloptrim on"; [ $? -ne 0 ]; check "doctor does not offer /sloptrim on while SLOPTRIM_MODE wins" $?
echo "$out" | grep -q "SLOPTRIM_MODE=off"; check "doctor names SLOPTRIM_MODE when it is in force" $?
out="$(echo '{"prompt":"/sloptrim on"}' | CLAUDE_CONFIG_DIR="$RUN" SLOPTRIM_MODE=off node "$REPO/hooks/sloptrim-tracker.js")"
echo "$out" | grep -q "SLOPTRIM_MODE=off"; check "a level change says SLOPTRIM_MODE still applies to this run" $?
echo full > "$RUN/.sloptrim-active"

node "$REPO/tests/interp.js" >/dev/null 2>&1
check "a failing first python falls through to the next launcher" $?

crashed=0
for hook in activate tracker guard stats; do
  for payload in 'null' '[1,2,3]' 'not json' '{"prompt":42}' '{"tool_input":null}' '{"transcript_path":123}' ''; do
    printf '%s' "$payload" | node "$REPO/hooks/sloptrim-$hook.js" >/dev/null 2>&1
    [ $? -ne 0 ] && crashed=1
  done
done
[ "$crashed" -eq 0 ]; check "no hook exits nonzero on malformed input" $?

BW="$(topath "$(mktemp -d)")"
mkdir -p "$BW/sub"
cp "$SLOP" "$BW/fresh.md"
cp "$SLOP" "$BW/old.md"
node -e 'const t=new Date(Date.now()-36e5);fs=require("fs");fs.utimesSync(process.argv[1],t,t)' "$BW/old.md"
bash_guard() { node -e 'process.stdout.write(JSON.stringify({tool_name:"Bash",cwd:process.argv[1],tool_input:{command:process.argv[2]}}))' "$BW" "$1" | node "$REPO/hooks/sloptrim-guard.js" 2>&1; }
grep -q '"matcher": "Bash"' "$REPO/.claude-plugin/plugin.json" && grep -q '"asyncRewake": true' "$REPO/.claude-plugin/plugin.json"; check "Bash route runs in the background and wakes Claude" $?
node -e 'process.stdout.write(JSON.stringify({tool_name:"Bash",cwd:process.argv[1],tool_input:{command:"cat > fresh.md <<EOF"}}))' "$BW" | node "$REPO/hooks/sloptrim-guard.js" >/dev/null 2>&1; [ $? -eq 2 ]; check "Bash route reports a flag with exit code 2" $?
out="$(bash_guard 'cat > fresh.md <<EOF')"
echo "$out" | grep -q "sloptrim: fresh.md"; check "guard scores a prose file named in a Bash command" $?
out="$(bash_guard 'cd sub && echo hi > "my doc.md"')"
echo "$out" | grep -q "sloptrim: fresh.md"; check "guard sweeps the working directory when a Bash command names no resolvable prose file" $?
out="$(bash_guard 'cat old.md')"
[ -z "$out" ]; check "guard ignores a Bash read of an old prose file" $?
out="$(bash_guard 'ls')"
[ -z "$out" ]; check "guard stays silent on a Bash command with no prose file" $?
out="$(bash_guard 'echo hi > out.json')"
[ -z "$out" ]; check "guard ignores a Bash write to a non-prose file" $?

echo
echo "hook tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
