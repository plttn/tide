# RUN: %fish %s
_tide_test_save_universals
set -U tide_left_prompt_items status jobs
set -U tide_right_prompt_items
set -U tide_prompt_add_newline_before false
set -U tide_left_prompt_frame_enabled false
set -U tide_right_prompt_frame_enabled false
set -U tide_prompt_min_cols 1
set -Ux tide_status_icon ✔
set -Ux tide_status_icon_failure ✘
set -Ux tide_jobs_icon JOBS
set -Ux tide_jobs_number_threshold 1000
set -gx COLUMNS 80
set -gx LINES 24

# Happy path: async render via SIGUSR1, then a repaint after a resize must
# draw the same content instead of blanking or recomputing. Fish queues a
# repaint per resize, so none of them may start a job -- not even one back at
# the original width, which a drag passes through -- since a job landing
# mid-drag repaints at a width the terminal has already left. A change other
# than the width (here a `cd`) must still start one.
fish -i -c '
    false
    fish_prompt >/dev/null
    for i in (seq 1 50)
        set -q _tide_repaint && break
        sleep 0.01
    end
    _tide_decolor (fish_prompt)
    set -l pid $_tide_last_pid
    set -g COLUMNS 60
    true
    _tide_decolor (fish_prompt)
    fish_prompt >/dev/null
    set -g COLUMNS 80
    fish_prompt >/dev/null
    test "$_tide_last_pid" = "$pid" && echo no-render-on-resize
    cd /
    fish_prompt >/dev/null
    test "$_tide_last_pid" != "$pid" && echo render-after-cd
' </dev/null
# CHECK: {{.*}}✘ 1{{.*}}
# CHECK: {{.*}}✘ 1{{.*}}
# CHECK: no-render-on-resize
# CHECK: render-after-cd

# Sparse spacing puts a blank line before the one-line prompt, even on the
# initial draw before any render has landed, and still no newline after it (an
# extra line there shows up in VS Code's terminal).
set -U tide_prompt_add_newline_before true
fish -i -c '
    false
    fish_prompt | string collect -N | read -lz initial
    string escape -- $initial
    for i in (seq 1 50)
        set -q _tide_repaint && break
        sleep 0.01
    end
    fish_prompt | string collect -N | read -lz prompt
    string escape -- $prompt
' </dev/null
# CHECK: \n{{$}}
# CHECK: \n{{.*}}✘\ 1{{.*}}\ {{$}}
set -U tide_prompt_add_newline_before false

# Signal-unavailable fallback: a fake `kill` that always fails simulates a
# sandbox that blocks signal delivery. `command kill` bypasses fish
# functions (by design, same as the real code), so this has to be a real
# executable ahead of the real one on PATH, not a mocked fish function.
# With a background job running, the jobs item must render in the
# synchronous path too, and a resize event must not blank the prompt (the
# tmpfile is never written in this mode).
set -l fake_bin (mktemp -d)
echo '#!/bin/sh
exit 1' >$fake_bin/kill
chmod +x $fake_bin/kill

env PATH="$fake_bin:$PATH" fish -i -c '
    sleep 2 &
    false
    _tide_decolor (fish_prompt)
    set -g COLUMNS 60
    true
    _tide_decolor (fish_prompt)
    wait
' </dev/null
# CHECK: {{.*}}✘ 1{{.*}}JOBS{{.*}}
# CHECK: {{.*}}✘ 1{{.*}}JOBS{{.*}}

# Tmpfile hygiene: a fake `mktemp` redirects the prompt tmpdir into a watch
# dir whose path contains a space, proving the path survives the background
# job's command string unmangled. macOS mktemp ignores TMPDIR, so
# PATH-shadowing is the only reliable redirection. The tmpdir itself is
# created once and reused ($TIDE_TEST_TMPDIR always has exactly 1 entry --
# the tmpdir -- until exit), so hygiene is checked *inside* it: after a
# completed render the scratch file must be renamed away (1 file), `tide
# reload` must reuse the same tmpdir instead of minting new ones (still 1
# file), and exit must remove the whole tmpdir (0 entries at the watch root).
set -l watch_root (mktemp -d)
mkdir -p "$watch_root/tide tmp"
set -l fake_mktemp_bin (mktemp -d)
echo '#!/bin/sh
exec /usr/bin/mktemp -d "$TIDE_TEST_TMPDIR/tide.XXXXXX"' >$fake_mktemp_bin/mktemp
chmod +x $fake_mktemp_bin/mktemp

