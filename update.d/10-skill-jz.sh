# myshell update.d drop-in — deployed by scripts/install and rewritten on every
# bootstrap. Edit it in the myshell repo, not in ~/.config/myshell/update.d.
#
# Sourced by ~/bin/myshell-update, so log/sublog/warn and $SUDO are already
# defined and set -e is suspended — see that script's update.d section for the
# three rules a drop-in must follow (guard every step with `|| warn`, keep any
# cd inside a subshell with warn outside it, and end the file with `true`).
#
# skill-jz reaches Claude Code as the `enstw` plugin from its own marketplace
# (`skill-jz`, github.com/ens-tw/skill-jz, private), installed from GitHub rather
# than from this checkout. The plugin has no version field, so its version is
# the commit: every push is an update. The checkout is still pulled for editing.
# Every other plugin the same marketplace lists is a mod (skill-jz's mods/),
# installed and updated alongside it; the names are read from the marketplace,
# so a mod added to skill-jz needs no change here. Sessions are set to start in
# acceptEdits mode, the one the accept-edits-autoallow mod works in. All of
# this is skipped when claude is missing or not signed in.
#
# Before the plugin (until 2026-10-18) the skills were symlinks from
# ~/.claude/skills into the checkout. With the plugin installed those links are
# removed, or every skill would be listed twice (`flush` and `enstw:flush`).
# Without it (no claude, no access to the private repo) the skills stay linked,
# so a failed install never leaves a machine without them.

skilljz_links="$HOME/.claude/skills"
skilljz_plugin="enstw@skill-jz"

# The checkout is only needed for the pull and the link fallback; the plugin
# and mods come from GitHub. So the checkout is looked for where machines keep
# it (SKILLJZ_REPO overrides), and a box without one still gets the plugin
# when claude is installed. With neither, this is a silent no-op (the NAS).
skilljz_repo=""
for skilljz_c in "${SKILLJZ_REPO:-}" "$HOME/workspace/skill-jz" "$HOME/skill-jz"; do
    if [[ -n "$skilljz_c" && -d "$skilljz_c/.git" ]]; then
        skilljz_repo="$skilljz_c"
        break
    fi
done

