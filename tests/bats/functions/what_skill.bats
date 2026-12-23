#!/usr/bin/env bats
# tests/bats/functions/what_skill.bats
# what-skill (#2599): search installed skills by glob / substring, and import
# the skill table of an issue. gh is a PATH stub; only placeholder hosts and
# made-up skills appear here.

load '../test_helper'

setup() {
    setup_isolated_home
    # A shell-common whose data/ is writable: everything else is the real tree.
    FIX="$TEST_TEMP_HOME/sc"
    MOCK="$TEST_TEMP_HOME/bin"
    GH_LOG="$TEST_TEMP_HOME/gh.log"
    ISSUE_BODY="$TEST_TEMP_HOME/issue.md"
    LOCAL="$HOME/.local/share/dotfiles/what_skill.local.tsv"
    TRACKED="$FIX/data/what_skill.tsv"
    mkdir -p "$FIX/data" "$MOCK" "$HOME/ws/demo-skills/skills/zebra" "$HOME/ws/demo-skills/skills/better-one"
    for p in "$DOTFILES_ROOT"/shell-common/*; do
        [ "${p##*/}" = data ] || ln -s "$p" "$FIX/${p##*/}"
    done
    printf '%s\t%s\t%s\n' \
        better-one "Tracked one" https://github.com/example/skills/issues/1 \
        better-two "Tracked two" "" >"$TRACKED"
    printf -- '---\nname: zebra\ndescription: >-\n  Paint stripes on a file (e.g. a\n  README). Use for /demo:zebra.\nlicense: MIT\n---\nbody\n' \
        >"$HOME/ws/demo-skills/skills/zebra/SKILL.md"
    printf -- '---\nname: better-one\ndescription: "Fallback one"\n---\n' \
        >"$HOME/ws/demo-skills/skills/better-one/SKILL.md"
    cat >"$MOCK/gh" <<EOF
#!/bin/sh
printf 'host=%s args=%s\n' "\$GH_HOST" "\$*" >>"$GH_LOG"
[ "\$1" != repo ] || { [ -n "\${VISIBILITY-PUBLIC}" ] || exit 1; echo "\${VISIBILITY-PUBLIC}"; exit 0; }
[ ! -e "$ISSUE_BODY" ] || { cat "$ISSUE_BODY"; exit 0; }
echo "could not resolve issue" >&2
exit 1
EOF
    chmod +x "$MOCK/gh"
    # The parsing contract: header and separator ignored, "\|" is a literal
    # pipe, several tables, tabs normalised, non-bold / non-name cells ignored.
    printf '%s\n' '# Skills' '' '| 스킬 | 설명 |' '|---|---|' \
        '| **demo-alpha** | 첫 번째 가짜 스킬 |' \
        "| **demo-beta** | a \\| b	c |" \
        '| plain | not a skill row |' '| **two words** | not a name |' '| **empty** |  |' \
        '' 'text **demo-nope** | x |' '' '| Skill | What | Extra |' '|:--|:--|--|' \
        '| **demo-gamma** | from table two | ignored |' '| **demo-alpha** | duplicate |' \
        >"$TEST_TEMP_HOME/table.md"
}

teardown() {
    teardown_isolated_home
}

ENV_SETUP() {
    printf '%s' "export PATH='$MOCK':\$PATH SHELL_COMMON='$FIX' WORKSPACE_ROOT='$HOME/ws'
        unset DOTFILES_GHES_HOST WHAT_SKILL_REPO WHAT_SKILL_HOST XDG_DATA_HOME
        "
}

# in_bash / in_zsh <script>: run it with the fixture environment.
in_bash() { run_in_bash "$(ENV_SETUP)$1"; }
in_zsh() { run_in_zsh "$(ENV_SETUP)$1"; }

# ── search ────────────────────────────────────────────────────────────

