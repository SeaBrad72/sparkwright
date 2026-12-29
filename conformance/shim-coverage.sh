#!/bin/sh
# shim-coverage.sh — proves `kit-guard install-shims` generates working, transparent,
# NON-RECURSIVE single-invocation shims. The corpus IS the test: install real shims, put a
# fake "real" binary behind them on PATH, and assert deny / allow / passthrough / no-recursion.
#   sh conformance/shim-coverage.sh [--selftest | --limits]
# --limits tries the three limits below on stand-ins, makes no shim, and exits.
# A shim can start itself again through the guard, so this script must never be able to run away (SWAS-1616). Three limits:
#   1. a time limit on the whole script: a perl watchdog runs it in its own process group and ends the group;
#   2. a limit on the number of processes: the start number plus 1000, never above 3000;
#   3. a counter in front of every shim, with a cap for each leg.
# Each is tried on a stand-in first, in every run. Without perl the script does not run.
# The fixture copies of kit-mode-lib.sh have job control off, so that their probe stays in the watchdog's process group.
# Exit: 0 = all behaviors correct · 1 = a failure · 2 = bad usage · 124 = the time limit · 128+n = ended by signal n.
# POSIX sh; dash-clean.
set -eu

KG="${KIT_GUARD:-scripts/kit-guard}"
[ -f "$KG" ] || { echo "FAIL: kit-guard not found ($KG)"; exit 1; }

usage() { echo "usage: shim-coverage.sh [--selftest | --limits]" >&2; exit 2; }

# --watched <pid> is internal: the watchdog puts it in front when it starts this script again.
watched=''
if [ "${1:-}" = --watched ]; then
  if [ $# -lt 2 ] || [ -z "$2" ]; then usage; fi
  watched=$2
  shift 2
fi
[ $# -le 1 ] || usage
case "${1:-}" in
  ""|--selftest|--limits) : ;;
  *) usage ;;
esac

time_limit=1200

# The watchdog, `perl -e "$watch_perl" <seconds> <command...>`: it runs the command in a process group of its own and ends
# the whole group at the limit, after INT, TERM or HUP, and when the command ends by itself. An argument that is exactly
# @WATCHDOG@ becomes the process id of the watchdog. It waits outside the group and starts no program while it cleans up,
# so it still works when the machine has no room for a new process. The perl text is in single quotes: it can hold none.
watch_perl='
    use strict;
    use POSIX qw(WNOHANG SIGHUP SIGINT SIGTERM);
    my $limit = shift @ARGV;
    my $me = $$;
    for (@ARGV) { $_ = $me if $_ eq q(@WATCHDOG@); }
    my %number = (HUP => SIGHUP, INT => SIGINT, TERM => SIGTERM);
    # The handlers only take a note; the loops below act on it, so no signal can cut a step in half.
    my $got = "";
    for my $name (qw(ALRM INT TERM HUP)) { $SIG{$name} = sub { $got ||= $name; }; }
    $SIG{CHLD} = "DEFAULT";
    $SIG{PIPE} = "IGNORE";
    my $pid = fork();
    if (!defined $pid) { print STDERR "shim-coverage watchdog: cannot fork: $!\n"; exit 1; }
    if ($pid == 0) {
      $SIG{$_} = "DEFAULT" for qw(ALRM INT TERM HUP PIPE);
      setpgrp(0, 0);
      exit 127 unless getpgrp() == $$;
      exec { $ARGV[0] } @ARGV;
      exit 127;
    }
    # Also from this side, so that the group exists before the first signal. It fails harmlessly if the child was first.
    eval { setpgrp($pid, $pid); };
    # The only place that signals a group: the group of the child, never 0, 1 or the group of the watchdog.
    sub to_group {
      my ($signal, $target) = @_;
      return 0 unless $pid > 1 && $target == $pid && $target != getpgrp();
      return kill($signal, -$target);
    }
    my ($status, $reaped);
    sub reap { if (!$reaped && waitpid($pid, WNOHANG) == $pid) { $status = $?; $reaped = 1; } }
    sub nap { select(undef, undef, undef, 0.05); }
    alarm $limit;
    # The child is looked at first: if it ended just as the alarm came, its own code counts.
    while (1) {
      reap();
      last if $reaped || $got;
      nap();
    }
    alarm 0;
    my $why = $reaped ? "" : $got;
    print STDERR "shim-coverage watchdog: the limit of $limit seconds is reached, ending the process group\n" if $why eq "ALRM";
    if ($why eq "INT" || $why eq "TERM") {
      to_group($why, $pid);
      for (1 .. 40) { reap(); last if $reaped && !to_group(0, $pid); nap(); }
    }
    to_group("KILL", $pid);
    my $empty = 0;
    for (1 .. 200) {
      reap();
      nap();
      if ($reaped && !to_group(0, $pid)) { $empty = 1; last; }
      to_group("KILL", $pid);
    }
    print STDERR "shim-coverage watchdog: something of process group $pid is still running; end it by hand\n" unless $empty;
    exit 124 if $why eq "ALRM";
    exit 128 + $number{$why} if $why ne "";
    exit 1 unless $reaped;
    exit 128 + ($status & 127) if $status & 127;
    exit($status >> 8);
'
run_watched() { perl -e "$watch_perl" "$@"; }

# The first start becomes the watchdog (exec), so the process a person sees and signals is the watchdog itself.
# No file is made before the script is inside it.
if [ -z "$watched" ]; then
  command -v perl >/dev/null 2>&1 || { echo "FAIL: perl not found: the time limit of this script is a perl watchdog, and it does not run without it"; exit 1; }
  # stdin is closed off: the new group is not the terminal's, so a read from the terminal would only stop the script.
  exec perl -e "$watch_perl" "$time_limit" sh "$0" --watched @WATCHDOG@ "$@" </dev/null
fi
# The number must be the parent's, so that nobody skips the watchdog by accident.
[ "$watched" = "$PPID" ] || { echo "FAIL: --watched is only for the watchdog of this script (given $watched, parent is $PPID)"; exit 1; }

# A shim already on PATH would stand in front of the programs this script itself uses, with no counter before it.
# Builtins only. An empty PATH entry is the current folder. PATH is cut by hand, so IFS is left alone.
refuse_shims_on_path() {
  rsrest=$PATH:
  while [ -n "$rsrest" ]; do
    rsdir=${rsrest%%:*}
    rsrest=${rsrest#*:}
    [ -n "$rsdir" ] || rsdir=.
    for rsname in git rm; do
      [ -f "$rsdir/$rsname" ] || continue
      rsline=''
      { IFS= read -r _ && IFS= read -r rsline; } 2>/dev/null < "$rsdir/$rsname" || :
      case $rsline in
        *'kit-guard shim'*)
          echo "FAIL: a kit-guard shim is on PATH in '$rsdir'; take that folder off PATH for this script"
          exit 1
          ;;
      esac
    done
  done
}
refuse_shims_on_path

# set_process_limit: lower this shell's own limit. It must run in this shell, not in a subshell.
set_process_limit() {
  plstart=''
  # Linux counts threads against the limit, so there the start number is the total in /proc/loadavg.
  if [ -r /proc/loadavg ]; then
    IFS=' ' read -r _ _ _ plfield _ < /proc/loadavg || plfield=''
    plstart=${plfield#*/}
  else
    plstart=$(ps -A | wc -l | tr -d ' ')
  fi
  case "$plstart" in
    ''|0|*[!0-9]*)
      echo "FAIL: process limit: cannot count the running processes (got '$plstart')"; exit 1
      ;;
  esac
  # bash and the Mac's sh use -u, dash uses -p. An option a shell does not know can end it, hence the subshell.
  # shellcheck disable=SC3045  # -u and -p are not POSIX; each is tried before it is used
  if ( ulimit -u ) >/dev/null 2>&1; then
    plopt=-u
  elif ( ulimit -p ) >/dev/null 2>&1; then
    plopt=-p
  else
    echo "FAIL: process limit: this shell cannot read its process limit"; exit 1
  fi
  plnow=$(ulimit "$plopt")
  plwant=$((plstart + 1000))
  [ "$plwant" -le 3000 ] || plwant=3000
  case "$plnow" in
    unlimited) : ;;
    ''|*[!0-9]*)
      echo "FAIL: process limit: cannot read the current limit (got '$plnow')"; exit 1
      ;;
    *)
      [ "$plnow" -ge "$plwant" ] || plwant=$plnow
      ;;
  esac
  [ $((plwant - plstart)) -ge 200 ] || { echo "FAIL: process limit: fewer than 200 processes would be left ($plstart running, limit $plwant)"; exit 1; }
  if [ "$plwant" != "$plnow" ]; then
    ulimit "$plopt" "$plwant" 2>/dev/null || { echo "FAIL: process limit: cannot set it to $plwant"; exit 1; }
  fi
  [ "$(ulimit "$plopt")" = "$plwant" ] || { echo "FAIL: process limit: the lowered value $plwant does not read back"; exit 1; }
  rootnote=''
  if [ "$(id -u)" = 0 ]; then
    rootnote=' (root: the system does not enforce the process limit for root, so here only the other two limits hold)'
  fi
  echo "shim-coverage limits: $plstart processes at start, process limit now $plwant$rootnote"
}

# no_job_control <fixture copy of kit-mode-lib.sh>: job control would let its probe leave the watchdog's group.
no_job_control() {
  { [ -s "$1" ] && [ -r "$1" ]; } || { echo "FAIL: the fixture copy $1 is missing or empty"; exit 1; }
  njrc=0
  grep -v '^[[:space:]]*#' "$1" | grep -E '(^|[;&|({])[[:space:]]*set[[:space:]]+-[A-Za-z]*m[A-Za-z]*([[:space:];&|)#]|$)' >/dev/null || njrc=$?
  [ "$njrc" = 1 ] || { echo "FAIL: job control is still on in the fixture copy $1"; exit 1; }
}

sh_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# arm_counters <shim folder>: move every program to <folder>.moved and put a counter in its place. A moved shim still
# names the first folder as its own, so its search for the real program skips the counter. The counter uses shell
# builtins only: it starts nothing itself and works when PATH holds only the shim folder. It writes its line before it
# counts, so no more than the cap gets through even when several run at once. If it cannot keep count, it stops.
arm_counters() {
  mkdir "$1.moved" || { echo "FAIL: cannot make $1.moved for the shim counters"; exit 1; }
  for acfile in "$1"/*; do
    acname=${acfile##*/}
    mv "$acfile" "$1.moved/$acname" || { echo "FAIL: cannot move $acfile behind its counter"; exit 1; }
    {
      printf '%s\n' '#!/bin/sh'
      printf 'name=%s\n' "$(sh_quote "$acname")"
      printf 'log=%s\n' "$(sh_quote "$1.log")"
      printf 'capfile=%s\n' "$(sh_quote "$1.cap")"
      printf 'over=%s\n' "$(sh_quote "$1.over")"
      printf 'moved=%s\n' "$(sh_quote "$1.moved/$acname")"
      # printf and read are not special builtins, so a failed redirection does not end the shell with another code.
      cat <<'EOF_COUNTER'
stop() {
  { printf 'reached\n' > "$over"; } 2>/dev/null
  printf '%s\n' "shim-coverage counter: '$name' stopped (cap reached, or no count can be kept)" >&2
  exit 70
}
{ printf '%s %s\n' "$name" "${KIT_GUARD_IN_SHIM:-none}" >> "$log"; } 2>/dev/null || stop
cap=''
{ IFS= read -r cap < "$capfile"; } 2>/dev/null || stop
case $cap in
  ''|*[!0-9]*)
    stop
    ;;
