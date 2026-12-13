#!/usr/bin/env python3
"""Tests for subagent-poll-guard.py. Run: python3 hooks/test-subagent-poll-guard.py"""
import importlib.util, json, os, signal, subprocess, sys, tempfile, threading, time

HOOK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "subagent-poll-guard.py")
spec = importlib.util.spec_from_file_location("subagent_poll_guard", HOOK)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
decide = mod.decide
# A tool_use id that never appears costs the whole wait; rows run on a shorter one, and the rows
# whose line lands late run on the shipped default.
DEFAULT_WAIT = getattr(mod, "WAIT", None)
mod.WAIT = 0.5
# A wait with no deadline never returns: fail the suite instead of hanging it.
signal.signal(signal.SIGALRM, lambda *_: (print("FAIL suite: a decide() call did not return in 60 s", flush=True), os._exit(1)))
signal.alarm(60)

SUB = {"agent_id": "a1", "agent_type": "impl-opus"}


def sub(command, **extra):
    return {**SUB, "tool_input": {"command": command, **extra}}


# A Monitor call reaches the Bash-matched hook with a Bash-shaped payload (tool_name "Bash",
# measured 2026-12-11); its tool_use lands in the subagent's own transcript, at
# <transcript_path minus .jsonl>/subagents/agent-<agent_id>.jsonl, 0.3-0.6 s after the hook starts.
TMP = tempfile.TemporaryDirectory()
SESSION = os.path.join(TMP.name, "sess.jsonl")
os.makedirs(os.path.join(TMP.name, "sess", "subagents"))