_check_glob() {
    assert_success
    assert_line --partial "better-one: Tracked one"
    assert_line --partial "https://github.com/example/skills/issues/1"
    assert_line --partial "better-two: Tracked two"
    refute_output --partial "zebra"
    refute_output --partial "Fallback one"
}

@test "bash: a glob lists every match with description and link" {
    in_bash "what_skill 'better-*'"
    _check_glob
}

@test "zsh: a glob lists every match with description and link" {
    in_zsh "what_skill 'better-*'"
    _check_glob
}

@test "zsh: the alias passes an unquoted glob through (noglob)" {
    in_zsh 'setopt aliases; eval "what-skill better-*"'
    _check_glob
}

_check_substring() {
    assert_success
    assert_line --partial "better-two: Tracked two"
    refute_output --partial "better-one"
}

@test "bash/zsh: a substring matches" {
    in_bash "what_skill r-tw"
    _check_substring
    in_zsh "what_skill r-tw"
    _check_substring
}

_check_none() {
    assert_failure 1
    assert_output --partial "No skill matches: nothing-here"
    assert_output --partial "Usage: what-skill"
}

@test "bash/zsh: no match prints usage and exits 1" {
    in_bash "what_skill nothing-here"
    _check_none
    in_zsh "what_skill nothing-here"
    _check_none
}

_check_fallback() {
    assert_success
    assert_output --partial "zebra: Paint stripes on a file (e.g. a README)."
    refute_output --partial "Use for"
}

@test "bash/zsh: an installed skill without a row falls back to SKILL.md" {
    in_bash "what_skill zebra"
    _check_fallback
    in_zsh "what_skill zebra"
    _check_fallback
}

@test "bash/zsh: only a quoted description loses its quotes" {
    local md="$HOME/ws/demo-skills/skills/zebra/SKILL.md"
    for sh in in_bash in_zsh; do
        printf -- '---\ndescription: Answer "why"\n---\n' >"$md"
        $sh "what_skill zebra"
        assert_output --partial 'zebra: Answer "why"'
        printf -- '---\ndescription: "Say \\"hi\\""\n---\n' >"$md"
        $sh "what_skill zebra"
        assert_output --partial 'zebra: Say "hi"'
    done
}

@test "add --help shows the add section without calling gh" {
    in_bash "what_skill add --help"
    assert_success
    assert_output --partial "Usage: what-skill add"
    assert_output --partial "Row format"
    [ ! -e "$GH_LOG" ]
}

@test "add warns when the local overlay hides a tracked row" {
    cp "$TEST_TEMP_HOME/table.md" "$ISSUE_BODY"
    mkdir -p "${LOCAL%/*}"
    printf 'demo-alpha\tLocal alpha\t\n' >"$LOCAL"
    in_bash "what_skill add https://github.com/example/skills/issues/7"
    assert_success
    assert_output --partial "Search still shows"
    assert_output --partial "demo-alpha"
}

@test "the local overlay is merged and wins over the tracked row" {
    mkdir -p "${LOCAL%/*}"
    printf 'better-one\tLocal one\thttps://ghes.example.com/o/r/issues/9' >"$LOCAL"
    in_bash "what_skill 'better-*'"
    assert_success
    assert_output --partial "better-one: Local one"
    assert_output --partial "https://ghes.example.com/o/r/issues/9"
    assert_output --partial "better-two: Tracked two"
    refute_output --partial "Tracked one"
}

@test "several arguments (an expanded glob) and unknown options are refused" {
    in_bash "what_skill better-one better-two"
    assert_failure 1
    assert_output --partial "Quote the pattern"
    in_bash "what_skill --bogus"
    assert_failure 1
    assert_output --partial "Unknown option: --bogus"
}

@test "bash/zsh: no argument, -h, --help and help print the registered help" {
    for a in "" -h --help help; do
        in_bash "what_skill $a"
        assert_success
        assert_output --partial "Usage: what-skill"
        in_zsh "what_skill $a"
        assert_success
        assert_output --partial "Usage: what-skill"
    done
    [ ! -e "$GH_LOG" ]
}