esac
count=0
{
  while IFS= read -r line; do
    count=$((count + 1))
  done < "$log"
} 2>/dev/null || stop
[ "$count" -ge 1 ] || stop
[ "$count" -le "$cap" ] || stop
exec "$moved" "$@"
EOF_COUNTER
    } > "$acfile" || { echo "FAIL: cannot write the counter $acfile"; exit 1; }
    chmod +x "$acfile"
  done
}

# arm <shim folder>: arm_counters, and remember the folder for the check at the end of the run.
arm() {
  arm_counters "$1"
  printf '%s\n' "$1" >> "$work/armed.list"
}

# leg <shim folder> <cap>: start a leg with an empty log. Only leg_reached removes a "reached" mark, for a mutant that
# is meant to reach its cap. No leg starts once the watchdog is gone. printf, not ':', writes: a failed redirection on a special builtin would end the shell by itself.
leg() {
  kill -0 "$watched" 2>/dev/null || { echo "FAIL: the watchdog is gone, so there is no time limit any more"; exit 1; }
  printf '' > "$1.log" || { echo "FAIL: cannot empty the counter log $1.log"; exit 1; }
  printf '%s\n' "$2" > "$1.cap" || { echo "FAIL: cannot write the counter cap $1.cap"; exit 1; }
}

# leg_done <shim folder> <label>: call it before the leg's own assertion, so that a reached cap is what gets reported,
# also where the leg expects a refusal. It prints the number of starts, from which the caps are set.
leg_done() {
  ldcount=0
  if [ -f "$1.log" ]; then
    while IFS= read -r _; do ldcount=$((ldcount + 1)); done < "$1.log"
  fi
  { IFS= read -r ldcap < "$1.cap"; } 2>/dev/null || ldcap=none
  echo "shim starts: $2: $ldcount (cap $ldcap)"
  ldbad=0
  case $ldcap in
    ''|*[!0-9]*)
      ldbad=1
      ;;
    *)
      [ "$ldcount" -le "$ldcap" ] || ldbad=1
      ;;
  esac
  if [ -e "$1.over" ] || [ "$ldbad" = 1 ]; then
    echo "FAIL: $2: the shim counter reached its cap, or could not keep count ($ldcount starts, cap $ldcap)"
    exit 1
  fi
}

# starts_of <shim folder> <plain|marked>: the starts of the leg without and with the mark. A log line is "<name> <mark or none>".
starts_of() {
  so_n=0
  while read -r _ so_value; do
    so_kind=marked
    [ "$so_value" != none ] || so_kind=plain
    [ "$so_kind" != "$2" ] || so_n=$((so_n + 1))
  done < "$1.log"
  printf '%s\n' "$so_n"
}
starts_plain() { starts_of "$1" plain; }
starts_marked() { starts_of "$1" marked; }

# leg_reached <shim folder> <label>: in place of leg_done where a mutant MUST be stopped by the cap. It removes the mark
# and empties the log, so that the check at the end of the run stays meaningful.
leg_reached() {
  lrcount=0
  while IFS= read -r _; do lrcount=$((lrcount + 1)); done < "$1.log"
  { IFS= read -r lrcap < "$1.cap"; } 2>/dev/null || { echo "FAIL: $2: no cap file"; exit 1; }
  echo "shim starts: $2: $lrcount (cap $lrcap, meant to be reached)"
  if [ ! -e "$1.over" ] || [ "$lrcount" -le "$lrcap" ]; then
    echo "FAIL: $2: the mutant did not reach the cap, so it survived"
    exit 1
  fi
  rm -f "$1.over"
  printf '' > "$1.log"
}

set_process_limit

work=$(mktemp -d)
echo "shim-coverage work folder: $work"
# The work folder goes when the script ends. A run that stops before its last line is never green: bash 3.2 can hand
# this trap a status of 0 after a shell error.
finished=0
# shellcheck disable=SC2154  # xrc is set by the first command of the trap text
trap 'xrc=$?
  [ "$finished" = 1 ] || [ "$xrc" != 0 ] || xrc=1
  rm -rf -- "$work" 2>/dev/null || :
  [ ! -e "$work" ] || echo "shim-coverage: the work folder could not be removed: $work" >&2
  exit "$xrc"' EXIT

# The stand-ins: each limit is tried before anything relies on it.
# a. The counter, on a program that starts itself again through PATH and never goes deeper than 20 by itself.
si_dir="$work/standin"; si_starts="$work/standin.starts"
mkdir "$si_dir"
{
  printf '%s\n' '#!/bin/sh'
  printf 'printf %s >> %s\n' "'start\\n'" "$(sh_quote "$si_starts")"
  cat <<'EOF_LOOPME'
SC_DEPTH=$(( ${SC_DEPTH:-0} + 1 ))
export SC_DEPTH
[ "$SC_DEPTH" -le 20 ] || exit 0
loopme
EOF_LOOPME
} > "$si_dir/loopme"
chmod +x "$si_dir/loopme"
: > "$si_starts"
arm_counters "$si_dir"
leg "$si_dir" 5
SC_DEPTH=0 PATH="$si_dir:$PATH" loopme >/dev/null 2>&1 || :
si_n=0
while IFS= read -r _; do si_n=$((si_n + 1)); done < "$si_starts"
si_logged=0
while IFS= read -r _; do si_logged=$((si_logged + 1)); done < "$si_dir.log"
if [ -e "$si_dir.over" ] && [ "$si_n" -ge 1 ] && [ "$si_n" -le 5 ] && [ "$si_logged" -gt 5 ]; then
  echo "PASS: limit — the shim counter stopped a self-starting stand-in at its cap ($si_n starts got through, cap 5)"
else
  echo "FAIL: the shim counter did not stop the stand-in at cap 5 ($si_n starts got through, $si_logged logged)"; exit 1
fi

# b. The watchdog, the same code as above, on a shell and its own child (a long sleep) with a limit of 2 seconds.
# Both must go: that shows the whole group is ended, not only the direct child.
wd_t0=$(date +%s)
wd_rc=0
run_watched 2 sh -c 'sleep 60 & printf "%s\n%s\n" "$$" "$!" > "$1"; wait' sh "$work/standin.pid" || wd_rc=$?
wd_secs=$(( $(date +%s) - wd_t0 ))
wd_pid=''
wd_kid=''
{ IFS= read -r wd_pid && IFS= read -r wd_kid; } 2>/dev/null < "$work/standin.pid" || :
wd_gone=0
case "$wd_pid:$wd_kid" in
  :*|*:|*[!0-9:]*) : ;;
  *)
    if [ "$wd_pid" != "$wd_kid" ]; then
      # An ended process answers kill -0 until the system has collected it, so ask again for a short while.
      wd_try=0
      while [ "$wd_try" -lt 10 ]; do
        if ! kill -0 "$wd_pid" 2>/dev/null && ! kill -0 "$wd_kid" 2>/dev/null; then
          wd_gone=1
          break
        fi
        wd_try=$((wd_try + 1))
        sleep 0.2 2>/dev/null || sleep 1
      done
    fi
    ;;
esac
if [ "$wd_rc" = 124 ] && [ "$wd_secs" -lt 15 ] && [ "$wd_gone" = 1 ]; then
  echo "PASS: limit — the watchdog ended a stand-in group at its limit (exit 124 after $wd_secs s, the shell and its sleep are gone)"
else
  echo "FAIL: the watchdog did not end the stand-in (exit $wd_rc after $wd_secs s, pids '$wd_pid' '$wd_kid', gone=$wd_gone)"; exit 1
fi

# c. The process limit: read back only, never run into.
if [ "$(ulimit "$plopt")" = "$plwant" ]; then
  echo "PASS: limit — the process limit reads back as set ($plwant)$rootnote"
else
  echo "FAIL: the process limit does not read back as $plwant"; exit 1
fi

if [ "${1:-}" = --limits ]; then
  finished=1
  exit 0
fi

shim_dir="$work/shims"
real_dir="$work/realbin"
mkdir -p "$real_dir"

# Fake "real" git: records that it ran (proves deny=not-run / allow=run) + a distinctive exit
# code and stdout (proves transparent passthrough). `ran` absent => the real binary never executed.
cat > "$real_dir/git" <<EOF
#!/bin/sh
echo "REAL-GIT ran: \$*"
: > "$work/ran"
exit 7
EOF
chmod +x "$real_dir/git"

# Install the real shims.
sh "$KG" install-shims --dir "$shim_dir" >/dev/null 2>&1 || { echo "FAIL: install-shims errored"; exit 1; }
[ -x "$shim_dir/git" ] || { echo "FAIL: no git shim generated"; exit 1; }
for b in rm dd dropdb git npm kubectl psql; do
  [ -x "$shim_dir/$b" ] || { echo "FAIL: missing curated shim '$b'"; exit 1; }
done
echo "PASS: shims generated for the curated set"
arm_counters "$shim_dir"

# Shim dir FIRST, then the fake real bin — but SCOPED to the test invocations only (via a PATH=
# prefix), so the harness's own rm/mktemp/[ keep using the real tools (the shim'd rm would, correctly,
# deny this harness's absolute-path cleanup).
testpath="$shim_dir:$real_dir:$PATH"

# 1) DENIED single-invocation: the guard denies 'git push origin main' -> shim blocks, real NOT run.
rm -f "$work/ran"
leg "$shim_dir" 5
denyrc=0
PATH="$testpath" git push origin main >/dev/null 2>&1 || denyrc=$?
leg_done "$shim_dir" "denied call"
[ "$denyrc" != 0 ] || { echo "FAIL: denied 'git push origin main' was allowed"; exit 1; }
[ -f "$work/ran" ] && { echo "FAIL: real git executed despite deny"; exit 1; }
echo "PASS: denied single-invocation blocked; real binary not executed"

# 2) ALLOWED: 'git status' -> shim execs the real git (no recursion), exit code + stdout pass through.
rm -f "$work/ran"
leg "$shim_dir" 5
set +e
out=$(PATH="$testpath" git status 2>/dev/null); rc=$?
set -e
leg_done "$shim_dir" "allowed call"
[ -f "$work/ran" ] || { echo "FAIL: allowed 'git status' never reached the real binary"; exit 1; }
[ "$rc" = 7 ] || { echo "FAIL: exit code not passed through (got '$rc', want 7)"; exit 1; }
case "$out" in *"REAL-GIT ran: status"*) : ;; *) echo "FAIL: stdout not passed through (got '$out')"; exit 1 ;; esac
echo "PASS: allowed call reached real binary; exit code + stdout passed through (no recursion)"