if [[ -n "$skilljz_repo" ]] || command -v claude >/dev/null 2>&1; then
    log "Updating skill-jz and its Claude Code plugin..."

    # --ff-only: this checkout is read-mostly, so a diverged branch means real
    # local work that a merge commit would bury. Warn and carry on with the
    # plugin, which comes from GitHub, not from this checkout.
    if [[ -n "$skilljz_repo" ]]; then
        git -C "$skilljz_repo" pull --ff-only || warn "skill-jz: git pull failed"
    fi

    # Plugins need a claude that is installed and signed in; without either,
    # skip them. Signed out, the links are left as they are too: the plugin
    # may already be installed, and relinking would list every skill twice.
    skilljz_installed=0
    skilljz_skip_links=0
    if ! command -v claude >/dev/null 2>&1; then
        :
    elif ! claude auth status 2>/dev/null | grep -q '"loggedIn": true'; then
        sublog "claude is not signed in — skipping the plugin, mods and settings"
        skilljz_skip_links=1
    else
        if claude plugin list --json 2>/dev/null | grep -q "\"id\": \"$skilljz_plugin\""; then
            claude plugin marketplace update skill-jz >/dev/null 2>&1 \
                || warn "skill-jz: marketplace refresh failed"
            # update prints "already at the latest version" or "updated from X
            # to Y"; a disabled plugin is updated on disk and stays disabled.
            if skilljz_out=$(claude plugin update "$skilljz_plugin" 2>&1); then
                sublog "${skilljz_out##*$'\n'}"
            else
                warn "skill-jz: plugin update failed: ${skilljz_out##*$'\n'}"
            fi
            skilljz_installed=1
        elif claude plugin install enstw --marketplace ens-tw/skill-jz --scope user >/dev/null 2>&1; then
            sublog "installed the $skilljz_plugin plugin (run /reload-plugins in open sessions)"
            skilljz_installed=1
        else
            warn "skill-jz: could not install the $skilljz_plugin plugin — keeping the skill links"
        fi

        # The mods ship in the same marketplace (skill-jz's mods/), so they
        # ride on the refresh above and are skipped when the marketplace was
        # unreachable. Their names are every plugin its manifest lists but
        # enstw, read from the copy claude keeps of it. Until 2026-10-19 the
        # first two came from the claude-mods marketplace, whose repository is
        # gone: an entry from it is replaced, never updated, and one the user
        # disabled is dropped, not reinstalled.
        if [[ "$skilljz_installed" -eq 1 ]]; then
            skilljz_list=$(claude plugin list --json 2>/dev/null)
            skilljz_mods=""
            if command -v jq >/dev/null 2>&1; then
                skilljz_manifest=$(claude plugin marketplace list --json 2>/dev/null \
                    | jq -r '.[] | select(.name == "skill-jz") | .installLocation' 2>/dev/null)
                skilljz_mods=$(jq -r '.plugins[].name | select(. != "enstw" and test("^[a-z0-9][a-z0-9-]*$"))' \
                    "$skilljz_manifest/.claude-plugin/marketplace.json" 2>/dev/null)
            fi
            if [[ -z "$skilljz_mods" ]]; then
                # No jq, or no manifest where claude said it keeps one: the
                # mods already installed are still updated, a new one waits.
                warn "skill-jz: could not read the marketplace's plugin list — updating the installed mods only"
                skilljz_mods=$(sed -n 's/^ *"id": "\([a-z0-9][a-z0-9-]*\)@skill-jz",*$/\1/p' <<<"$skilljz_list" | grep -vx enstw)
            fi
            for skilljz_mod in $skilljz_mods; do
                if grep -q "\"id\": \"$skilljz_mod@claude-mods\"" <<<"$skilljz_list"; then
                    # Pretty-printed JSON: "enabled" follows its entry's "id".
                    skilljz_enabled=$(awk -v id="\"$skilljz_mod@claude-mods\"" \
                        '/"id":/ { cur = ($2 == id ",") } cur && /"enabled":/ { print $2; exit }' \
                        <<<"$skilljz_list")
                    if ! claude plugin uninstall "$skilljz_mod@claude-mods" >/dev/null 2>&1; then
                        warn "skill-jz: could not uninstall $skilljz_mod@claude-mods"
                        continue
                    fi
                    if [[ "${skilljz_enabled%,}" == "false" ]]; then
                        sublog "removed $skilljz_mod@claude-mods (was disabled, not reinstalled)"
                        continue
                    fi
                    skilljz_list=""
                fi
                if grep -q "\"id\": \"$skilljz_mod@skill-jz\"" <<<"$skilljz_list"; then
                    if skilljz_out=$(claude plugin update "$skilljz_mod@skill-jz" 2>&1); then
                        sublog "${skilljz_out##*$'\n'}"
                    else
                        warn "skill-jz: $skilljz_mod update failed: ${skilljz_out##*$'\n'}"
                    fi
                # `--marketplace ens-tw/skill-jz` refuses once skill-jz is known from another source (observed 2026-12-14).
                elif claude plugin install "$skilljz_mod@skill-jz" --scope user >/dev/null 2>&1; then
                    sublog "installed the $skilljz_mod@skill-jz mod (run /reload-plugins in open sessions)"
                else
                    warn "skill-jz: could not install the $skilljz_mod@skill-jz mod"
                fi
            done
        fi

        # Start sessions in accept-edits mode, the mode accept-edits-autoallow
        # answers prompts in. Merged into settings.json with every other key
        # kept; a file jq cannot parse is left alone.
        skilljz_settings="$HOME/.claude/settings.json"
        if ! command -v jq >/dev/null 2>&1; then
            warn "skill-jz: no jq — cannot set the default mode to acceptEdits"
        elif [[ -f "$skilljz_settings" ]] \
            && [[ "$(jq -r '.permissions.defaultMode // empty' "$skilljz_settings" 2>/dev/null)" == "acceptEdits" ]]; then
            :
        elif { [[ -f "$skilljz_settings" ]] && cat "$skilljz_settings" || echo '{}'; } \
                | jq '.permissions.defaultMode = "acceptEdits"' >"$skilljz_settings.tmp" 2>/dev/null \
            && mv "$skilljz_settings.tmp" "$skilljz_settings"; then
            sublog "default mode set to acceptEdits in ~/.claude/settings.json"
        else
            rm -f "$skilljz_settings.tmp"
            warn "skill-jz: could not set the default mode in $skilljz_settings"
        fi
    fi

    if [[ -z "$skilljz_repo" || "$skilljz_skip_links" -eq 1 ]]; then
        :
    elif ! mkdir -p "$skilljz_links"; then
        warn "skill-jz: could not create $skilljz_links"
    elif [[ "$skilljz_installed" -eq 1 ]]; then
        # Remove every link into the checkout, live or dangling. Links into
        # other checkouts, and any real directory, are left alone.
        skilljz_removed=0
        for skilljz_dst in "$skilljz_links"/*; do
            [[ -L "$skilljz_dst" ]] || continue
            skilljz_src=$(readlink "$skilljz_dst")
            [[ "$skilljz_src" == "$skilljz_repo/"* ]] || continue
            if rm -f "$skilljz_dst"; then
                skilljz_removed=$((skilljz_removed + 1))
            else
                warn "skill-jz: could not remove the link ${skilljz_dst##*/}"
            fi
        done
        if [[ "$skilljz_removed" -gt 0 ]]; then
            sublog "removed $skilljz_removed skill link(s) the plugin replaces"
        fi
    else
        # Fallback: one link per top-level folder holding a SKILL.md — the
        # layout skill-jz's SKILLS-CLI.md defines. A real directory or file is
        # never replaced, only a symlink or a missing entry.
        skilljz_n=0
        for skilljz_md in "$skilljz_repo"/*/SKILL.md; do
            [[ -f "$skilljz_md" ]] || continue          # unmatched glob
            skilljz_src="${skilljz_md%/SKILL.md}"
            skilljz_dst="$skilljz_links/${skilljz_src##*/}"
            if [[ -e "$skilljz_dst" && ! -L "$skilljz_dst" ]]; then
                warn "skill-jz: $skilljz_dst is a real path, not a symlink — leaving it alone"
                continue
            fi
            # -n so an existing symlink is replaced rather than followed into
            # its target (without it, ln would create the link *inside* the
            # old target).
            if ln -sfn "$skilljz_src" "$skilljz_dst"; then
                skilljz_n=$((skilljz_n + 1))
            else
                warn "skill-jz: could not link ${skilljz_dst##*/}"
            fi
        done
        sublog "$skilljz_n skill link(s) current"

        # Prune links this repo used to own: symlinks into skill-jz whose
        # target no longer exists.
        skilljz_pruned=0
        for skilljz_dst in "$skilljz_links"/*; do
            [[ -L "$skilljz_dst" ]] || continue
            skilljz_src=$(readlink "$skilljz_dst")
            [[ "$skilljz_src" == "$skilljz_repo/"* ]] || continue
            [[ -d "$skilljz_src" ]] && continue
            if rm -f "$skilljz_dst"; then
                skilljz_pruned=$((skilljz_pruned + 1))
            else
                warn "skill-jz: could not prune ${skilljz_dst##*/}"
            fi
        done
        if [[ "$skilljz_pruned" -gt 0 ]]; then
            sublog "pruned $skilljz_pruned dangling link(s)"
        fi
    fi
fi

# The sourcing loop reports the file's exit status, which is just whatever ran
# last — an `if` that didn't match returns 1. Land on a definite success.
true