# ── add ───────────────────────────────────────────────────────────────

_check_added() {
    assert_success
    assert_output --partial "git -C"
    run tail -n 3 "$1"
    assert_line --index 0 "$(printf 'demo-alpha\t첫 번째 가짜 스킬\t%s' "$2")"
    assert_line --index 1 "$(printf 'demo-beta\ta | b c\t%s' "$2")"
    assert_line --index 2 "$(printf 'demo-gamma\tfrom table two\t%s' "$2")"
}

@test "bash: add <github.com url> appends the parsed table to the tracked TSV, once" {
    cp "$TEST_TEMP_HOME/table.md" "$ISSUE_BODY"
    in_bash "what_skill add 'https://github.com/example/skills/issues/7?x=1#top'"
    _check_added "$TRACKED" https://github.com/example/skills/issues/7
    run cat "$GH_LOG"
    assert_line --index 0 "host=github.com args=issue view 7 --repo example/skills --json body --jq .body"
    assert_line --index 1 "host=github.com args=repo view example/skills --json visibility --jq .visibility"
    cp "$TRACKED" "$TEST_TEMP_HOME/before"
    in_bash "what_skill add https://github.com/example/skills/issues/7"
    assert_success
    assert_output --partial "already listed"
    cmp "$TRACKED" "$TEST_TEMP_HOME/before"
    [ ! -e "$LOCAL" ]
}

@test "zsh: add <github.com url> appends the parsed table to the tracked TSV, once" {
    cp "$TEST_TEMP_HOME/table.md" "$ISSUE_BODY"
    in_zsh "what_skill add https://github.com/example/skills/issues/7"
    _check_added "$TRACKED" https://github.com/example/skills/issues/7
    cp "$TRACKED" "$TEST_TEMP_HOME/before"
    in_zsh "what_skill add https://github.com/example/skills/issues/7"
    assert_success
    cmp "$TRACKED" "$TEST_TEMP_HOME/before"
}

@test "add keeps a hand-edited file without a final newline intact" {
    cp "$TEST_TEMP_HOME/table.md" "$ISSUE_BODY"
    printf 'better-one\tTracked one\t' >"$TRACKED"
    in_bash "what_skill add https://github.com/example/skills/issues/7"
    assert_success
    run cat "$TRACKED"
    assert_line --index 0 "$(printf 'better-one\tTracked one\t')"
    assert_line --index 1 --partial "demo-alpha"
}

@test "bash/zsh: add from a GHES url writes only the local overlay" {
    cp "$TEST_TEMP_HOME/table.md" "$ISSUE_BODY"
    cp "$TRACKED" "$TEST_TEMP_HOME/before"
    for sh in in_bash in_zsh; do
        command rm -f "$LOCAL"
        $sh "export DOTFILES_GHES_HOST=ghes.example.com
            what_skill add https://ghes.example.com/o/r/issues/3"
        assert_success
        assert_output --partial "no commit needed"
        run cat "$LOCAL"
        assert_line --index 0 --partial "https://ghes.example.com/o/r/issues/3"
        assert_equal "${#lines[@]}" 3
        cmp "$TRACKED" "$TEST_TEMP_HOME/before"
    done
}

@test "a github.com table that names the GHES host goes to the overlay too" {
    printf '| **demo-leak** | see ghes.example.com |\n' >"$ISSUE_BODY"
    in_bash "export DOTFILES_GHES_HOST=ghes.example.com
        what_skill add https://github.com/example/skills/issues/7"
    assert_success
    grep -q demo-leak "$LOCAL"
    run grep -c demo-leak "$TRACKED"
    assert_output 0
}