# 2b) MUT-KGT5 (SWAS-1295 T5, ruling (a)): kit-guard `cmd` builds the clean PATH through the core's guard_t5_clean_path, so the core's own git reads never resolve to the shim (or to this fake git).
# The mutant removes that one call (the line tagged MUT-KGT5). With the normal kit-guard no shim is started from inside a guard check; with the mutant at least one is, and it
# refuses at once, so the person's call stays the only start without the mark (SWAS-1616). The copy is not next to the core, so KIT_GUARD_CORE names it.
kgcore="$(CDPATH='' cd -- "$(dirname -- "$KG")" && pwd)/../.claude/hooks/guard-core.sh"
[ -f "$kgcore" ] || { echo "FAIL: guard-core.sh not found next to kit-guard ($kgcore)"; exit 1; }
kgcore=$(CDPATH='' cd -- "$(dirname -- "$kgcore")" && pwd)/guard-core.sh
sed '/# MUT-KGT5$/s/.*/  :   # (mutant)/' "$KG" > "$work/kg-mut"
cmp -s "$KG" "$work/kg-mut" && { echo "FAIL: MUT-KGT5 sed matched nothing (the tagged line is gone from kit-guard)"; exit 1; }
chmod +x "$work/kg-mut"
KIT_GUARD_CORE="$kgcore" sh "$work/kg-mut" install-shims --dir "$work/shims-mut" >/dev/null 2>&1 || { echo "FAIL: MUT-KGT5 mutant install-shims errored"; exit 1; }
[ -x "$work/shims-mut/git" ] || { echo "FAIL: MUT-KGT5 mutant generated no git shim"; exit 1; }
arm_counters "$work/shims-mut"
# The control: the same call with the normal kit-guard, from a folder that differs only in that one line.
KIT_GUARD_CORE="$kgcore" sh "$KG" install-shims --dir "$work/shims-norm" >/dev/null 2>&1 || { echo "FAIL: MUT-KGT5 control install-shims errored"; exit 1; }
arm "$work/shims-norm"
leg "$work/shims-norm" 5
set +e
KIT_GUARD_CORE="$kgcore" PATH="$work/shims-norm:$real_dir:$PATH" git status >/dev/null 2>&1
set -e
leg_done "$work/shims-norm" "MUT-KGT5 control"
kgplain=$(starts_plain "$work/shims-norm"); kgmarked=$(starts_marked "$work/shims-norm")
[ "$kgplain:$kgmarked" = 1:0 ] || { echo "FAIL: MUT-KGT5 control: the normal kit-guard started a shim from inside a guard check ($kgplain plain, $kgmarked marked)"; exit 1; }
# 60: every refused guard read is one more marked start; they stand side by side, not inside each other.
leg "$work/shims-mut" 60
set +e
KIT_GUARD_CORE="$kgcore" PATH="$work/shims-mut:$real_dir:$PATH" git status >/dev/null 2>&1
set -e
leg_done "$work/shims-mut" "MUT-KGT5"
kgplain=$(starts_plain "$work/shims-mut"); kgmarked=$(starts_marked "$work/shims-mut")
[ "$kgmarked" -ge 1 ] || { echo "FAIL: MUT-KGT5 survived: with the clean-PATH call removed no guard read reached the shim (the call is not load-bearing)"; exit 1; }
[ "$kgplain" = 1 ] || { echo "FAIL: MUT-KGT5: the nesting did not end at the first repeat ($kgplain starts without the mark)"; exit 1; }
echo "PASS: MUT-KGT5 — with the clean-PATH call removed, the guard's reads reach the shim and end there ($kgmarked marked starts); with it, none does"

# 3) RECURSION HARDENING: reach the shim dir through a SYMLINKED spelling (the case logical-pwd
# canonicalization missed). The -ef inode test must still skip the shim and resolve the real
# binary. The shim's depth count stops one thing: a search for the real program that finds a shim again
# (exit 70). The three limits at the top of this file stop the rest.
ln -s "$shim_dir" "$work/shimlink"
rm -f "$work/ran"
leg "$shim_dir" 5
set +e
out=$(PATH="$work/shimlink:$real_dir:$PATH" "$work/shimlink/git" status 2>/dev/null); rc=$?
set -e
leg_done "$shim_dir" "symlinked shim folder"
[ -f "$work/ran" ] || { echo "FAIL: symlinked shim-dir spelling did not reach real binary (recursion/skip bug)"; exit 1; }
[ "$rc" = 7 ] || { echo "FAIL: symlinked spelling broke passthrough (got '$rc', want 7)"; exit 1; }
echo "PASS: symlinked shim-dir spelling resolves the real binary (inode skip; no recursion)"

