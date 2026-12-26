# SSH host picker for interactive Zsh - press Ctrl+O by default
# Settings come from optional SSH_PICKER_* shell/environment variables set by
# the user's dotfiles. Helpers are defined before the interactive guard so tests
# can source this file without installing widgets or bindings.

# Apply optional SSH_PICKER_* settings; unset or empty values use defaults.
_SSHP_EDITOR="${SSH_PICKER_EDITOR:-vim}"
_SSHP_CONFIG_DIR="${SSH_PICKER_CONFIG_DIR:-$HOME/.ssh/config.d}"
[[ -d $_SSHP_CONFIG_DIR ]] || _SSHP_CONFIG_DIR="$HOME/.ssh/config.d"
_SSHP_METADATA_FORMATTER="${SSH_PICKER_METADATA_FORMATTER:-jq -C .}"
_SSHP_ACTIVATION="${SSH_PICKER_ACTIVATION_KEY:-ctrl-o}"
_SSHP_EDIT_COMMAND="${SSH_PICKER_EDIT_COMMAND:-tab}"
_SSHP_EDIT_CONFIG="${SSH_PICKER_EDIT_CONFIG:-ctrl-e}"
_SSHP_SPLIT_SIDE_BY_SIDE="${SSH_PICKER_SPLIT_SIDE_BY_SIDE:-ctrl-s}"
_SSHP_SPLIT_BELOW="${SSH_PICKER_SPLIT_BELOW:-ctrl-x}"
_SSHP_COPY_HOSTNAME="${SSH_PICKER_COPY_HOSTNAME:-ctrl-y}"
_SSHP_SSH_G_FIELDS="${SSH_PICKER_SSH_G_FIELDS:-hostname user port proxyjump}"
_SSHP_SSH_G_FIELDS=${_SSHP_SSH_G_FIELDS//,/ }

# Parse selected SSH config files into tab-delimited fzf rows. 
# Fields: 1 host, 2 hostname (display), 3 tags, 4 metadata,
# 5 configured HostName (copy), 6 line:file (edit-config).
# Thanks to opencode for the awk parser :). 
_sshp_list_hosts() {
  [[ $# -gt 0 ]] || return 0
  awk '
    function sshp_parse_line(line, out,    n, len, pos, ch, tok, q) {
      sub(/\r$/, "", line)
      sub(/^[ \t]+/, "", line)
      if (line == "" || substr(line, 1, 1) == "#") return 0
      if (!match(line, /^[^ \t=]+/)) return 0
      out[1] = substr(line, 1, RLENGTH)
      line = substr(line, RLENGTH + 1)
      sub(/^[ \t]*=?[ \t]*/, "", line)
      n = 1
      while (line != "") {
        sub(/^[ \t]+/, "", line)
        if (line == "" || substr(line, 1, 1) == "#") break
        tok = ""
        while (line != "" && substr(line, 1, 1) !~ /[ \t]/) {
          ch = substr(line, 1, 1)
          if (ch == "\"" || ch == "\047") {
            q = ch
            line = substr(line, 2)
            while (line != "" && substr(line, 1, 1) != q) {
              tok = tok substr(line, 1, 1)
              line = substr(line, 2)
            }
            if (line != "") line = substr(line, 2)
          } else {
            tok = tok ch
            line = substr(line, 2)
          }
        }
        if (tok != "") {
          n++
          out[n] = tok
        }
      }
      return n
    }
    {
      if (FNR == 1) { n = 0; t = ""; m = "" }
      low = tolower($0)
      if (low ~ /^[ \t]*#[ \t]*tags:/) {
        t = $0; sub(/^[^:]*:[ \t]*/, "", t); gsub(/\t/, " ", t); next
      }
      if (low ~ /^[ \t]*#[ \t]*meta:/) {
        m = $0; sub(/^[^:]*:[ \t]*/, "", m); gsub(/\t/, " ", m); next
      }
      nf = sshp_parse_line($0, a)
      if (nf < 1) next
      kw = tolower(a[1])
      if (kw == "host") {
        n = 0
        for (i = 2; i <= nf; i++) {
          h = a[i]
          if (h == "" || h ~ /[*?!]/) continue
          cur[++n] = h
          if (!(h in seen)) {
            seen[h] = 1
            ip[h] = ""
            haveip[h] = 0
            tags[h] = t
            meta[h] = m
            loc[h] = FNR ":" FILENAME
          }
        }
        t = ""
        m = ""
      } else if (kw == "match") {
        n = 0; t = ""; m = ""
      } else if (kw == "hostname") {
        if (nf >= 2) {
          for (j = 1; j <= n; j++) {
            h = cur[j]
            if (!haveip[h]) {
              ip[h] = a[2]
              haveip[h] = 1
            }
          }
        }
      }
    }
    END {
      # Fields: 1 host, 2 hostname (display), 3 tags, 4 metadata,
      # 5 configured HostName (copy), 6 line:file (edit-config).
      for (h in seen)
        printf "%-30s\t\033[90m%-16s\033[0m\t\033[36m%s\033[0m\t%s\t%s\t%s\n", h, ip[h], tags[h], meta[h], ip[h], loc[h]
    }
  ' "$@"
}

# Only interactive shells install the widget and key bindings.
[[ -o interactive ]] || return 0

# Open "ssh <host>" in a new split pane. $1 = v (side by side) or h (below), $2 = host
_sshp_split() {
  local dir="$1" host="$2"
  local cmd="ssh ${(q)host}" flag=-h
  [[ $dir == h ]] && flag=-v
  if [[ -n $TMUX ]]; then
    tmux split-window $flag "$cmd"
  else
    print -u2 -r -- "ssh-picker: splitting requires tmux"
  fi
}

_sshp_zle_key() {
  local letter=${1#ctrl-}
  REPLY="^${(U)letter}"
}

fzf-ssh-widget() {
  local out key line rest display_host host loc f i editor expect bind_copy header ssh_g_pattern preview SSHP_META_CMD
  local -a files=()

  # Collect existing SSH config files; exit cleanly if none exist
  for f in ~/.ssh/config "$_SSHP_CONFIG_DIR"/*(N); do
    [[ -f $f && ${f:t} != .* ]] && files+=("$f")
  done
  [[ ${#files[@]} -gt 0 ]] || { zle reset-prompt; return 0; }

  # Preserve any already-typed command in history, then clear the current buffer
  if [[ -n $BUFFER ]]; then
    print -s -- "$BUFFER"
    BUFFER=""
    CURSOR=0
  fi

  expect="${_SSHP_EDIT_COMMAND},${_SSHP_EDIT_CONFIG},${_SSHP_SPLIT_SIDE_BY_SIDE},${_SSHP_SPLIT_BELOW}"
  bind_copy="${_SSHP_COPY_HOSTNAME}:execute-silent(printf %s {5} | base64 | tr -d \"\\n\" | sed \"s/.*/\\x1b]52;c;&\\x07/\" > /dev/tty)"
  header="enter ssh · ${_SSHP_SPLIT_SIDE_BY_SIDE} split → · ${_SSHP_SPLIT_BELOW} split ↓ · ${_SSHP_EDIT_COMMAND} edit cmd · ${_SSHP_EDIT_CONFIG} edit config · ${_SSHP_COPY_HOSTNAME} copy hostname"
  ssh_g_pattern=${_SSHP_SSH_G_FIELDS// /|}
  preview='
      h=$(printf %s {1} | tr -d " \t")
      m={4}
      if [ -n "$m" ]; then
        printf "%s\n" "--- Meta ---"
        printf "%s" "$m" | sh -c "$SSHP_META_CMD" 2>/dev/null || printf "%s\n" "$m"
        printf "\n"
      fi
      printf "%s\n" "--- SSH ---"
      ssh -G "$h" 2>/dev/null | grep -iE "^(__SSHP_FIELDS__) "
  '
  preview=${preview/__SSHP_FIELDS__/$ssh_g_pattern}
  SSHP_META_CMD=$_SSHP_METADATA_FORMATTER
  export SSHP_META_CMD

  out=$(_sshp_list_hosts "${files[@]}" \
    | sort \
    | fzf --ansi --height=40% --reverse --border --prompt='ssh > ' \
          --delimiter='\t' --with-nth=1..3 \
          --header="$header" \
          --expect="$expect" \
          --bind="$bind_copy" \
          --preview "$preview" \
          --preview-window='right:45%,<54(down:40%)')
  unset SSHP_META_CMD
  zle reset-prompt

  key=${out%%$'\n'*}
  line=${out#*$'\n'}
  [[ -z $out || $line == $out ]] && return

  display_host=${line%%$'\t'*}
  while [[ $display_host == *[[:space:]] ]]; do display_host=${display_host%?}; done
  while [[ $display_host == [[:space:]]* ]]; do display_host=${display_host#?}; done
  host=$display_host
  rest=$line
  for i in 1 2 3 4 5; do rest=${rest#*$'\t'}; done
  loc=${rest%%$'\t'*}
  [[ -n $host ]] || return

  if [[ $key == "$_SSHP_EDIT_COMMAND" ]]; then
    BUFFER="ssh ${(q)host} "; CURSOR=${#BUFFER}
  elif [[ $key == "$_SSHP_EDIT_CONFIG" ]]; then
    [[ -n $loc ]] || loc="1:$HOME/.ssh/config"
    editor=$_SSHP_EDITOR
    BUFFER="${(q)editor} +${loc%%:*} ${(q)${loc#*:}}"; zle accept-line
  elif [[ $key == "$_SSHP_SPLIT_SIDE_BY_SIDE" ]]; then
    _sshp_split v "$host"; zle reset-prompt
  elif [[ $key == "$_SSHP_SPLIT_BELOW" ]]; then
    _sshp_split h "$host"; zle reset-prompt
  else
    BUFFER="ssh ${(q)host}"; zle accept-line
  fi
}
zle -N fzf-ssh-widget

if [[ -n ${_SSHP_BOUND_ACTIVATION:-} && $_SSHP_BOUND_ACTIVATION != $_SSHP_ACTIVATION ]]; then
  _sshp_zle_key "$_SSHP_BOUND_ACTIVATION"
  bindkey -r "$REPLY" 2>/dev/null
fi
_sshp_zle_key "$_SSHP_ACTIVATION"
bindkey "$REPLY" fzf-ssh-widget
_SSHP_BOUND_ACTIVATION=$_SSHP_ACTIVATION