def use_line(use_id, name):
    return json.dumps({"isSidechain": True, "agentId": "a1", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": use_id, "name": name, "input": {"command": "x"}}]}})


with open(os.path.join(TMP.name, "sess", "subagents", "agent-a1.jsonl"), "w") as f:
    f.write("\n".join([
        json.dumps({"type": "user", "message": {"role": "user", "content": "go"}}),
        use_line("toolu_MON", "Monitor"),
        use_line("toolu_BASH", "Bash"),
        use_line("toolu_LOWER", "monitor"),
        json.dumps({"message": {"role": "assistant", "content": [
            {"type": "tool_use", "id": "toolu_M2", "name": "Monitor"},
            {"type": "tool_use", "id": "toolu_B2", "name": "Bash"}]}}),
        '{"message": {"content": [{"type": "tool_use", "id": "toolu_BROKEN", "name": "Monitor"',
    ]) + "\n")
POLL = "until [ -f /x ] || [ $((n+=1)) -gt 3 ]; do sleep 1; done; echo LOOP-DONE"


def shaped(use_id, transcript=SESSION, **over):
    return {**SUB, "transcript_path": transcript, "tool_name": "Bash", "tool_use_id": use_id,
            "tool_input": {"command": POLL, "description": "d"}, **over}


cases = [
    ("until loop in a subagent is denied", sub("until [ -f out.txt ]; do sleep 5; done"), True),
    ("until grep poll is denied", sub('until grep -q "^rc=" log; do sleep 15; done; tail log'), True),
    ("while-sleep poll is denied", sub("while pgrep -f run-all.sh >/dev/null; do sleep 10; done"), True),
    ("until without sleep is allowed", sub("until make; do make clean; done"), False),
    ("plain test run is allowed", sub("bash tests/run-all.sh"), False),
    ("word until inside a string is allowed", sub("grep -n 'until' file.md; sleep 1"), False),
    ("main session is never touched", {"tool_input": {"command": "until [ -f x ]; do sleep 5; done"}}, False),
    ("backgrounded non-loop command is allowed", sub("npm run dev", run_in_background=True), False),
    ("backgrounded poll is still denied", sub("until [ -s f ]; do sleep 5; done", run_in_background=True), True),
    ("for-sleep poll is denied", sub("for i in 1 2 3; do test -s out && break; sleep 5; done"), True),
    ("statement before sleep in the body is denied", sub("until [ -s f ]; do :; sleep 5; done"), True),
    ("loop quoted inside bash -c is denied", sub("bash -c 'until [ -s f ]; do sleep 5; done'"), True),
    ("multi-line until loop is denied", sub("until [ -s f ]\ndo\n  sleep 5\ndone"), True),
    ("for loop without sleep is allowed", sub("for f in a b; do echo $f; done"), False),
    ("plain sleep with no loop is allowed", sub("sleep 5"), False),
    ("word sleep outside a loop is allowed", sub("grep -n sleep hooks/*.py"), False),
    ("sleep as an argument inside a loop is allowed", sub('for f in hooks/*.py; do grep -c sleep "$f"; done'), False),
    ("sleep after the loop ends is allowed", sub("for f in a b; do echo $f; done; sleep 1"), False),
    # The word `done` as an argument or inside a word does not close the body.
    ("done sentinel path is denied", sub("while true; do test -f out/done && break || sleep 5; done"), True),
    ("done sentinel suffix is denied", sub("while true; do [ -f build.done ] && break || sleep 5; done"), True),
    ("done in a quoted grep pattern is denied", sub("until [ -s f ]; do tail -1 log | grep -q 'All done' && break; sleep 10; done"), True),
    ("done inside a regex is denied", sub("for i in $(seq 30); do grep -q '^done$' st && break; sleep 10; done"), True),
    ("done as a variable is denied", sub('while [ "$done" != 1 ]; do check && done=1; sleep 5; done'), True),
    ("done as a compared value is denied", sub('while true; do status=$(cat s); [ "$status" = done ] && break; sleep 5; done'), True),
    ("done as an echo argument is denied", sub("until [ -s f ]; do echo done; sleep 5; done"), True),
    ("done as an argument before a redirect is denied", sub("until [ -s f ]; do echo done > log; sleep 5; done"), True),
    # Wrappers and paths keep sleep in command position.
    ("sleep behind timeout is denied", sub("until [ -s f ]; do timeout 5 sleep 1; done"), True),
    ("sleep behind sudo is denied", sub("until [ -s f ]; do sudo sleep 1; done"), True),
    ("sleep by absolute path is denied", sub("until [ -s f ]; do /bin/sleep 1; done"), True),
    ("arithmetic for loop is denied", sub("for ((i=0; i<30; i++)); do curl -sf localhost:8000 && break; sleep 2; done"), True),
    ("sleep as the while condition is denied", sub("while sleep 5; do pgrep -f run-all.sh || break; done"), True),
    ("bash -c behind a wrapper is denied", sub("timeout 900 bash -c 'until [ -s f ]; do sleep 5; done'"), True),
    # Shell options before or after -c, and their values, do not end the option walk.
    ("bash -o pipefail -c loop is denied", sub("bash -o pipefail -c 'until curl x; do sleep 1; done'"), True),
    ("bash -euo pipefail -c loop is denied", sub("bash -euo pipefail -c 'while true; do sleep 1; done'"), True),
    ("bash +o posix -c loop is denied", sub("bash +o posix -c 'while true; do sleep 1; done'"), True),
    ("bash +e -c loop is denied", sub("bash +e -c 'while true; do sleep 1; done'"), True),
    ("bash -O extglob -c loop is denied", sub("bash -O extglob -c 'while true; do sleep 1; done'"), True),
    ("bash --rcfile r -c loop is denied", sub("bash --rcfile r -c 'while true; do sleep 1; done'"), True),
    ("bash --init-file r -c loop is denied", sub("bash --init-file r -c 'while true; do sleep 1; done'"), True),
    ("zsh -o errexit -c loop is denied", sub("zsh -o errexit -c 'while true; do sleep 1; done'"), True),
    ("bash -c -o pipefail loop is denied", sub("bash -c -o pipefail 'while true; do sleep 1; done'"), True),
    # bash/sh: each o/O in a short cluster takes the next word, wherever it sits; a long option does not.
    ("bash -oe pipefail -c loop is denied", sub("bash -oe pipefail -c 'while true; do sleep 1; done'"), True),
    ("bash -eou pipefail -c loop is denied", sub("bash -eou pipefail -c 'while true; do sleep 1; done'"), True),
    ("bash -oO two values -c loop is denied", sub("bash -oO pipefail extglob -c 'while true; do sleep 1; done'"), True),
    ("sh -oO two values -c loop is denied", sub("sh -oO pipefail extglob -c 'while true; do sleep 1; done'"), True),
    ("zsh --bsdecho -c loop is denied", sub("zsh --bsdecho -c 'while true; do sleep 1; done'"), True),
    ("bash -c -- loop is denied", sub("bash -c -- 'while true; do sleep 1; done'"), True),
    ("bash +O extglob -c loop is denied", sub("bash +O extglob -c 'while true; do sleep 1; done'"), True),
    # zsh -O is CORRECT_ALL and takes no value; zsh --emulate takes one; zsh -o takes the next
    # word only when it ends the cluster, otherwise the rest of the word is its value.
    ("zsh -O -c loop is denied", sub("zsh -O -c 'while true; do sleep 1; done'"), True),
    ("zsh --emulate sh -c loop is denied", sub("zsh --emulate sh -c 'while true; do sleep 1; done'"), True),
    ("zsh -oerrexit -c loop is denied", sub("zsh -oerrexit -c 'while true; do sleep 1; done'"), True),
    ("zsh -eopipefail -c loop is denied", sub("zsh -eopipefail -c 'while true; do sleep 1; done'"), True),
    ("zsh -o name ending in o -c loop is denied", sub("zsh -oposixargzero -c 'while true; do sleep 1; done'"), True),
    ("bash -o pipefail -c without a loop is allowed", sub("bash -o pipefail -c 'echo hi; sleep 1'"), False),
    ("bash -o pipefail script with no -c is allowed", sub("bash -o pipefail 'while true; do sleep 1; done'"), False),
    ("bash --norc loop file with no -c is allowed", sub("bash --norc 'while true; do sleep 1; done'"), False),
    ("bash -c with no script is allowed", sub("bash -c"), False),
    ("sh -lc cluster loop is denied", sub("sh -lc 'while true; do sleep 1; done'"), True),
    ("bash -c sleep inside an outer loop is denied", sub("until [ -s f ]; do bash -c 'sleep 1'; done"), True),
    ("wrapper option value is not the command", sub("until [ -s f ]; do timeout -s KILL 5 sleep 1; done"), True),
    # A backslash-newline is a blank, not part of a word.
    ("sleep after a line continuation is denied", sub("until curl -sf x; do \\\n  sleep 2; \\\ndone"), True),
    ("sleep after or-continuation is denied", sub("while true; do test -f x && break || \\\n  sleep 5; done"), True),
    ("line-continued loop then sleep after done is allowed", sub("for f in a b; do \\\n  echo $f; \\\ndone\nsleep 2"), False),
    # `}` and `fi` keep command position, so a `done` right after them closes the loop.
    ("done after a brace group closes the loop", sub("for f in a; do { echo $f; } done; sleep 5"), False),
    ("done after fi closes the loop", sub("until x; do if y; then :; fi done; sleep 5"), False),
    # Loop words or sleep inside arguments, comments and other names are not commands.
    ("poll shape in a grep pattern is allowed", sub("for f in t/*.jsonl; do grep -c '; sleep' \"$f\"; done"), False),
    ("poll alternation in a grep pattern is allowed", sub("for f in t/*.jsonl; do grep -cE 'do sleep|; sleep' \"$f\"; done"), False),
    ("and-sleep in a double-quoted pattern is allowed", sub('for f in t/*.jsonl; do cat "$f" | grep -c "&& sleep"; done'), False),
    ("sleep in a comment is allowed", sub("for f in a b; do echo $f; # then sleep\ndone"), False),
    ("sleep.sh is not sleep", sub("for f in a b; do x=1; sleep.sh; done"), False),
    ("loop words in a commit message are allowed", sub('git commit -m "feat(hooks): poll guard denies `for ...; do ...; sleep` loops"'), False),
    ("loop words in a single-quoted message are allowed", sub("git commit -m 'while waiting; do sleep work'"), False),
    ("hash inside a word is not a comment", sub("for x in a b; do echo ${#x}; done; sleep 5"), False),
    ("quoted until then sleep is allowed", sub("grep -c 'until' log; sleep 5"), False),
    # BL-942: an empty-body wait loop spins a CPU core; only `:`, `true` and `wait` count as empty.
    ("incident empty until loop is denied", sub('until grep -q "ran [0-9]* tests\\|ran " /tmp/x.output 2>/dev/null; do :; done; tail -5 /tmp/x.output'), True),
    ("empty until loop inside bash -c is denied", sub("bash -c 'until grep -q \"ran \" /tmp/x.output 2>/dev/null; do :; done; tail -5 /tmp/x.output'"), True),
    ("while ! test with true body is denied", sub("while ! test -f /tmp/done; do true; done"), True),
    ("until with wait body is denied", sub("until [ -s f ]; do wait; done"), True),
    ("truly empty body is denied", sub("until [ -s f ]; do\ndone"), True),
    ("several no-op statements are denied", sub("until [ -s f ]; do :; true; wait; done"), True),
    ("empty loop after another command is denied", sub("echo start; while ! test -f x; do :; done"), True),
    ("empty loop in an outer loop body is denied", sub("for i in 1 2; do until [ -s f ]; do :; done; done"), True),
    ("empty until right after a while read loop is denied", sub("while read l; do echo $l; done < f; until [ -s f ]; do :; done"), True),
    ("empty loop inside a nested real loop is denied", sub("until make; do while [ -s f ]; do :; done; echo retry; done"), True),
    ("while read loop is allowed", sub('while read l; do echo "$l"; done < f'), False),
    ("until loop with a real body is allowed", sub("until make; do echo retry; done"), False),
    ("for loop with a no-op body is allowed", sub("for i in 1 2 3; do :; done"), False),
    ("outer loop with real body and no-op for is allowed", sub("while read l; do for i in 1; do :; done; done < f"), False),
    ("no-op after real command in body is allowed", sub("until make; do make clean; :; done"), False),
    ("empty loop in the main session is allowed", {"tool_input": {"command": "until grep -q x f; do :; done; tail f"}}, False),
    ("empty loop under Monitor is allowed", {**SUB, "tool_name": "Monitor", "tool_input": {"command": "until grep -q x f; do :; done"}}, False),
    ("words true and wait as arguments are allowed", sub("until make; do echo true wait; done"), False),
    ("colon in a quoted string is allowed", sub("echo 'until x; do :; done'"), False),
    ("assignment-only body named true is allowed", sub("until x; do true=1; done"), False),
    ("assignment before a command in the body is allowed", sub("until make; do true=1 make; done"), False),
    # An assignment is a real statement of the body (decision of 2026-12-06).
    ("parameter-expansion assignment body is allowed", sub("while [[ $P == //* ]]; do P=${P#/}; done"), False),
    ("command-substitution assignment body is allowed", sub('until [ -n "$o" ]; do o="$(curl -s x)"; done'), False),
    ("assignment body of a while read is allowed", sub("while read -r l; do last=$l; done < f"), False),
    ("backtick assignment body is allowed", sub('until [ $i -ge 3 ]; do i="`expr $i + 1`"; done'), False),
    # A while whose condition starts with read ends at EOF, so a no-op body does not spin.
    ("piped while read with no-op body is allowed", sub("cmd | while read _; do :; done"), False),
    ("while read from a file with no-op body is allowed", sub("while read l; do :; done < f"), False),
    ("while IFS= read with no-op body is allowed", sub("while IFS= read -r l; do :; done < f"), False),
    ("until read is not exempt", sub("until read l; do :; done"), True),
    ("while ! read is not exempt", sub("while ! read -r l < f; do :; done"), True),
    ("while ! read from stdin is not exempt", sub("while ! read l; do :; done"), True),
    ("empty while followed by a read command is denied", sub("while ! test -f x; do :; done; read l"), True),
    # Bodies that wrap only no-ops, and where the loop sits.
    ("brace-group no-op body is denied", sub("until [ -s f ]; do { :; }; done"), True),
    ("subshell no-op body is denied", sub("until [ -s f ]; do ( : ); done"), True),
    ("if with no-op branches body is denied", sub("until [ -s f ]; do if :; then :; fi; done"), True),
    ("/bin/true body is denied", sub("until [ -s f ]; do /bin/true; done"), True),
    ("stray done before an empty loop is denied", sub("done; until [ -s f ]; do :; done"), True),
    # Heredoc bodies are read as shell (declared limit): prose quoting the shape is denied.
    ("heredoc prose quoting an empty loop is denied (declared limit)", sub("cat >> x.md <<'EOF'\nuse `until x; do :; done` never\nEOF"), True),
    ("python while inside a heredoc closed by a later done is allowed", sub("for f in a; do\npython3 - <<'EOF'\nwhile i<n: i+=1\nEOF\ndone"), False),
    # BL-942: `tail -f X | grep -m1 P` never ends once grep has matched (tail gets no SIGPIPE until
    # it writes again), and a bare follow never ends at all. Only a `timeout` in front of tail bounds it.
    ("incident tail -f | grep -m1 wait is denied", sub("tail -f scratchpad/full.out | grep -m1 -E '^[0-9]+ passed'; tail -3 scratchpad/full.out"), True),
    ("backgrounded tail -f | grep -m1 wait is denied", sub("tail -f full.out | grep -m1 passed", run_in_background=True), True),
    ("bare tail -f is denied", sub("tail -f server.log"), True),
    ("tail -F is denied", sub("tail -F server.log"), True),
    ("tail --follow is denied", sub("tail --follow server.log"), True),
    ("tail --follow=name is denied", sub("tail --follow=name server.log"), True),
    ("tail -fn5 cluster is denied", sub("tail -fn5 server.log"), True),
    ("tail -n5 -f is denied", sub("tail -n5 -f server.log"), True),
    ("tail -n 40 -f is denied", sub("tail -n 40 -f server.log"), True),
    ("tail -qf cluster is denied", sub("tail -qf a.log b.log"), True),
    ("obsolete tail -5f is denied", sub("tail -5f server.log"), True),
    ("quoted follow option is denied", sub("tail '-f' server.log"), True),
    ("tail by absolute path is denied", sub("/usr/bin/tail -f server.log"), True),
    ("tail -f behind nohup is denied", sub("nohup tail -f server.log > copy.log &"), True),
    ("tail -f inside bash -c is denied", sub("bash -c 'tail -f out | grep -m1 ready'"), True),
    ("timeout on grep does not bound tail -f", sub("tail -f out | timeout 30 grep -m1 ready"), True),
    ("timeout does not carry past a separator", sub("timeout 30 grep -q x f; tail -f out | grep -m1 ready"), True),
    ("timeout does not carry past a separator inside bash -c", sub("timeout 60 bash -c 'echo hi; tail -f out | grep -m1 ready'"), True),
    # BL-966: stdbuf, sudo and xargs run their command like nohup does; tail behind them still follows.
    ("stdbuf -oL tail -f | grep -m1 is denied", sub("stdbuf -oL tail -f x.log | grep -m1 ok"), True),
    ("sudo tail -f is denied", sub("sudo tail -f f"), True),
    ("xargs tail -f is denied", sub("xargs tail -f < files.txt"), True),
    # Each wrapper has its own value options: a flag that takes no value there leaves tail the command.
    ("sudo -n tail -f is denied", sub("sudo -n tail -f x"), True),
    ("sudo -k tail -f is denied", sub("sudo -k tail -f x"), True),
    ("sudo -s tail -f is denied", sub("sudo -s tail -f x"), True),
    ("xargs -o tail -f is denied", sub("xargs -o tail -f x"), True),
    ("time -o FILE tail -f is denied", sub("time -o t.txt tail -f x"), True),
    ("stdbuf -oL python | tee is allowed", sub("stdbuf -oL python run.py | tee out.log"), False),
    ("stdbuf -oL tail -n 50 is allowed", sub("stdbuf -oL tail -n 50 x.log"), False),
    ("xargs grep -l is allowed", sub("find . | xargs grep -l foo"), False),
    ("xargs -I {} wc -l is allowed", sub("git ls-files | xargs -I {} wc -l {}"), False),
    ("sudo -u postgres psql is allowed", sub("sudo -u postgres psql -c 'select 1'"), False),
    # A timeout in front of `bash -c` does not carry into the script (declared over-deny): the script
    # can background tail past the timeout, and --foreground spares the command's children.
    ("timeout over bash -c tail -f | grep -m1 is denied (declared over-deny)", sub('timeout 60 bash -c "tail -f x.log | grep -m1 done"'), True),
    ("timeout over bash -c nohup tail -f & is denied", sub("timeout 60 bash -c 'nohup tail -f server.log > copy.log &'"), True),
    ("timeout over bash -c tail -f > file & is denied", sub("timeout 60 bash -c 'tail -f x > copy.log &'"), True),
    ("timeout over bash -c tail -f | grep & is denied", sub("timeout 60 bash -c 'tail -f x | grep -m1 y &'"), True),
    ("timeout over bash -c tail -f & wait is denied", sub("timeout 60 bash -c 'tail -f x & wait'"), True),
    ("timeout --foreground over bash -c is denied", sub("timeout --foreground 60 bash -c 'tail -f x | grep -m1 y'"), True),
    ("timeout --foreground tail -f is allowed", sub("timeout --foreground 60 tail -f x"), False),
    # --pid does not bound tail: it waits on a process the delegate did not start, for as long as it runs.
    ("tail --pid -f is denied", sub("tail --pid=1234 -f x.log"), True),
    ("tail -f --pid with a separate value is denied", sub("tail -f --pid 1234 x.log"), True),
    ("timeout tail --pid -f is allowed", sub("timeout 60 tail --pid=1234 -f x.log"), False),
    ("tail -f in the main session is allowed", {"tool_input": {"command": "tail -f out | grep -m1 ready"}}, False),
    ("tail -f under Monitor is allowed", {**SUB, "tool_name": "Monitor", "tool_input": {"command": "tail -f out | grep --line-buffered ERROR"}}, False),
    ("timeout tail -f | grep -m1 is allowed", sub("timeout 30 tail -f out | grep -m1 ready"), False),
    ("timeout -s KILL tail -F is allowed", sub("timeout -s KILL 60 tail -F out"), False),
    ("timeout --signal=KILL tail -f is allowed", sub("timeout --signal=KILL 60 tail -f out"), False),
    ("tail -n 40 of a file named with f is allowed", sub("tail -n 40 full.out"), False),
    ("follow option after the tail pipeline ends is allowed", sub("tail -n 40 out | grep -f patterns.txt"), False),
    ("tail -5 is allowed", sub("tail -5 out"), False),
    ("tail -c 100 is allowed", sub("tail -c 100 out"), False),
    ("tail -n +2 is allowed", sub("tail -n +2 out.csv"), False),
    ("bare tail and tail - are allowed", sub("tail; tail - < out"), False),
    ("tail --FOLLOW wrong case is allowed", sub("tail --FOLLOW out"), False),
    ("tail --follower is allowed", sub("tail --follower out"), False),
    ("grep -f patterns is allowed", sub("grep -f patterns.txt out"), False),
    ("tail -f in an echo string is allowed", sub('echo "tail -f out"'), False),
    ("tail -f as arguments is allowed", sub("echo tail -f out"), False),
    ("tail -f in a grep pattern is allowed", sub("grep -n 'tail -f' notes.md"), False),
    ("tail -f in a comment is allowed", sub("tail -n 5 out # not tail -f out"), False),
    ("tail -f in a commit message is allowed", sub('git commit -m "fix(hooks): deny tail -f waits"'), False),
    ("tail.sh -f is not tail", sub("./tail.sh -f out"), False),
    # Heredoc bodies are read as shell (declared limit): prose that names `tail -f` is denied too;
    # a delegate writes such prose with the Write tool. F1-F4 are bypasses a body skip opened.
    ("heredoc prose naming tail -f is denied (declared limit)", sub("cat > r.md <<'EOF'\nLeftover: one `tail -f` (pid 66631) from my wait.\nEOF"), True),
    ("F1 tail -f after a <<- EOF heredoc (space) is denied", sub("cat <<- EOF > r.md\n\tx\n\tEOF\ntail -f out | grep -m1 x"), True),
    ("F2 tail -f after a heredoc whose last line ends in a backslash is denied", sub("cat > run.sh <<'EOF'\npython x \\\nEOF\ntail -f out | grep -m1 ready"), True),
    ("F3 tail -f after an arithmetic shift in $(( )) is denied", sub("echo $((1<<2))\ntail -f out | grep -m1 ready"), True),
    ("F3 tail -f after an arithmetic shift in (( )) is denied", sub("(( n = 1 << 3 ))\ntail -f out | grep -m1 ready"), True),
    ("F4 tail -f in a heredoc body fed to bash is denied", sub("bash <<'EOF'\ntail -f out | grep -m1 ready\nEOF"), True),
    # Claude Code also runs the Bash-matched hook for Monitor, which is notification-based (BL-907).
    ("Monitor poll in a subagent is allowed",
     {**SUB, "tool_name": "Monitor", "tool_input": {"command": "until grep -q done f; do sleep 2; done"}}, False),
    ("Bash poll with tool_name set is denied",
     {**SUB, "tool_name": "Bash", "tool_input": {"command": "until grep -q done f; do sleep 2; done"}}, True),
    # ...but with a Bash-shaped payload; the subagent's transcript tells the two apart. Anything
    # missing, unreadable or not found is judged as Bash (fail closed).
    ("Bash-shaped payload whose tool_use is Monitor is allowed", shaped("toolu_MON"), False),
    ("Bash-shaped payload whose tool_use is Bash is denied", shaped("toolu_BASH"), True),
    ("tool_use named monitor (wrong case) is denied", shaped("toolu_LOWER"), True),
    ("Bash call sharing a message with a Monitor call is denied", shaped("toolu_B2"), True),
    ("Monitor call sharing a message with a Bash call is allowed", shaped("toolu_M2"), False),
    ("tool_use id not in the transcript is denied", shaped("toolu_NONE"), True),
    ("malformed transcript line holding the id is denied", shaped("toolu_BROKEN"), True),
    ("missing agent transcript is denied", shaped("toolu_MON", os.path.join(TMP.name, "other.jsonl")), True),
    ("payload without tool_use_id is denied", {k: v for k, v in shaped("toolu_MON").items() if k != "tool_use_id"}, True),
    ("Monitor id under another agent_id is denied", shaped("toolu_MON", agent_id="a2"), True),
    ("Bash-shaped Monitor payload in the main session is untouched",
     {k: v for k, v in shaped("toolu_BASH").items() if k != "agent_id"}, False),
]
# Every value option of the BL-966 wrappers takes the next word, so tail after it is still the command.
cases += [(f"{w} {o} V tail -f is denied", sub(f"{w} {o} V tail -f x.log"), True) for w, opts in {
    "stdbuf": "-i -o -e", "sudo": "-u -g -h -p -C -D -r -t -U", "xargs": "-d -a -E -I -J -L -n -P -R -s -S"}.items()
    for o in opts.split()]

R = mod.REASON
rows = [(n, lambda d=d, w=w: ((decide(d) is not None) == w, f"want deny={w}")) for n, d, w in cases]

# Parity with main: every row main's guard denies must still be denied, so a change that
# opens a bypass main closed fails here even when the row's own expectation was edited.
shown = subprocess.run(["git", "-C", os.path.dirname(HOOK), "show", "main:hooks/subagent-poll-guard.py"],
                       capture_output=True, text=True)
if shown.returncode:
    print(f"SKIP main parity: git show main failed: {shown.stderr.strip()}")
else:
    main_guard = {"__name__": "main_guard"}
    exec(compile(shown.stdout, "main:hooks/subagent-poll-guard.py", "exec"), main_guard)
    # Parity covers every row main denies except the two whose transcript records a Monitor call:
    # those are the bypass added on purpose; the transcript rows that must still refuse keep parity.
    rows += [(f"main parity: {n}", lambda d=d: (decide(d) is not None, "main denies, now allowed"))
             for n, d, _ in cases if d.get("tool_name", "Bash") == "Bash"
             and d.get("tool_use_id") not in {"toolu_MON", "toolu_M2"}
             and main_guard["decide"](d)]
rows += [
    ("REASON holds 'Never poll'", lambda: ("Never poll" in R, "missing")),
    ("REASON holds 'running in the background'", lambda: ("running in the background" in R, "missing")),
    ("REASON does not say 'end your turn'", lambda: ("end your turn" not in R, "present: kills a foreground run")),
    ("REASON does not say 'a timeout that covers it'", lambda: ("a timeout that covers it" not in R, "present")),
    # BL-908: the reason names a route that exists in every launch mode. The Bash timeout
    # parameter does; Monitor is in only some roster agents' tool lists, so it is named only on a
    # condition, and a bounded loop is refused too (owner 2026-11-08: no exemption).
    ("REASON names the Bash tool's timeout parameter", lambda: ("timeout parameter" in R, "missing")),
    ("REASON names Monitor only on its tool-list condition",
     lambda: (R.count("Monitor") == 1 and "Monitor tool, if your tool list has it" in R, "unconditional or absent")),
    ("REASON says a bounded loop is refused too", lambda: ("even a short, bounded one" in R, "missing")),
    ("REASON names tail -f and the closing-line read instead",
     lambda: ("`tail -f`" in R and "closing line" in R, "missing")),
    ("REASON says macOS has no timeout", lambda: ("macOS has no `timeout`" in R, "missing")),
    # A delegate's own backgrounded command waits for its notification; "check once and
    # report" is only for a condition it did not start, so it must not read as overriding.
    ("REASON scopes 'check once' to what the delegate did not start",
     lambda: ("other than a command you started" in R
              and R.index("running in the background") < R.index("check once"), "unscoped or reordered")),
]


def lands_late(agent, writes, use_id="toolu_LATE"):
    """decide() on the shipped wait while timers write (delay, bytes) to agent-<agent>.jsonl;
    the file does not exist until the first write unless the row creates it first."""
    path = os.path.join(TMP.name, "sess", "subagents", f"agent-{agent}.jsonl")

    def write(b):
        with open(path, "ab") as f:
            f.write(b)
    timers = [threading.Timer(t, write, (b,)) for t, b in writes]
    wait, mod.WAIT = mod.WAIT, DEFAULT_WAIT
    try:
        for t in timers:
            t.start()
        return decide(shaped(use_id, agent_id=agent)) is None, "denied"
    finally:
        mod.WAIT = wait
        for t in timers:
            t.join()


def never_lands(**over):
    """Denied once the wait runs out, and the wait sleeps between reads instead of spinning."""
    start, cpu = time.perf_counter(), time.process_time()
    denied = decide(shaped("toolu_NEVER", **over)) is not None
    took, cpu = time.perf_counter() - start, time.process_time() - cpu
    return denied and took < mod.WAIT + 0.5 and cpu < 0.1, f"denied={denied} in {took:.3f} s, cpu {cpu:.3f} s"


LATE = (use_line("toolu_LATE", "Monitor") + "\n").encode()
LATE_BASH = (use_line("toolu_LATE", "Bash") + "\n").encode()
CUT = LATE.index(b"toolu_LATE") + len("toolu_LATE") + 5
open(os.path.join(TMP.name, "sess", "subagents", "agent-late.jsonl"), "w").write('{"type": "user"}\n')
open(os.path.join(TMP.name, "sess", "subagents", "agent-split.jsonl"), "w").close()
rows += [
    # The tool_use line is written after PreToolUse starts (measured 0.3-0.6 s, 2026-12-11).
    # 1.0 s is past the measured 0.6 s bound with margin: a shipped wait too short for it fails here.
    ("Monitor line appended 1.0 s after the hook starts is allowed", lambda: lands_late("late", [(1.0, LATE)])),
    ("agent transcript created 0.3 s after the hook starts is allowed", lambda: lands_late("new", [(0.3, LATE)])),
    ("Monitor line written in two parts is allowed",
     lambda: lands_late("split", [(0.1, LATE[:40]), (0.3, LATE[40:])])),
    # The first part already holds the id: a partial line is held back, not parsed and refused.
    ("Monitor line split after its id is allowed",
     lambda: lands_late("split2", [(0.1, LATE[:CUT]), (0.3, LATE[CUT:])])),
    ("a Bash line that lands late is still denied",
     lambda: (lambda r: (not r[0], "allowed"))(lands_late("lateb", [(0.3, LATE_BASH)]))),
    ("an id that never lands is denied within the wait", never_lands),
    ("an agent transcript that never appears is denied within the wait", lambda: never_lands(agent_id="none")),
]


def timed(command):
    start = time.perf_counter()
    decide(sub(command))
    took = time.perf_counter() - start
    return took < 1.0, f"{took:.3f} s"


rows += [
    ("long prose with many 'for' runs under 1 s", lambda: timed('curl -d "' + " wait for the result of the run, and then go on with it" * 4000 + '"')),
    ("8000 unclosed for headers run under 1 s", lambda: timed(" for x" * 8000)),
    ("prose x8000 under 1 s", lambda: timed('curl -d "' + " wait for the result of the run, and then go on with it" * 8000 + '"')),
]

fails = 0
for name, check in rows:
    ok, detail = check()
    if "under 1 s" in name:
        print(f"time {name}: {detail}")
    if not ok:
        fails += 1
        print(f"FAIL {name}: {detail}")
print(f"{len(rows) - fails}/{len(rows)} passed")
sys.exit(1 if fails else 0)