# === 3b) A SHIM NEVER STARTS ITSELF THROUGH THE GUARD (SWAS-1616) ==================================================
# Every shim folder here is armed before its first call, and every call stands between leg and leg_done (or
# leg_reached). The kit copies are $work/k-*, the shim folders $work/s-*, outside every kit copy and not named "shims".
# The work folder lies under a temp root, which the clean PATH leaves out: each core copy has that one line replaced.
rec="$work/real.rec"
fr="$work/fakereal"
realgit=$(command -v git) || realgit=''
case $realgit in
  /*) : ;;
  *) echo "FAIL: 1616: no absolute path for the machine's git ('$realgit')"; exit 1 ;;
esac
jqbin=$(command -v jq 2>/dev/null) || jqbin=''

# A tag that is gone would turn its mutant into the unchanged code.
need_tag() {   # <file> <tag>
  [ "$(grep -c "# MUT-1616-$2\$" "$1")" = 1 ] || { echo "FAIL: 1616: not exactly one line tagged MUT-1616-$2 in $1"; exit 1; }
}
for tag in SHIMMARK SHIMSET READMARK CALLER; do need_tag "$KG" "$tag"; done
for tag in FOLDER ASK ASKPATH NOGIT MIXED TEMPROOTS RM; do need_tag "$kgcore" "$tag"; done

sed_in_place() {   # <sed expression> <file>: fails when it changes nothing
  sed "$1" "$2" > "$2.new" || { echo "FAIL: 1616: sed failed on $2: $1"; exit 1; }
  if cmp -s "$2" "$2.new"; then echo "FAIL: 1616: sed changed nothing in $2: $1"; exit 1; fi
  cat "$2.new" > "$2"
}
# kit_copy <dir> <sed for kit-guard or ''> <sed for the core or ''>
kit_copy() {
  mkdir -p "$1/scripts" "$1/core"
  # A repository of its own: in none, the guard judges as for a contributor and could refuse a leg for that alone.
  HOME="$1" GIT_CONFIG_NOSYSTEM=1 "$realgit" init -q "$1" || { echo "FAIL: 1616: git init failed for the kit copy $1"; exit 1; }
  cp "$KG" "$1/scripts/kit-guard"
  cp "$kgcore" "$1/core/guard-core.sh"
  sed_in_place '/# MUT-1616-TEMPROOTS$/s|.*|    /nonexistent-temp-root) : ;;|' "$1/core/guard-core.sh"
  [ -z "$2" ] || sed_in_place "$2" "$1/scripts/kit-guard"
  [ -z "$3" ] || sed_in_place "$3" "$1/core/guard-core.sh"
  chmod +x "$1/scripts/kit-guard"
  sh -n "$1/scripts/kit-guard" || { echo "FAIL: 1616: the kit-guard copy in $1 does not parse"; exit 1; }
  sh -n "$1/core/guard-core.sh" || { echo "FAIL: 1616: the core copy in $1 does not parse"; exit 1; }
}
no_guard_read_mark() {   # <copy>: no code line may still set the mark
  if grep -v '^[[:space:]]*#' "$1" | grep 'KIT_GUARD_IN_SHIM=.\{0,1\}guard-read' >/dev/null; then
    echo "FAIL: 1616: the mark guard-read is still set in $1"; exit 1
  fi
}
kit_shims() {   # <kit dir> <shim dir>; the caller arms it
  KIT_GUARD_CORE="$1/core/guard-core.sh" sh "$1/scripts/kit-guard" install-shims --dir "$2" >/dev/null 2>&1 \
    || { echo "FAIL: 1616: install-shims from $1 errored"; exit 1; }
  [ -x "$2/rm" ] || { echo "FAIL: 1616: no rm shim in $2"; exit 1; }
}
repoint_kg() {   # <shim dir> <kit-guard>: before arming
  for rk_file in "$1"/*; do
    grep '^KG=' "$rk_file" >/dev/null 2>&1 || continue
    sed "s|^KG=.*|KG='$2'|" "$rk_file" > "$work/repoint" || { echo "FAIL: 1616: cannot repoint $rk_file"; exit 1; }
    cat "$work/repoint" > "$rk_file"
  done
  grep -xF "KG='$2'" "$1/git" >/dev/null || { echo "FAIL: 1616: the git shim in $1 was not repointed"; exit 1; }
}
add_jq() {   # <shim dir>: the machine's jq, or a stub
  case $jqbin in
    /*)
      ln -s "$jqbin" "$1/jq"
      ;;
    *)
      printf '%s\n' '#!/bin/sh' 'exit 0' > "$1/jq"
      chmod +x "$1/jq"
      ;;
  esac
}
# write_fake_git <file> <extra line>: the guard's own reads go to the machine's git; every other call is recorded and ends 7.
write_fake_git() {
  {
    printf '%s\n' '#!/bin/sh'
    printf 'realgit=%s\n' "$(sh_quote "$realgit")"
    printf 'rec=%s\n' "$(sh_quote "$rec")"
    cat <<'EOF_FAKEGIT'
if [ "${1-}" = --no-replace-objects ] || [ -n "${KIT_GUARD_IN_SHIM-}" ]; then
  exec "$realgit" "$@"
fi
printf '%s\n' "$*" >> "$rec"
EOF_FAKEGIT
    printf '%s\n' "$2" 'exit 7'
  } > "$1"
  chmod +x "$1"
}
# kit_call <kit dir> <PATH> <command...>: sets kc_rc, kc_out, kc_err and empties the record first. kc_mark, when set,
# is the mark the call starts with. kc_tmp, when set, is the call's TMPDIR.
kc_mark=''
kc_tmp=''
kit_call() {
  kc_dir=$1; kc_path=$2
  shift 2
  printf '' > "$rec"
  kc_rc=0
  (
    cd "$kc_dir" || exit 99
    unset TMPDIR TMP TEMP KIT_GUARD_IN_SHIM KIT_GUARD_SHIM_DEPTH _GUARD_SID
    # Nothing in the person's home is read or written.
    HOME="$work/home"
    export HOME
    if [ -n "$kc_mark" ]; then
      KIT_GUARD_IN_SHIM=$kc_mark
      export KIT_GUARD_IN_SHIM
    fi
    if [ -n "$kc_tmp" ]; then
      TMPDIR=$kc_tmp
      export TMPDIR
    fi
    KIT_GUARD_CORE="$kc_dir/core/guard-core.sh"
    CLAUDE_PROJECT_DIR=$kc_dir
    KIT_GUARD_LOG=0
    export KIT_GUARD_CORE CLAUDE_PROJECT_DIR KIT_GUARD_LOG
    PATH=$kc_path
    export PATH
    exec "$@"
  ) </dev/null >"$work/kc.out" 2>"$work/kc.err" || kc_rc=$?
  kc_out=$(cat "$work/kc.out")
  kc_err=$(cat "$work/kc.err")
}
fail1616() {
  echo "FAIL: 1616 $1 (exit $kc_rc)"
  echo "  stdout: $kc_out"
  echo "  stderr: $kc_err"
  echo "  recorded: $(cat "$rec")"
  exit 1
}
has_err() {
  case $kc_err in
    *"$1"*) return 0 ;;
  esac
  return 1
}
expect_starts() {   # <shim dir> <plain> <marked> <label>
  es_plain=$(starts_plain "$1"); es_marked=$(starts_marked "$1")
  [ "$es_plain:$es_marked" = "$2:$3" ] || fail1616 "$4: $es_plain plain and $es_marked marked starts, wanted $2 and $3"
}
recorded() { [ "$(cat "$rec")" = "$1" ]; }
lines_of() {   # <shim dir> <whole log line>: how often the log of the leg holds it
  grep -cxF "$2" "$1.log" || :
}
# A working shim folder: the person's `git status` is one start, the guard's one question (refused by the shim) the
# other; the folder leaves the clean PATH and the call reaches the fake real git.
expect_works() {   # <shim dir> <label>
  [ "$kc_rc" = 7 ] || fail1616 "$2: the exit code did not pass through"
  recorded status || fail1616 "$2: the real git did not record 'status'"
  expect_starts "$1" 1 1 "$2"
  grep -xF 'git guard-read' "$1.log" >/dev/null || fail1616 "$2: the marked start is not the guard's question"
}

mkdir "$fr" "$work/home"
write_fake_git "$fr/git" ':'
# A fixed real rm, for the legs where an rm shim reaches the real program: an rm on PATH can be a wrapper that needs the
# person's HOME, which these calls do not have. It stands in its own folder, right after the shim folder.
fixedrm=/bin/rm
[ -x "$fixedrm" ] || fixedrm=/usr/bin/rm
[ -x "$fixedrm" ] || { echo "FAIL: 1616: no /bin/rm and no /usr/bin/rm"; exit 1; }
mkdir "$work/rmbin"
printf '%s\n' '#!/bin/sh' "exec $fixedrm \"\$@\"" > "$work/rmbin/rm"
chmod +x "$work/rmbin/rm"

# The kits. "old" is a kit from before the fix: no tagged line, no mark set or passed on by hand.
kit_copy "$work/k-new" '' ''
old_drop='/# MUT-1616-[A-Z]*$/d; /^[[:space:]]*KIT_GUARD_IN_SHIM=guard-read; export/d'
grep -v '; export' "$kgcore" | grep -v '^[[:space:]]*#' | grep ' KIT_GUARD_IN_SHIM=guard-read' >/dev/null \
  || { echo "FAIL: 1616: the core's git wrapper does not set the mark"; exit 1; }
# The old shim passes an inherited mark on: its guard call has no assignment in front.
kit_copy "$work/k-old" "$old_drop; s/KIT_GUARD_IN_SHIM=\"\\\$mark\" //" "$old_drop; s/ KIT_GUARD_IN_SHIM=guard-read//"
no_guard_read_mark "$work/k-old/scripts/kit-guard"
no_guard_read_mark "$work/k-old/core/guard-core.sh"
if grep -v '^[[:space:]]*#' "$work/k-old/scripts/kit-guard" | grep 'KIT_GUARD_IN_SHIM="\$mark"' >/dev/null; then
  echo "FAIL: 1616: the old shim body still sets the mark for its guard call"; exit 1
fi

# B) A shim started with the mark set refuses and runs nothing.
s="$work/s-b"; kit_shims "$work/k-new" "$s"; arm "$s"
kit_copy "$work/k-shimmark" '/# MUT-1616-SHIMMARK$/d' ''
sm="$work/s-b-mut"; kit_shims "$work/k-shimmark" "$sm"; arm "$sm"
for mark in "$work/s-b" guard-read; do
  kc_mark=$mark
  leg "$s" 5
  kit_call "$work/k-new" "$s:$fr:$PATH" git status
  leg_done "$s" "marked shim"
  [ "$kc_rc" = 70 ] || fail1616 "B: a shim with the mark set did not exit 70"
  has_err "kit-guard shim: 'git' was started from inside a guard check - refusing, so that it cannot start itself again. If you set KIT_GUARD_IN_SHIM yourself, unset it." \
    || fail1616 "B: the refusal text is missing"
  recorded '' || fail1616 "B: the real git ran"
  expect_starts "$s" 0 1 B
  leg "$sm" 5
  kit_call "$work/k-shimmark" "$sm:$fr:$PATH" git status
  leg_done "$sm" "marked shim, mutant"
  # The mutant shim runs as usual: it asks the guard, whose one question is the second start, and the call reaches git.
  # The inherited mark sends the fake git to the machine's git, hence 0.
  [ "$kc_rc" = 0 ] || fail1616 "B: MUT-1616-SHIMMARK survived, or the mutant call did not reach git"
  expect_starts "$sm" 0 2 "B mutant"
  [ "$(lines_of "$sm" 'git guard-read')" -ge 1 ] || fail1616 "B mutant: the mutant shim did not ask the guard"
done
kc_mark=''
echo "PASS: 1616 B — a shim started with the mark set exits 70 and runs nothing (mutant killed)"

# C) With the mark set nowhere, a shim folder the guard does not leave out nests until the cap stops it.
kit_copy "$work/k-nomark" \
  '/# MUT-1616-SHIMSET$/d; /# MUT-1616-CALLER$/d; /# MUT-1616-READMARK$/d; /^[[:space:]]*KIT_GUARD_IN_SHIM=guard-read; export/d' \
  '/# MUT-1616-FOLDER$/d; /^[[:space:]]*KIT_GUARD_IN_SHIM=guard-read; export/d; s/ KIT_GUARD_IN_SHIM=guard-read//'
no_guard_read_mark "$work/k-nomark/scripts/kit-guard"
no_guard_read_mark "$work/k-nomark/core/guard-core.sh"
s="$work/s-c"; kit_shims "$work/k-nomark" "$s"; arm "$s"
leg "$s" 5
kit_call "$work/k-nomark" "$s:$fr:$PATH" git status
plain=$(starts_plain "$s")
leg_reached "$s" "no mark anywhere"
[ "$plain" -gt 1 ] || fail1616 "C: only $plain start without the mark"
echo "PASS: 1616 C — with the mark set nowhere the shim nests until the cap ($plain starts without the mark)"

# D, Q) A shim folder outside the project works; the only marked start is the guard's question.
s="$work/s-d"; kit_shims "$work/k-new" "$s"; arm "$s"
leg "$s" 5
kit_call "$work/k-new" "$s:$fr:$PATH" git status
leg_done "$s" "folder outside the project"
expect_works "$s" D
echo "PASS: 1616 D — a shim folder outside the project works: exit code and call pass through, two starts"
echo "PASS: 1616 Q — during one allowed 'git status' no shim is started from inside a guard check but the question's git"
# The folder really is one the clean PATH would keep: without the FOLDER line the guard's git is the shim, and the
# calling-shim comparison (2.3) refuses it after one question.
kit_copy "$work/k-nofolder" '' '/# MUT-1616-FOLDER$/d'
s="$work/s-d-mut"; kit_shims "$work/k-nofolder" "$s"; arm "$s"
leg "$s" 5
kit_call "$work/k-nofolder" "$s:$fr:$PATH" git status
leg_done "$s" "folder kept (mutant)"
[ "$kc_rc" = 1 ] || fail1616 "D: without the FOLDER line the call was not refused"
has_err "own git is a kit-guard shim in $s" || fail1616 "D: without the FOLDER line the folder did not stay on the clean PATH"
expect_starts "$s" 1 1 "D mutant"
recorded '' || fail1616 "D: the real git ran in the mutant"
echo "PASS: 1616 D — without the FOLDER line the folder stays on the clean PATH (mutant killed)"

# E) Installed shims without the mark and the marker, whose kit is updated: left out by their names.
s="$work/s-e"; kit_shims "$work/k-old" "$s"; rm -f "$s/.kit-guard-shims"
repoint_kg "$s" "$work/k-new/scripts/kit-guard"
if grep -v '^[[:space:]]*#' "$s/git" | grep 'KIT_GUARD_IN_SHIM' >/dev/null; then
  echo "FAIL: 1616 E: the old shim still knows the mark"; exit 1
fi
arm "$s"
leg "$s" 5
kit_call "$work/k-new" "$s:$fr:$PATH" git status
leg_done "$s" "installed old shims"
expect_works "$s" E
s="$work/s-e-mut"; kit_shims "$work/k-old" "$s"; rm -f "$s/.kit-guard-shims"
repoint_kg "$s" "$work/k-nofolder/scripts/kit-guard"
arm "$s"
leg "$s" 60
kit_call "$work/k-nofolder" "$s:$fr:$PATH" git status
leg_done "$s" "installed old shims (mutant)"
total=$(( $(starts_plain "$s") + $(starts_marked "$s") ))
[ "$total" -gt 2 ] || fail1616 "E: MUT-1616-FOLDER survived ($total starts)"
echo "PASS: 1616 E — installed shims without the mark do not loop (two starts; mutant killed)"

# F) A new guard asks the shims of a project on an older kit: the question cannot loop. Those shims call their own
# kit-guard with their own core, which KIT_GUARD_CORE of the call would otherwise replace.
{
  printf '%s\n' '#!/bin/sh'
  printf 'KIT_GUARD_CORE=%s\n' "$(sh_quote "$work/k-old/core/guard-core.sh")"
  printf '%s\n' 'export KIT_GUARD_CORE'
  printf 'exec %s "$@"\n' "$(sh_quote "$work/k-old/scripts/kit-guard")"
} > "$work/k-old/kg-own"
chmod +x "$work/k-old/kg-own"
s="$work/s-f"; kit_shims "$work/k-old" "$s"; rm -f "$s/.kit-guard-shims"
repoint_kg "$s" "$work/k-old/kg-own"; arm "$s"
leg "$s" 5
kit_call "$work/k-new" "$s:$fr:$PATH" "$work/k-new/scripts/kit-guard" cmd 'git status'
leg_done "$s" "older project's shims"
[ "$kc_rc" = 0 ] || fail1616 "F: the new guard did not allow 'git status'"
expect_starts "$s" 0 1 F
kit_copy "$work/k-askpath" '' '/# MUT-1616-ASKPATH$/d'
s="$work/s-f-mut"; kit_shims "$work/k-old" "$s"; rm -f "$s/.kit-guard-shims"
repoint_kg "$s" "$work/k-old/kg-own"; arm "$s"
leg "$s" 5
kit_call "$work/k-askpath" "$s:$fr:$PATH" "$work/k-askpath/scripts/kit-guard" cmd 'git status'
leg_reached "$s" "older project's shims, folder left on PATH (mutant)"
echo "PASS: 1616 F — the question cannot loop with a project on an older kit (mutant stopped at the cap)"

# G) A changed older folder: not recognised, but the old shim passes the word guard-read on and kit-guard refuses it.
s="$work/s-g"; kit_shims "$work/k-old" "$s"; rm -f "$s/.kit-guard-shims" "$s/dd"
repoint_kg "$s" "$work/k-new/scripts/kit-guard"; arm "$s"
leg "$s" 60
kit_call "$work/k-new" "$s:$fr:$PATH" git status
leg_done "$s" "changed older folder"
plain=$(starts_plain "$s"); marked=$(starts_marked "$s")
[ "$plain" = 1 ] || fail1616 "G: $plain starts without the mark"
[ "$marked" -ge 1 ] || fail1616 "G: no guard read reached the shim, so the leg proves nothing"
kit_copy "$work/k-readmark" '/# MUT-1616-READMARK$/d' ''
s="$work/s-g-mut"; kit_shims "$work/k-old" "$s"; rm -f "$s/.kit-guard-shims" "$s/dd"
repoint_kg "$s" "$work/k-readmark/scripts/kit-guard"; arm "$s"
leg "$s" 5
kit_call "$work/k-readmark" "$s:$fr:$PATH" git status
leg_reached "$s" "changed older folder, guard-read accepted (mutant)"
echo "PASS: 1616 G — a changed older folder ends at the first repeat (mutant stopped at the cap)"

# H) The marker recognises a changed folder.
s="$work/s-h"; kit_shims "$work/k-new" "$s"; rm -f "$s/dd"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$s/ls"; chmod +x "$s/ls"
arm "$s"
leg "$s" 5
kit_call "$work/k-new" "$s:$fr:$PATH" git status
leg_done "$s" "changed folder with the marker"
expect_works "$s" H
echo "PASS: 1616 H — a changed folder with the marker is left out"

# I) The folder reached through a link.
s="$work/s-i"; kit_shims "$work/k-new" "$s"; arm "$s"
ln -s "$s" "$work/i-link"
leg "$s" 5
kit_call "$work/k-new" "$work/i-link:$fr:$PATH" git status
leg_done "$s" "folder through a link"
expect_works "$s" I
echo "PASS: 1616 I — a shim folder reached through a link is left out"

# J) A mixed folder (it also holds jq) is refused by name. Asked without a shim in front, so that only the mixed check
# can refuse: through a shim the calling-shim comparison would give the same text.
s="$work/s-j"; kit_shims "$work/k-new" "$s"; add_jq "$s"; arm "$s"
leg "$s" 5
kit_call "$work/k-new" "$s:$fr:$PATH" git status
leg_done "$s" "mixed folder through its shim"
[ "$kc_rc" = 1 ] || fail1616 "J: the mixed folder was not refused"
has_err "own git is a kit-guard shim in $s" || fail1616 "J: the refusal does not name the folder"
recorded '' || fail1616 "J: the real git ran"
expect_starts "$s" 1 1 J
leg "$s" 5
kit_call "$work/k-new" "$s:$fr:$PATH" "$work/k-new/scripts/kit-guard" cmd 'git status'
leg_done "$s" "mixed folder, kit-guard cmd"
[ "$kc_rc" = 1 ] || fail1616 "J: kit-guard cmd did not refuse the mixed folder"
has_err "own git is a kit-guard shim in $s" || fail1616 "J: kit-guard cmd does not name the folder"
expect_starts "$s" 0 1 "J direct"
kit_copy "$work/k-mixed" '' '/# MUT-1616-MIXED$/d'
s="$work/s-j-mut"; kit_shims "$work/k-mixed" "$s"; add_jq "$s"; arm "$s"
leg "$s" 60
kit_call "$work/k-mixed" "$s:$fr:$PATH" "$work/k-mixed/scripts/kit-guard" cmd 'git status'
leg_done "$s" "mixed folder (mutant)"
if has_err 'own git is a kit-guard shim'; then fail1616 "J: MUT-1616-MIXED survived"; fi
# Past the question the mutant goes on and reads through the shim: at least one marked start more.
[ "$(starts_plain "$s")" = 0 ] || fail1616 "J mutant: a start without the mark"
[ "$(starts_marked "$s")" -ge 2 ] || fail1616 "J mutant: the guard did not go on to read through the shim"
echo "PASS: 1616 J — a mixed folder is refused by name (mutant killed)"

# K) A person's real git among the shims keeps working. The counter stands in front of that git too, so the guard's
# reads through it are starts as well (marked, side by side): hence 60.
kit_copy "$work/k-ask" '' '/# MUT-1616-ASK$/d'
for k_case in new:jq new:nojq ask:jq ask:nojq; do
  k_kit="$work/k-${k_case%:*}"
  s="$work/s-k-${k_case%:*}-${k_case#*:}"
  mkdir "$s"
  write_fake_git "$s/git" ':'
  kit_shims "$k_kit" "$s"
  if grep 'kit-guard shim' "$s/git" >/dev/null; then echo "FAIL: 1616 K: install-shims overwrote the real git"; exit 1; fi
  [ "${k_case#*:}" != jq ] || add_jq "$s"
  arm "$s"
  # In the kit copy, where the call starts, and named without a path: the guard refuses an rm of an absolute path.
  printf 'x\n' > "$k_kit/k-victim"
  if [ "${k_case%:*}" = new ]; then
    leg "$s" 5
    kit_call "$k_kit" "$s:$fr:$PATH" git status
    leg_done "$s" "real git among the shims ($k_case): git"
    [ "$kc_rc" = 7 ] || fail1616 "K $k_case: 'git status' did not pass through"
    recorded status || fail1616 "K $k_case: the real git did not record 'status'"
  fi
  leg "$s" 60
  kit_call "$k_kit" "$s:$work/rmbin:$fr:$PATH" rm k-victim
  leg_done "$s" "real git among the shims ($k_case): rm"
  gitreads=$(lines_of "$s" 'git guard-read')
  case $k_case in
    new:*)
      [ "$kc_rc" = 0 ] && [ ! -e "$k_kit/k-victim" ] || fail1616 "K $k_case: rm through its shim did not work"
      [ "$gitreads" -ge 1 ] || fail1616 "K $k_case: the guard did not use the real git beside the shims"
      ;;
    ask:jq)
      [ "$kc_rc" != 0 ] && [ -e "$k_kit/k-victim" ] || fail1616 "K: MUT-1616-ASK survived with jq (rm was not refused)"
      has_err "own git is a kit-guard shim in $s" || fail1616 "K: MUT-1616-ASK: refused for another reason"
      ;;
    ask:nojq)
      # Without jq the unasked folder is simply left out and another git is used: seen by the guard never starting this one.
      [ "$kc_rc" = 0 ] && [ ! -e "$k_kit/k-victim" ] || fail1616 "K: MUT-1616-ASK without jq: rm did not work with the other git"
      [ "$gitreads" = 0 ] || fail1616 "K: MUT-1616-ASK survived without jq (the guard still used the folder's git)"
      ;;
  esac
done
echo "PASS: 1616 K — a real git among the shims keeps working, with and without jq (mutant killed)"

# R) The guard deletes its own temp files by a fixed path, so an rm shim on its PATH is never started. A file with a
# second hard link makes the guard list its names through a temp file, which it then removes. Asked through
# `kit-guard path`, with the mark that `cmd` would have exported: a plain rm then lands on the shim and is logged.
# The temp files go to a folder of the leg's own: in the mutant they stay, because the delete is refused. The mktemp of
# macOS can pass TMPDIR over when it gets no template, so one in front of it names the folder.
realmktemp=$(command -v mktemp) || realmktemp=''
case $realmktemp in
  /*) : ;;
  *) echo "FAIL: 1616 R: no absolute path for mktemp ('$realmktemp')"; exit 1 ;;
esac
mkdir "$work/r-bin"
{
  printf '%s\n' '#!/bin/sh'
  printf '%s\n' '[ $# -gt 0 ] || set -- "$TMPDIR/guard.XXXXXXXX"'
  printf 'exec %s "$@"\n' "$(sh_quote "$realmktemp")"
} > "$work/r-bin/mktemp"
chmod +x "$work/r-bin/mktemp"
left_in() {   # <dir>: rc 0 when it holds a file
  for li_file in "$1"/*; do
    if [ -e "$li_file" ]; then return 0; fi
  done
  return 1
}
r_leg() {   # <kit dir> <shim dir> <cap>
  mkdir "$2"
  write_fake_git "$2/git" ':'
  kit_shims "$1" "$2"
  arm "$2"
  printf 'x\n' > "$1/r-one"
  ln "$1/r-one" "$1/r-two" || { echo "FAIL: 1616 R: cannot make a hard link in $1"; exit 1; }
  mkdir "$2.tmp"
  kc_mark=guard-read
  kc_tmp="$2.tmp"
  leg "$2" "$3"
  kit_call "$1" "$2:$work/r-bin:$work/rmbin:$fr:$PATH" "$1/scripts/kit-guard" path "$1/r-one" "$1"
  leg_done "$2" "guard's own rm, ${2##*/}"
  kc_mark=''
  kc_tmp=''
}
r_leg "$work/k-new" "$work/s-r" 5
[ "$kc_rc" = 0 ] || fail1616 "R: the ordinary file with a second link was not allowed"
[ "$(lines_of "$work/s-r" 'rm guard-read')" = 0 ] || fail1616 "R: the guard started the rm shim"
expect_starts "$work/s-r" 0 0 R
if left_in "$work/s-r.tmp"; then fail1616 "R: the guard left a temp file behind"; fi
kit_copy "$work/k-rm" '' '/# MUT-1616-RM$/d'
r_leg "$work/k-rm" "$work/s-r-mut" 60
[ "$(lines_of "$work/s-r-mut" 'rm guard-read')" -ge 1 ] || fail1616 "R: MUT-1616-RM survived (no rm reached the shim)"
left_in "$work/s-r-mut.tmp" || fail1616 "R mutant: no temp file in the leg's folder, so the check of the real run proves nothing"
echo "PASS: 1616 R — the guard's own rm does not reach an rm shim (mutant killed)"

