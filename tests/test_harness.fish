#!/usr/bin/env fish
# Shared test harness for gitpkg unit tests.
# Sourced by individual test files, not run directly.

set -g PASS 0
set -g FAIL 0
set -g TESTS 0

function ok
    set -g PASS (math $PASS + 1)
    set -g TESTS (math $TESTS + 1)
    echo "  ✓ $argv[1]"
end

function fail
    set -g FAIL (math $FAIL + 1)
    set -g TESTS (math $TESTS + 1)
    echo "  ✗ $argv[1]"
end

function section
    echo ""
    echo "── $argv[1] ──"
end

function assert_eq
    set -l desc $argv[1]
    set -l expected $argv[2]
    set -l actual $argv[3]
    if test "$expected" = "$actual"
        ok "$desc"
    else
        fail "$desc (expected='$expected', got='$actual')"
    end
end

# Run a predicate command and report pass/fail.
# Usage: assert_ok <description> <command> [args...]
function assert_ok
    set -l desc $argv[1]
    set -l cmd $argv[2]
    set -l args $argv[3..-1]
    $cmd $args >/dev/null 2>&1
    if test $status -eq 0
        ok "$desc"
    else
        fail "$desc"
    end
end

# Usage: assert_fail <description> <command> [args...]
function assert_fail
    set -l desc $argv[1]
    set -l cmd $argv[2]
    set -l args $argv[3..-1]
    $cmd $args >/dev/null 2>&1
    if test $status -ne 0
        ok "$desc"
    else
        fail "$desc"
    end
end

set -g SCRIPT_DIR (dirname (realpath -- (status filename)))
set -g PROJECT_ROOT (realpath -- "$SCRIPT_DIR/..")

# Source libraries without auto-initialization.
set -g _GITPKG_NO_INIT 1
source "$PROJECT_ROOT/lib/common.fish"
source "$PROJECT_ROOT/lib/sandbox.fish"

set -g TMPDIR_TEST (mktemp -d)
function __gitpkg_test_cleanup --on-event fish_exit
    command rm -rf -- "$TMPDIR_TEST"
end

set -g MOCK_BIN "$TMPDIR_TEST/mock_bin"
command mkdir -p -- "$MOCK_BIN"

set -g ORIG_PATH (string join ':' -- $PATH)

# Write a mock script into an arbitrary directory.
# Does not track calls.
function make_mock_in
    set -l dir $argv[1]
    set -l name $argv[2]
    set -l body "exit 0"
    if set -q argv[3]
        set body $argv[3]
    end
    command mkdir -p -- "$dir"
    printf '%s\n' '#!/bin/sh' "$body" >"$dir/$name"
    chmod +x "$dir/$name"
end

# Summary

function summary
    set -l name (basename -- $argv[1])
    echo ""
    echo "════════════════════════════════════"
    echo " $name: $PASS passed, $FAIL failed (total: $TESTS)"
    echo "════════════════════════════════════"
    if test $FAIL -ne 0
        exit 1
    end
    exit 0
end