env TIDE_TEST_TMPDIR="$watch_root/tide tmp" PATH="$fake_mktemp_bin:$PATH" fish -i -c '
    false
    fish_prompt >/dev/null
    for i in (seq 1 50)
        set -q _tide_repaint && break
        sleep 0.01
    end
    _tide_decolor (fish_prompt)
    echo files-after-render (command ls $TIDE_TEST_TMPDIR/tide.*/ | count)
    tide reload
    tide reload
    echo files-after-reloads (command ls $TIDE_TEST_TMPDIR/tide.*/ | count)
' </dev/null
# CHECK: {{.*}}✘ 1{{.*}}
# CHECK: files-after-render 1
# CHECK: files-after-reloads 1
echo files-after-exit (command ls "$watch_root/tide tmp" | count)
# CHECK: files-after-exit 0

command rm -r $fake_bin $fake_mktemp_bin $watch_root

# fish_exit must not delete the tmpdir out from under the last dispatched
# render job while it's still alive -- it should kill $_tide_last_pid and
# confirm it's dead first. Otherwise a slow-starting job (e.g. one from a
# nested shell immediately Ctrl-D'd right after launch) can still be
# mid-startup when its `>` redirect target disappears, printing a spurious
# "path does not exist" warning. Simulate that slow job directly: a real
# fish process which, unless killed first, would write into the tmpdir well
# after fish_exit has already removed it.
set -l stderr_log (mktemp)
fish -i -c '
    fish_prompt >/dev/null
    for i in (seq 1 50)
        set -q _tide_repaint && break
        sleep 0.01
    end
    status fish-path | read -l fish_path
    $fish_path -c "sleep 0.3; echo late-write >$_tide_prompt_tmpfile.fake" &
    set -g _tide_last_pid $last_pid
' </dev/null 2>$stderr_log
sleep 0.5
echo stderr-lines (count <$stderr_log)
# CHECK: stderr-lines 0
command rm -f $stderr_log

# A superseded job that finishes late must not be able to hide or destroy the
# newest job's result. Every job publishes under its own pid, so this can be
# staged directly: write what the current job published, then write what a
# slower job dispatched *earlier* publishes afterwards, then deliver the
# signal. The late write lands somewhere the handler never reads, so the
# order of the two writes cannot matter -- which is the whole point, since
# with one shared file the later write won.
fish -i -c '
    false
    fish_prompt >/dev/null
    for i in (seq 1 50)
        set -q _tide_repaint && break
        sleep 0.01
    end
    echo fresh-content >$_tide_prompt_tmpfile.$_tide_last_pid
    echo stale-junk >$_tide_prompt_tmpfile.999999
    command kill -s USR1 $fish_pid
    sleep 0.1
    echo applied: (_tide_decolor (fish_prompt))
' </dev/null
# CHECK: applied: fresh-content

# A render that matches what's already drawn must not repaint: each extra
# repaint is another chance to draw over a terminal that's still settling. A
# render that did change must still repaint, and `tide reload` must forget the
# old render, so the first one after it repaints. The fake renders publish
# under a pid no real job has, so a slow first job can't overwrite them.
fish -i -c '
    fish_prompt >/dev/null
    for i in (seq 1 50)
        set -q _tide_repaint && break
        sleep 0.01
    end
    set -g _tide_last_pid 999999
    function _tide_signal_job -a content
        set -e _tide_repaint
        echo $content >$_tide_prompt_tmpfile.$_tide_last_pid
        command kill -s USR1 $fish_pid
        sleep 0.1
        set -l prompt_var _tide_prompt_$fish_pid
        echo $content: (set -q _tide_repaint && echo repaint || echo none) $$prompt_var
    end
    _tide_signal_job first
    _tide_signal_job first
    _tide_signal_job second
    tide reload
    _tide_signal_job second
' </dev/null
# CHECK: first: repaint first
# CHECK: first: none first
# CHECK: second: repaint second
# CHECK: second: repaint second