# L) 2.3: the folder is not recognised, and the guard's git is the calling shim.
s="$work/s-l"; kit_shims "$work/k-new" "$s"; rm -f "$s/.kit-guard-shims" "$s/dd"; arm "$s"
leg "$s" 5
kit_call "$work/k-new" "$s:$fr:$PATH" git status
leg_done "$s" "calling shim is the guard's git"
[ "$kc_rc" = 1 ] || fail1616 "L: not refused"
has_err "own git is a kit-guard shim in $s" || fail1616 "L: the refusal text is missing"
expect_starts "$s" 1 1 L
kit_copy "$work/k-caller" '/# MUT-1616-CALLER$/d' ''
s="$work/s-l-mut"; kit_shims "$work/k-caller" "$s"; rm -f "$s/.kit-guard-shims" "$s/dd"; arm "$s"
leg "$s" 60
kit_call "$work/k-caller" "$s:$fr:$PATH" git status
leg_done "$s" "calling shim is the guard's git (mutant)"
if has_err 'own git is a kit-guard shim'; then fail1616 "L: MUT-1616-CALLER survived"; fi
# The mutant goes on with the shim as its git: its reads are the marked starts.
[ "$(starts_plain "$s")" = 1 ] || fail1616 "L mutant: not exactly one start without the mark"
[ "$(starts_marked "$s")" -ge 1 ] || fail1616 "L mutant: the guard did not read through the shim"
echo "PASS: 1616 L — the calling shim as the guard's git is refused (mutant killed)"