@test "a github.com repo that is not public goes to the overlay" {
    cp "$TEST_TEMP_HOME/table.md" "$ISSUE_BODY"
    cp "$TRACKED" "$TEST_TEMP_HOME/before"
    # Empty: the visibility lookup itself fails.
    for v in PRIVATE INTERNAL ""; do
        command rm -f "$LOCAL"
        in_bash "export VISIBILITY=$v
            what_skill add https://github.com/example/skills/issues/7"
        assert_success
        assert_output --partial "no commit needed"
        grep -q demo-alpha "$LOCAL"
        cmp "$TRACKED" "$TEST_TEMP_HOME/before"
    done
}

@test "add <number> takes repo and host from --repo / WHAT_SKILL_*" {
    cp "$TEST_TEMP_HOME/table.md" "$ISSUE_BODY"
    in_bash "what_skill add '#7' --repo example/skills
        WHAT_SKILL_REPO=o/r WHAT_SKILL_HOST=ghes.example.com what_skill add 8"
    assert_success
    run cat "$GH_LOG"
    assert_line "host=github.com args=issue view 7 --repo example/skills --json body --jq .body"
    assert_line "host=ghes.example.com args=issue view 8 --repo o/r --json body --jq .body"
    grep -q https://ghes.example.com/o/r/issues/8 "$LOCAL"
}

@test "add usage errors never call gh" {
    in_bash "what_skill add"
    assert_failure 1
    assert_output --partial "Usage: what-skill add"
    in_bash "what_skill add 7"
    assert_failure 1
    assert_output --partial "WHAT_SKILL_REPO"
    in_bash "what_skill add 7 --repo"
    assert_failure 1
    in_bash "what_skill add 7 --repo a/b/c"
    assert_failure 1
    in_bash "what_skill add not-an-issue"
    assert_failure 1
    in_bash "what_skill add https://other.example.com/o/r/issues/3"
    assert_failure 1
    in_bash "what_skill add https://github.com/o/r/issues/3 --repo a/b"
    assert_failure 1
    [ ! -e "$GH_LOG" ]
}

@test "add reports a gh failure and an issue without a skill table" {
    in_bash "what_skill add https://github.com/example/skills/issues/7"
    assert_failure 1
    assert_output --partial "could not resolve issue"
    echo 'no table here' >"$ISSUE_BODY"
    in_bash "what_skill add https://github.com/example/skills/issues/7"
    assert_failure 1
    assert_output --partial "No skill rows"
}

# ── tracked data + registration ───────────────────────────────────────

@test "tracked TSV: 3 fields, unique skills, only github.com or empty urls" {
    # shellcheck disable=SC1091
    . "$DOTFILES_ROOT/shell-common/lib/gh_host.sh"
    local n=0 name desc url seen=" "
    while IFS= read -r line; do
        case "$line" in '#'* | '') continue ;; esac
        [ "$(printf '%s' "$line" | tr -cd '\t' | wc -c)" -eq 2 ] || fail "not 3 fields: $line"
        name=${line%%$'\t'*} desc=${line#*$'\t'} url=${line##*$'\t'}
        [ -n "${desc%%$'\t'*}" ] || fail "no description: $line"
        [ -z "$url" ] || _gh_host_is_github_com "$url" || fail "not a github.com url: $line"
        [[ "$seen" != *" $name "* ]] || fail "duplicate: $name"
        seen+="$name "
        n=$((n + 1))
    done <"$DOTFILES_ROOT/shell-common/data/what_skill.tsv"
    [ "$n" -gt 0 ]
}

_check_registered() {
    assert_success
    assert_line --partial "cat=ai"
    assert_line --regexp "^what_skill	.+"
    assert_output --partial "Usage: what-skill"
}

@test "bash/zsh: my-help lists the topic and the /func palette row" {
    local s='echo "cat=${HELP_COMMAND_TO_CATEGORY[what_skill]-none}"
        _my_help_func_registry | grep "^what_skill"
        my_help_impl what-skill'
    run_in_bash "$s"
    _check_registered
    run_in_zsh "$s"
    _check_registered
}