# A signal from a superseded job can arrive before the current job has
# published anything. The handler has to drop it silently: reading the
# missing file with a builtin would print a warning that `2>/dev/null`
# can't hide. Point $_tide_last_pid at a job that never publishes.
set -l stderr_log (mktemp)
fish -i -c '
    fish_prompt >/dev/null
    for i in (seq 1 50)
        set -q _tide_repaint && break
        sleep 0.01
    end
    set -g _tide_last_pid 999999
    command kill -s USR1 $fish_pid
    sleep 0.1
' </dev/null 2>$stderr_log
echo early-signal-stderr-lines (count <$stderr_log)
# CHECK: early-signal-stderr-lines 0
command rm -f $stderr_log

# Superseding a render has to stay silent. Each job cleans up after the one
# before it, even if that one is still rendering -- deleting its scratch
# file out from under it is a silent no-op (the writer keeps writing to the
# orphaned inode, and its later rename just fails to find the source, which
# is already redirected away). Dispatching renders back to back makes jobs
# overlap.
set -l stderr_log (mktemp)
fish -i -c '
    for i in (seq 20)
        set -e _tide_repaint
        fish_prompt >/dev/null
    end
    sleep 0.5
' </dev/null 2>$stderr_log
echo overlap-stderr-lines (count <$stderr_log)
# CHECK: overlap-stderr-lines 0
command rm -f $stderr_log

# A repaint requested in one prompt cycle must not suppress the render of the
# next one. Either can happen while a command is still running -- an async
# render landing, or a terminal resize -- and the prompt drawn after
# that command has to show the command's own status, not the previous one's.
# `fish_postexec` doesn't fire for statements inside `fish -c`, so the cycle
# boundary is emitted by hand.
for source in render resize
    fish -i -c "
    false
    fish_prompt >/dev/null
    for i in (seq 1 50)
        set -q _tide_repaint && break
        sleep 0.01
    end
    test $source = resize && set -g COLUMNS 60

    emit fish_postexec
    true; fish_prompt >/dev/null
    for i in (seq 1 50)
        test \"\$_tide_repaint\" = \"\$_tide_cycle\" && break
        sleep 0.01
    end
    echo $source: (_tide_decolor (fish_prompt))
" </dev/null
end
# CHECK: render: {{.*}}✔{{.*}}
# CHECK: resize: {{.*}}✔{{.*}}

# A burst of prompts must not leave a pile of render jobs behind. Each job
# stops the one before it, so once they have all started only the newest is
# still alive. A fake `node` that hangs makes every render slow, as a big
# repo would on a slow machine. The prompts are dispatched back to back, so
# most jobs start before the one before them has begun rendering. Stderr is
# discarded because the orphaned fake `node` processes keep it open.
set -l slow_bin (mktemp -d)
echo '#!/bin/sh
exec sleep 5 >/dev/null 2>&1' >$slow_bin/node
chmod +x $slow_bin/node
set -l node_project (mktemp -d)
echo '{}' >$node_project/package.json
set -U tide_left_prompt_items node

pushd $node_project
env PATH="$slow_bin:$PATH" fish -i -c '
    for i in (seq 10)
        set -e _tide_repaint
        fish_prompt >/dev/null
    end
    for i in (seq 1 30)
        test (command pgrep -P $fish_pid fish | count) -le 1 && break
        sleep 0.1
    end
    echo live-render-jobs (command pgrep -P $fish_pid fish | count)
' </dev/null 2>/dev/null
popd
# CHECK: live-render-jobs 1

# Once the burst settles, only the newest render's file is left. Jobs that
# were killed before their own cleanup ran used to leave theirs behind for
# the rest of the session. A shorter hang lets the newest job finish here.
echo '#!/bin/sh
exec sleep 1 >/dev/null 2>&1' >$slow_bin/node
pushd $node_project
env PATH="$slow_bin:$PATH" fish -i -c '
    for i in (seq 10)
        set -e _tide_repaint
        fish_prompt >/dev/null
    end
    for i in (seq 1 50)
        test (count $_tide_prompt_tmpdir/*) -le 1 && break
        sleep 0.1
    end
    echo render-files (count $_tide_prompt_tmpdir/*)
' </dev/null 2>/dev/null
popd
# CHECK: render-files 1
command rm -r $slow_bin $node_project

_tide_test_restore_universals