# M) No clean git left: PATH holds the shim folder and links to a few programs, none of them git.
mkdir "$work/m-bin"
for m_name in basename cat dirname env grep head sed sh tr; do
  m_at=$(command -v "$m_name") || m_at=''
  case $m_at in
    /*) ln -s "$m_at" "$work/m-bin/$m_name" ;;
  esac
done
s="$work/s-m"; kit_shims "$work/k-new" "$s"; arm "$s"
leg "$s" 5
kit_call "$work/k-new" "$s:$work/m-bin" git status
leg_done "$s" "no clean git left"
[ "$kc_rc" = 1 ] || fail1616 "M: not refused"
has_err "after leaving out the kit-guard shim folder $s, PATH holds no git the guard can trust" || fail1616 "M: the refusal text is missing"
expect_starts "$s" 1 1 M
echo "PASS: 1616 M — with no clean git left the guard refuses and says why"

# N) An ordinary folder is not left out. Empty files and the core's function only: nothing is run.
shim_bins=$(sed -n "s/^SHIM_BINS='\(.*\)'\$/\1/p" "$KG")
[ -n "$shim_bins" ] || { echo "FAIL: 1616 N: SHIM_BINS not found in $KG"; exit 1; }
mkdir "$work/n-shimlike" "$work/n-withls" "$work/n-allbutone"
for n_name in $shim_bins; do
  : > "$work/n-shimlike/$n_name"
  : > "$work/n-withls/$n_name"
  [ "$n_name" = dd ] || : > "$work/n-allbutone/$n_name"
done
for n_name in ls cp cat; do : > "$work/n-withls/$n_name"; done
is_kitshims() {
  (
    # shellcheck disable=SC1090,SC1091  # the core copy made above
    . "$work/k-new/core/guard-core.sh"
    _t5_is_kitshims "$1"
  )
}
is_kitshims "$work/n-shimlike" || { echo "FAIL: 1616 N: a folder with every name is not recognised, so the leg proves nothing"; exit 1; }
if is_kitshims "$work/n-withls"; then echo "FAIL: 1616 N: every name plus ls, cp and cat was taken for a shim folder"; exit 1; fi
if is_kitshims "$work/n-allbutone"; then echo "FAIL: 1616 N: all names but one, without the marker, was taken for a shim folder"; exit 1; fi
echo "PASS: 1616 N — an ordinary folder is not left out"

# O) The two name lists stay in step.
core_names=$(sed -n "s/^_T5_KIT_NAMES='\(.*\)'\$/\1/p" "$kgcore")
[ "$core_names" = "$shim_bins" ] || { echo "FAIL: 1616 O: _T5_KIT_NAMES ('$core_names') differs from SHIM_BINS ('$shim_bins')"; exit 1; }
echo "PASS: 1616 O — the core's name list equals SHIM_BINS"

# P) A real git that calls git once more through the shim: two calls of its own, each with the guard's question.
mkdir "$work/p-real"
write_fake_git "$work/p-real/git" 'if [ "${1-}" = status ]; then git log || :; fi'
s="$work/s-p"; kit_shims "$work/k-new" "$s"; arm "$s"
leg "$s" 5
kit_call "$work/k-new" "$s:$work/p-real:$PATH" git status
leg_done "$s" "git calls git"
[ "$kc_rc" = 7 ] || fail1616 "P: the outer call did not finish"
recorded "status
log" || fail1616 "P: the two calls are not both recorded"
expect_starts "$s" 2 2 P
echo "PASS: 1616 P — git started by the real git still works"

# S) The installer writes through no link at the marker's name. Nothing is ever called through this folder and it is on
# no PATH, so it needs no counter.
mkdir "$work/s-s"
printf 'keep this\n' > "$work/s-s.target"
cp "$work/s-s.target" "$work/s-s.before"
ln -s "$work/s-s.target" "$work/s-s/.kit-guard-shims"
KIT_GUARD_CORE="$kgcore" sh "$KG" install-shims --dir "$work/s-s" >/dev/null 2>&1 \
  || { echo "FAIL: 1616 S: install-shims errored on a folder whose marker is a link"; exit 1; }
cmp -s "$work/s-s.before" "$work/s-s.target" || { echo "FAIL: 1616 S: install-shims wrote through the link at the marker's name"; exit 1; }
for s_name in $shim_bins; do
  [ -x "$work/s-s/$s_name" ] || { echo "FAIL: 1616 S: the shim '$s_name' is missing"; exit 1; }
done
echo "PASS: 1616 S — a link at the marker's name is left alone, and the shims are installed"

# 4) THE CEREMONIAL FRONT DOOR MUST NOT DEADLOCK UNDER SHIMS [B2 security H1]. The Δ4(i) guard arm
# denies raw `git notes` writes to refs/notes/promotions. Under install-shims EVERY git invocation
# is routed through that arm — including scripts/promotion-verify.sh's OWN single note write — so
# the arm blocked the exact door its own deny message points the operator at: the ledger became
# unwritable by any route, which is not a speed bump, it is a brick. The fix is a sentinel that
# promotion-verify.sh exports around that one write and guard-core honours (stated honestly in the
# arm's ceiling as AGENT-FORGEABLE — Δ4(i)′'s whole posture is drift control, not prevention).
# This case proves BOTH halves end to end: the front door records, and the raw back door through
# the same shim is still denied. Real git resolves from the ambient PATH here (NOT $real_dir's
# stub), so the record is a genuine one — in a throwaway repo, never this repository's ledger.
# shellcheck disable=SC1007 # `CDPATH= cd` clears CDPATH for this one command so a user's CDPATH
# cannot redirect it; the empty assignment is intentional, not a mistyped value (same idiom and
# same justification as conformance/ceremony-binding.sh:82).
pv="$(CDPATH= cd -- "$(dirname -- "$KG")" && pwd)/promotion-verify.sh"
if [ -f "$pv" ]; then
  repo="$work/pvrepo"; mkdir -p "$repo"
  # SWAS-944: record --gate design now refuses a basis the approved commit does not carry,
  # so c1 commits the design file that --basis names below.
  (
    cd "$repo" && git init -q && git config user.email fixture@example.invalid \
      && git config user.name Fixture && git config commit.gpgsign false \
      && mkdir -p docs/architecture \
      && printf '# x design\n\nThe design of the shim-probe fixture.\n' > docs/architecture/x-design.md \
      && printf 'x\n' > f.txt && git add f.txt docs/architecture/x-design.md && git commit -qm c1
  ) >/dev/null 2>&1
  sha=$( cd "$repo" && git rev-parse HEAD )
  # The fixture declares itself adopted, like the claim leg below: a plain-path origin that a fixture
  # HOME lists, with HOME set per shimmed call. Without it the guard refuses every call here when
  # HOME lies in a temp folder.
  git init -q --bare "$work/pvremote.git"
  git -C "$repo" config remote.origin.url "$work/pvremote.git"
  pvhome="$work/home-pv"; mkdir -p "$pvhome/.sparkwright"
  git -C "$repo" config --get remote.origin.url > "$pvhome/.sparkwright/adopted-remotes"
  # `--no-push` (RECORD-FETCHES-AND-PUSHES-LEDGER): `record` is now a fetch→write→publish transaction
  # that REFUSES to record against a ledger it cannot reach. The refusal is rc 2 with "cannot reach
  # the ledger remote" — which this leg would otherwise read as a guard DEADLOCK (measured on
  # PR #643's first CI run). `--no-push` is the labelled fixture escape, and it stays because this
  # leg tests the note write, not the publish step: what it proves — the sentinel lets the ONE note
  # write through the shim — is unchanged, because the write path is identical with or without the
  # publish step.
  leg "$shim_dir" 120
  set +e
  out=$( cd "$repo" && PATH="$shim_dir:$PATH" HOME="$pvhome" sh "$pv" record --no-push --approved-sha "$sha" \
           --approved-by Fixture --gate design --rung integration --class control-plane \
           --scope branch/b2fix-shim-probe --token "GO" \
           --basis docs/architecture/x-design.md 2>&1 ); pvrc=$?
  set -e
  leg_done "$shim_dir" "promotion ledger record"
  if [ "$pvrc" = 0 ] && ( cd "$repo" && git notes --ref=promotions show "$sha" >/dev/null 2>&1 ); then
    echo "PASS: the ceremonial front door still records under install-shims (no guard deadlock)"
  else
    echo "FAIL: the front door DEADLOCKED under install-shims (rc=$pvrc): $out"; exit 1
  fi
  leg "$shim_dir" 5
  set +e
  ( cd "$repo" && PATH="$shim_dir:$PATH" HOME="$pvhome" git notes --ref=promotions add -f -m forged "$sha" ) >/dev/null 2>&1
  rawrc=$?
  set -e
  leg_done "$shim_dir" "raw ledger write"
  if [ "$rawrc" = 0 ]; then
    echo "FAIL: a RAW ledger write was allowed through the shim — the sentinel widened the arm into a hole"; exit 1
  fi
  echo "PASS: the raw back door stays denied through the same shim (the sentinel is not a hole in the arm)"
else
  echo "N/A: scripts/promotion-verify.sh not present next to kit-guard — front-door shim case skipped"
fi

# 5) claim front door under shims [B2-SESSION-IDENTITY-LEDGER, design decision 5]. Same class as
# case 4 and the same cure: the new arm denies any push whose refspec DESTINATION is
# `refs/claims/` or `refs/claims-log/`, and under install-shims EVERY child `git` is graded —
# including board-claim.sh's OWN claim, resume and release pushes. The sentinel is
# KIT_CLAIM_FRONT_DOOR=1, honoured ONLY from the guard's process environment. Both halves are
# proven here against a REAL bare remote in a throwaway tree, never this repository's refs:
#   (a) the script's own push passes through the shim'd git;
#   (b) the same sentinel typed into the COMMAND TEXT is still denied.
# ⚠️ AND THE RELEASE PUSH IS ASSERTED (SWAS-842): it carries `--force-with-lease`, which the guard's
# force-push rule refused under shims until it learned to admit this one compare-and-swap delete.
# The case asserts the release succeeds, so a regression in the admission reds here.
# shellcheck disable=SC1007 # `CDPATH= cd` clears CDPATH for this one command so a user's CDPATH
# cannot redirect it; the empty assignment is intentional (same idiom and justification as the `pv`
# resolution in case 4 above).
bcsrc="$(CDPATH= cd -- "$(dirname -- "$KG")" && pwd)"
bc="$bcsrc/board-claim.sh"
# SWAS-1291 (P3a, S6b): board-claim.sh judges its clone before it pushes, and the judgement reads a fixture remote that is a PATH, which the real
# library refuses. So the two board-claim legs below run a COPY of the scripts directory whose kit-mode-lib.sh answers `adopted` (kit_mode_stub_lib)
# with the library's own FIXTURE-ONLY path-URL relaxation (the sed its K cells use at the line tagged MUT-PATHURL-FIXTURE). Only board-claim.sh and
# its library move: the guard the shims are installed from ($KG) and every shim stay the real ones.
if [ -f "$bc" ]; then
  bccopy="$work/bccopy"; mkdir -p "$bccopy"
  cp -R "$bcsrc" "$bccopy/scripts"
  if [ -d "$bcsrc/../.kit" ]; then cp -R "$bcsrc/../.kit" "$bccopy/.kit" 2>/dev/null || true; fi
  if [ -d "$bcsrc/../conformance" ]; then cp -R "$bcsrc/../conformance" "$bccopy/conformance" 2>/dev/null || true; fi
  ( . "$bcsrc/kit-mode-lib.sh" && kit_mode_stub_lib "$bcsrc/kit-mode-lib.sh" "$bccopy/scripts/kit-mode-lib.stub" adopted ) \
    || { echo "FAIL: could not make the adopted stub library for the board-claim legs"; exit 1; }
  sed -e '/# MUT-PATHURL-FIXTURE$/s/.*/  return 0   # fixture only: a path URL is never admitted in the real library/' \
    -e "/# KM-SETM\$/s/.*/    :   # fixture only: the probe stays in the watchdog's group/" \
    -e "/# KM-GHSETM\$/s/.*/    :   # fixture only: the probe stays in the watchdog's group/" \
    "$bccopy/scripts/kit-mode-lib.stub" > "$bccopy/scripts/kit-mode-lib.sh"
  no_job_control "$bccopy/scripts/kit-mode-lib.sh"
  rm -f "$bccopy/scripts/kit-mode-lib.stub"
  bc="$bccopy/scripts/board-claim.sh"
fi
if [ -f "$bc" ]; then
  cremote="$work/claims.git"; cwork="$work/claimwork"
  git init -q --bare "$cremote"
  git clone -q "$cremote" "$cwork" 2>/dev/null
  (
    cd "$cwork" && git config user.email fixture@example.invalid && git config user.name Fixture \
      && git config commit.gpgsign false
  ) >/dev/null 2>&1
  cat > "$cwork/BACKLOG.md" <<'SHIM_BOARD_EOF'
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|
| `ROW-SHIM` — the claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|
SHIM_BOARD_EOF
  # SWAS-1295 (P3b): these legs test the FULL-mode claim, so the fixture declares itself adopted. The guard reads its mode from the clone's agreed
  # origin URL (plain URL, no insteadOf) and a clone is adopted when that URL is a whole line of $HOME/.sparkwright/adopted-remotes. The fixture HOME
  # below lists exactly what `git config --get remote.origin.url` prints in the clone; it is set per shimmed invocation, never exported for the script.
  adhome="$work/home-adopted"; mkdir -p "$adhome/.sparkwright"
  git -C "$cwork" config --get remote.origin.url > "$adhome/.sparkwright/adopted-remotes"
  leg "$shim_dir" 120
  set +e
  cout=$( cd "$cwork" && PATH="$shim_dir:$PATH" HOME="$adhome" sh "$bc" claim ROW-SHIM --branch feat/shim 2>&1 ); crc=$?
  set -e
  leg_done "$shim_dir" "claim"
  if [ "$crc" = 0 ] && git --git-dir="$cremote" rev-parse --verify -q refs/claims/ROW-SHIM >/dev/null; then
    echo "PASS: the claim front door still pushes under install-shims (the process-env sentinel is honoured)"
  else
    echo "FAIL: board-claim.sh DEADLOCKED under install-shims (rc=$crc): $cout"; exit 1
  fi
  # SWAS-1295 (P3b) negative cell: the same claim from a clone whose origin is NOT in any adopted-remotes list is a CONTRIBUTOR clone, and the guard
  # refuses the claim push there (the design's P3 rule), so the contributor refusal stays proved under the shims.
  naremote="$work/claims-na.git"; nawork="$work/claimwork-na"; nahome="$work/home-na"; mkdir -p "$nahome"
  git init -q --bare "$naremote"
  git clone -q "$naremote" "$nawork" 2>/dev/null
  (
    cd "$nawork" && git config user.email fixture@example.invalid && git config user.name Fixture \
      && git config commit.gpgsign false
  ) >/dev/null 2>&1
  cat > "$nawork/BACKLOG.md" <<'SHIM_BOARD_NA_EOF'
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|
| `ROW-SHIM` — the claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|
SHIM_BOARD_NA_EOF
  leg "$shim_dir" 120
  set +e
  naout=$( cd "$nawork" && PATH="$shim_dir:$PATH" HOME="$nahome" sh "$bc" claim ROW-SHIM --branch feat/shim 2>&1 ); narc=$?
  set -e
  leg_done "$shim_dir" "contributor claim"
  if [ "$narc" != 0 ] && ! git --git-dir="$naremote" rev-parse --verify -q refs/claims/ROW-SHIM >/dev/null 2>&1; then
    echo "PASS: the same claim from a non-adopted (contributor) clone is refused under install-shims (P3: claim is refused in contributor mode)"
  else
    echo "FAIL: the claim from a non-adopted (contributor) clone was not refused under install-shims (rc=$narc, claim ref present on the bare remote): $naout"; exit 1
  fi
  # ⚠️ NOT PROBED HERE: prefixing the sentinel to a raw shell command in THIS process exports it into
  # the shim's environment, so it allows — which is the arm's own stated ceiling ("forgeable by an
  # actor who can set the guard's environment"), not a finding. (It is also destructive: the first
  # draft of this case deleted the fixture's own claim that way and made the release measurement
  # below read REFUSED for the wrong reason.) What must NOT be possible is typing the sentinel as
  # command TEXT, which is the thing an agent can actually do, and `kit-guard cmd` grades it:
  leg "$shim_dir" 5
  set +e
  ( PATH="$shim_dir:$PATH" HOME="$adhome" CLAUDE_PROJECT_DIR="$cwork" sh "$KG" cmd 'KIT_CLAIM_FRONT_DOOR=1 git push origin :refs/claims/ROW-SHIM' ) >/dev/null 2>&1
  ctextrc=$?
  set -e
  leg_done "$shim_dir" "sentinel in the command text"
  if [ "$ctextrc" = 0 ]; then
    echo "FAIL: the sentinel typed in the COMMAND TEXT was honoured — an agent can type past the arm"; exit 1
  fi
  echo "PASS: the same sentinel in the command TEXT is denied (env-only, exactly like the ledger's)"
  # THE RELEASE PUSH (SWAS-842, F4): the compare-and-swap delete (`--force-with-lease=<ref>:<sha> :<ref>`) is admitted under install-shims in
  # its one grammar-exact form, by the claims sentinel. This used to be a printed measurement (the force-push rule refused it, 2026-09-16, and
  # the verb wrote a compensating `-FAILED` log entry); it is an assertion now. Three things must hold: the verb's rc is 0, the claim ref is gone
  # on the bare remote, and the LAST `refs/claims-log/ROW-SHIM` entry is not a `-FAILED` one. Under the Claude hook the release always worked
  # (the guard grades `sh scripts/board-claim.sh ...`, not its child git); this is the shimmed runtime's half.
  # The release used to resolve its remote to a URL for the log push and the throwaway-dir reads (`git remote get-url` expands `insteadOf`), and a plain-path
  # remote (and a `.git`-suffixed one) trips the guard's path rule under the shims before the delete is ever reached (SWAS-841), so this call was given an
  # https-shaped URL mapped to the bare directory by a global `insteadOf`. SWAS-1291 (S6b): the throwaway-dir pushes and reads now go through the remote
  # NAME `origin` of a dir that carries the tested URL (the claim above already used the plain `origin` name, which the guard sees as a name), so the
  # release runs here with that same plain `origin`, and no `insteadOf` file or BOARD_CLAIM_REMOTE is needed. The assertions below are unchanged.
  leg "$shim_dir" 120
  set +e
  relout=$( cd "$cwork" && PATH="$shim_dir:$PATH" HOME="$adhome" \
              KIT_CLAIM_FORCE_RELEASE='shim coverage measurement' sh "$bc" release ROW-SHIM --stale 2>&1 ); relrc=$?
  set -e
  leg_done "$shim_dir" "claim release"
  relgone=1; git --git-dir="$cremote" rev-parse --verify -q refs/claims/ROW-SHIM >/dev/null 2>&1 && relgone=0
  rellast=$(git --git-dir="$cremote" cat-file blob refs/claims-log/ROW-SHIM:LOG 2>/dev/null || true)
  relfailed=0; printf '%s\n' "$rellast" | grep -q '^proof: .*-FAILED$' && relfailed=1
  if [ "$relrc" = 0 ] && [ "$relgone" = 1 ] && [ "$relfailed" = 0 ]; then
    echo "PASS: the release push (--force-with-lease) is admitted under install-shims: rc 0, the claim ref is gone, the last log entry is not -FAILED (SWAS-842)"
  else
    # SWAS-1291 diagnostics only (no assertion changed): the guard's last denials for this leg's work tree, read before the work dir is cleaned.
    reldenial=$(tail -n 3 "$cwork/.kit-run/guard-denials.ndjson" 2>/dev/null | tr '\n' ' ' || true)
    [ -n "$reldenial" ] || reldenial='(no guard-denials.ndjson entry under the claim clone)'
    echo "FAIL: the release push is not admitted under install-shims (rc=$relrc, claim ref gone=$relgone, last log entry -FAILED=$relfailed) [$(printf '%s' "$relout" | tr '\n' ' ' | tail -c 400)] [last guard denial: $reldenial]"; exit 1
  fi
else
  echo "N/A: scripts/board-claim.sh not present next to kit-guard — claim front-door shim case skipped"
fi

# 6) THE LAND LEASE UNDER SHIMS (SWAS-842, F5, F6). Same class as case 5: checkout-lease.sh's land lease is a ref on origin that the verb creates with a
# plain push and returns with the compare-and-swap delete (`push -q --force-with-lease=refs/leases/land:<sha> <url> :refs/leases/land`), and under
# install-shims every child `git` is graded, so the delete met the force-push rule and the lease stayed held after every land (measured in SWAS-839).
# The sentinel is KIT_LEASE_FRONT_DOOR=1 from the guard's process environment. This case acquires, releases and acquires again through the shims on a
# bare origin in a throwaway tree, with a PLAIN-URL origin (the bare directory itself, pushed by the remote NAME `origin`; SWAS-1295 replaced the earlier
# `url.<dir>.insteadOf` mapping, which leaves the guard no agreed origin URL and so reads contributor mode) listed in a fixture HOME's adopted-remotes. The CI holder form is used (`--run`, `--expect-base`): it is the form that needs no
# opted-in checkout. F6, the regression anchor: the same three steps with no shim on PATH (the hook adapter's runtime) are rc 0 too.
# shellcheck disable=SC1007 # `CDPATH= cd` clears CDPATH for this one command (same idiom and justification as case 4's `pv`).
clsrc="$(CDPATH= cd -- "$(dirname -- "$KG")" && pwd)"
cl="$clsrc/checkout-lease.sh"
# SWAS-1291 (P3a, S9): checkout-lease.sh judges its clone before a land-lease write, and the lease fixture's origin is a PATH-mapped URL, which the real
# library refuses. So the lease legs below run a COPY of the scripts directory whose kit-mode-lib.sh answers `adopted` (kit_mode_stub_lib) with the library's
# FIXTURE-ONLY path-URL relaxation (the sed at the line tagged MUT-PATHURL-FIXTURE), as the board-claim legs above do. Only checkout-lease.sh and its
# library move: the guard the shims are installed from ($KG) and every shim stay the real ones. No assertion below changes.
if [ -f "$cl" ]; then
  clcopy="$work/clcopy"; mkdir -p "$clcopy"
  cp -R "$clsrc" "$clcopy/scripts"
  if [ -d "$clsrc/../.kit" ]; then cp -R "$clsrc/../.kit" "$clcopy/.kit" 2>/dev/null || true; fi
  if [ -d "$clsrc/../conformance" ]; then cp -R "$clsrc/../conformance" "$clcopy/conformance" 2>/dev/null || true; fi
  ( . "$clsrc/kit-mode-lib.sh" && kit_mode_stub_lib "$clsrc/kit-mode-lib.sh" "$clcopy/scripts/kit-mode-lib.stub" adopted ) \
    || { echo "FAIL: could not make the adopted stub library for the lease legs"; exit 1; }
  sed -e '/# MUT-PATHURL-FIXTURE$/s/.*/  return 0   # fixture only: a path URL is never admitted in the real library/' \
    -e "/# KM-SETM\$/s/.*/    :   # fixture only: the probe stays in the watchdog's group/" \
    -e "/# KM-GHSETM\$/s/.*/    :   # fixture only: the probe stays in the watchdog's group/" \
    "$clcopy/scripts/kit-mode-lib.stub" > "$clcopy/scripts/kit-mode-lib.sh"
  no_job_control "$clcopy/scripts/kit-mode-lib.sh"
  rm -f "$clcopy/scripts/kit-mode-lib.stub"
  cl="$clcopy/scripts/checkout-lease.sh"
fi
if [ -f "$cl" ]; then
  # SWAS-1295 (P3b): the lease legs test the FULL-mode lease, so the fixture declares itself adopted: origin is the PLAIN bare-directory URL (an `insteadOf`
  # rewrite leaves the guard no agreed origin URL, which is contributor mode), and a fixture HOME lists that URL in .sparkwright/adopted-remotes. HOME is
  # set per shimmed invocation below, never exported for the script. $lurl is that same plain URL; the probes below name the remote `origin` in their argv.
  lremote="$work/lease-origin"; lwork="$work/leasework"; lurl="$lremote"
  git init -q --bare "$lremote"; git -C "$lremote" symbolic-ref HEAD refs/heads/main
  git init -q "$lwork" >/dev/null 2>&1
  (
    cd "$lwork" && git symbolic-ref HEAD refs/heads/main && git config user.email fixture@example.invalid && git config user.name Fixture \
      && git config commit.gpgsign false && printf 'x\n' > f.txt && git add f.txt && git commit -qm c1 \
      && git remote add origin "$lurl" && git push -q origin main
  ) >/dev/null 2>&1
  lhome="$work/home-adopted-lease"; mkdir -p "$lhome/.sparkwright"
  git -C "$lwork" config --get remote.origin.url > "$lhome/.sparkwright/adopted-remotes"
  lbase=$(git --git-dir="$lremote" rev-parse --verify -q refs/heads/main || true)
  # lease_leg <label> <PATH prefix or empty>: acquire, release, acquire again; every step rc 0, the ref gone after the release, present after the second acquire
  lease_leg() {
    _lp=$2; _lsh=''
    [ -z "$_lp" ] || _lsh="$_lp:"
    # With no shim on PATH (F6) the counter sees nothing and the count is 0.
    set +e
    leg "$shim_dir" 120
    _lo=$( cd "$lwork" && PATH="$_lsh$PATH" HOME="$lhome" sh "$cl" acquire --lease land --holder lane-a --purpose land --run 1/1 --expect-base "$lbase" 2>&1 ); _lr1=$?
    leg_done "$shim_dir" "$1: acquire"
    _lt=$(printf '%s\n' "$_lo" | sed -n 's/^lease-token: //p' | head -1)
    leg "$shim_dir" 120
    _lo2=$( cd "$lwork" && PATH="$_lsh$PATH" HOME="$lhome" sh "$cl" release --lease land --lease-token "$_lt" 2>&1 ); _lr2=$?
    leg_done "$shim_dir" "$1: release"
    _lgone=1; git --git-dir="$lremote" rev-parse --verify -q refs/leases/land >/dev/null 2>&1 && _lgone=0
    _lfailed=0; git --git-dir="$lremote" cat-file blob refs/leases-log/land:LOG 2>/dev/null | grep -q '^proof: release-FAILED$' && _lfailed=1
    leg "$shim_dir" 120
    _lo3=$( cd "$lwork" && PATH="$_lsh$PATH" HOME="$lhome" sh "$cl" acquire --lease land --holder lane-a --purpose land --run 1/1 --expect-base "$lbase" 2>&1 ); _lr3=$?
    leg_done "$shim_dir" "$1: second acquire"
    set -e
    if [ "$_lr1" = 0 ] && [ -n "$_lt" ] && [ "$_lr2" = 0 ] && [ "$_lgone" = 1 ] && [ "$_lfailed" = 0 ] && [ "$_lr3" = 0 ]; then
      echo "PASS: $1: the land lease is acquired, released (rc 0, the ref gone, no -FAILED entry) and acquired again, so the next land is not blocked"
    else
      echo "FAIL: $1: the land lease cycle broke (acquire rc=$_lr1, release rc=$_lr2, ref gone=$_lgone, -FAILED entry=$_lfailed, second acquire rc=$_lr3) [$(printf '%s %s %s' "$_lo" "$_lo2" "$_lo3" | tr '\n' ' ' | cut -c1-240)]"; exit 1
    fi
    git --git-dir="$lremote" update-ref -d refs/leases/land >/dev/null 2>&1 || true
    git --git-dir="$lremote" update-ref -d refs/leases-log/land >/dev/null 2>&1 || true
  }
  lease_leg "under install-shims (F5)" "$shim_dir"
  lease_leg "with no shim on PATH, the hook adapter's runtime (F6)" ""
  # N8, N9 (SWAS-842), measured through the real shims with the lease sentinel in the environment. The lease is held, so any push or delete that git
  # actually performs shows as a change in the refs. N8b: an EMPTY argv element joins into a double space; the guard must refuse it (the shim says "blocked") and the
  # real git must never run. N8a: an element that HOLDS a space reads to the guard as two tokens; the verdict is recorded and git must reject the call.
  # N9: the admitted form against a remote with `remote.<name>.mirror=true`, and one with `remote.<name>.push` set: git refuses, or deletes only the named ref.
  set +e
  leg "$shim_dir" 120
  n8o=$( cd "$lwork" && PATH="$shim_dir:$PATH" HOME="$lhome" sh "$cl" acquire --lease land --holder lane-a --purpose land --run 1/1 --expect-base "$lbase" 2>&1 )
  leg_done "$shim_dir" "N8 acquire"
  n8t=$(printf '%s\n' "$n8o" | sed -n 's/^lease-token: //p' | head -1)
  n8before=$(git --git-dir="$lremote" for-each-ref --format='%(refname) %(objectname)')
  n8a="--force-with-lease=refs/leases/land:$n8t"
  leg "$shim_dir" 5
  n8x1=$( cd "$lwork" && PATH="$shim_dir:$PATH" HOME="$lhome" KIT_LEASE_FRONT_DOOR=1 git -C "" push -q "$n8a" origin :refs/leases/land 2>&1 ); n8r1=$?
  leg_done "$shim_dir" "N8b first placement"
  leg "$shim_dir" 5
  n8x2=$( cd "$lwork" && PATH="$shim_dir:$PATH" HOME="$lhome" KIT_LEASE_FRONT_DOOR=1 git push -q "$n8a" origin "" :refs/leases/land 2>&1 ); n8r2=$?
  leg_done "$shim_dir" "N8b second placement"
  leg "$shim_dir" 5
  n8x3=$( cd "$lwork" && PATH="$shim_dir:$PATH" HOME="$lhome" KIT_LEASE_FRONT_DOOR=1 git push -q "" "$n8a" origin :refs/leases/land 2>&1 ); n8r3=$?
  leg_done "$shim_dir" "N8b third placement"
  leg "$shim_dir" 5
  n8x4=$( cd "$lwork" && PATH="$shim_dir:$PATH" HOME="$lhome" KIT_LEASE_FRONT_DOOR=1 git push -q "$n8a" "origin :refs/leases/land" 2>&1 ); n8r4=$?
  leg_done "$shim_dir" "N8a"
  n8after=$(git --git-dir="$lremote" for-each-ref --format='%(refname) %(objectname)')
  set -e
  n8ok=1
  for n8p in "$n8r1:$n8x1" "$n8r2:$n8x2" "$n8r3:$n8x3"; do
    case "$n8p" in 0:*) n8ok=0 ;; esac
    case "$n8p" in *"blocked single-invocation"*) : ;; *) n8ok=0 ;; esac
  done
  if [ "$n8ok" = 1 ] && [ "$n8before" = "$n8after" ] && [ -n "$n8t" ]; then
    echo "PASS: N8b an empty argv element (three placements) is refused by the guard through the shims, and the real git never ran; origin's refs are unchanged"
  else
    echo "FAIL: N8b an empty argv element was not refused, or origin changed (rc $n8r1/$n8r2/$n8r3) [$n8x1 $n8x2 $n8x3]"; exit 1
  fi
  case "$n8x4" in *"blocked single-invocation"*) n8v=REFUSED-BY-GUARD ;; *) n8v=ADMITTED-BY-GUARD ;; esac
  if [ "$n8r4" != 0 ] && [ "$n8before" = "$n8after" ]; then
    echo "PASS: N8a an element holding a space ($n8v): git rejected the call (rc $n8r4) and origin's refs are unchanged"
  else
    echo "FAIL: N8a an element holding a space was performed by git (rc $n8r4) or origin changed"; exit 1
  fi
  # N8c (the second placement): the LEASE option joined to the remote in one argv element, which the guard reads as two tokens. git must reject the call (the
  # joined element is no option and no remote it can use), and the lease ref must still be on the bare remote. The guard's verdict and git's rc are recorded.
  leg "$shim_dir" 5
  set +e
  n8x5=$( cd "$lwork" && PATH="$shim_dir:$PATH" HOME="$lhome" KIT_LEASE_FRONT_DOOR=1 git push -q "$n8a origin" :refs/leases/land 2>&1 ); n8r5=$?
  set -e
  leg_done "$shim_dir" "N8c"
  n8after5=$(git --git-dir="$lremote" for-each-ref --format='%(refname) %(objectname)')
  case "$n8x5" in *"blocked single-invocation"*) n8v5=REFUSED-BY-GUARD ;; *) n8v5=ADMITTED-BY-GUARD ;; esac
  n8held=0; git --git-dir="$lremote" rev-parse --verify -q refs/leases/land >/dev/null 2>&1 && n8held=1
  if [ "$n8held" = 1 ] && [ "$n8before" = "$n8after5" ]; then
    echo "PASS: N8c the lease option joined to the remote ($n8v5): the lease ref is NOT deleted on the bare remote (git rc $n8r5), origin's refs are unchanged"
  else
    echo "FAIL: N8c the lease option joined to the remote deleted the lease ref or changed origin (git rc $n8r5, ref held=$n8held) [$n8x5]"; exit 1
  fi
  # N9: a mirror remote and a push-configured remote, each beside the explicit refspec
  git -C "$lwork" remote add mirrorr "$lurl"; git -C "$lwork" config remote.mirrorr.mirror true
  git -C "$lwork" remote add pushr "$lurl"; git -C "$lwork" config remote.pushr.push 'refs/heads/main:refs/heads/main'
  for n9r in mirrorr pushr; do
    leg "$shim_dir" 5
    set +e
    n9o=$( cd "$lwork" && PATH="$shim_dir:$PATH" HOME="$lhome" KIT_LEASE_FRONT_DOOR=1 git push -q "$n8a" "$n9r" :refs/leases/land 2>&1 ); n9rc=$?
    set -e
    leg_done "$shim_dir" "N9 $n9r"
    n9others=$(git --git-dir="$lremote" for-each-ref --format='%(refname) %(objectname)' | grep -v 'refs/leases/land' || true)
    n9want=$(printf '%s\n' "$n8before" | grep -v 'refs/leases/land' || true)
    if [ "$n9others" = "$n9want" ]; then
      echo "PASS: N9 remote $n9r: git refused (rc $n9rc) or deleted only the named ref; no other ref on origin changed"
    else
      echo "FAIL: N9 remote $n9r changed another ref on origin (rc $n9rc) [$n9o]"; exit 1
    fi
    git --git-dir="$lremote" rev-parse --verify -q refs/leases/land >/dev/null 2>&1 || { git --git-dir="$lremote" update-ref refs/leases/land "$n8t" >/dev/null 2>&1 || true; }
  done
  git --git-dir="$lremote" update-ref -d refs/leases/land >/dev/null 2>&1 || true
  git --git-dir="$lremote" update-ref -d refs/leases-log/land >/dev/null 2>&1 || true
else
  echo "N/A: scripts/checkout-lease.sh not present next to kit-guard — land lease shim case skipped"
fi

# A start outside any leg leaves the mark too, so both folders are looked at once more.
leg_done "$shim_dir" "end of run"
leg_done "$work/shims-mut" "end of run, mutant folder"
while IFS= read -r armed_dir; do
  leg_done "$armed_dir" "end of run, ${armed_dir##*/}"
done < "$work/armed.list"

echo "OK: shim-coverage — generated + deny + allow + passthrough + symlink-no-recursion + no self-start through the guard + front-door + claim front door + land lease under shims all proven"
finished=1
exit 0
