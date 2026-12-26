# SSH host picker for interactive Zsh - press Ctrl+O by default
# Settings come from optional SSH_PICKER_* shell/environment variables set by
# the user's dotfiles. Helpers are defined before the interactive guard so tests
# can source this file without installing widgets or bindings.

_sshp_warn() {
  print -u2 -r -- "ssh-picker: $*"
}

_sshp_valid_activation_key() {
  case $1 in
    ctrl-[a-z]) ;;
    *) return 1 ;;
  esac
  case $1 in
    # Reserved by the terminal, shell, or Bash's internal widget binding.
    ctrl-c|ctrl-d|ctrl-h|ctrl-i|ctrl-j|ctrl-m|ctrl-q|ctrl-s|ctrl-x|ctrl-z) return 1 ;;
  esac
  return 0
}

_sshp_valid_action_key() {
  case $1 in
    tab) return 0 ;;
    ctrl-[a-z]) ;;
    *) return 1 ;;
  esac
  case $1 in
    # Reserved by fzf or equivalent to tab/enter.
    ctrl-c|ctrl-g|ctrl-i|ctrl-j|ctrl-m) return 1 ;;
  esac
  return 0
}

_sshp_reset_config_defaults() {
  _SSHP_EDITOR='vim'
  _SSHP_ACTIVATION='ctrl-o'
  _SSHP_EDIT_COMMAND='tab'
  _SSHP_EDIT_CONFIG='ctrl-e'
  _SSHP_SPLIT_SIDE_BY_SIDE='ctrl-s'
  _SSHP_SPLIT_BELOW='ctrl-x'
  _SSHP_COPY_HOSTNAME='ctrl-y'
  _SSHP_SSH_G_FIELDS='hostname user port proxyjump'
}

_sshp_action_bindings_unique() {
  local seen= key
  for key in "$_SSHP_EDIT_COMMAND" "$_SSHP_EDIT_CONFIG" "$_SSHP_SPLIT_SIDE_BY_SIDE" "$_SSHP_SPLIT_BELOW" "$_SSHP_COPY_HOSTNAME"; do
    case "|$seen|" in
      *"|$key|"*) return 1 ;;
    esac
    seen="$seen|$key"
  done
  return 0
}

_sshp_has_control_char() {
  case $1 in
    *[[:cntrl:]]*) return 0 ;;
  esac
  return 1
}

_sshp_load_binding() {
  local var=$1 target=$2 default=$3 validator=$4 value

  value=${(P)var-}
  [[ -n $value ]] || return 0
  if _sshp_has_control_char "$value"; then
    _sshp_warn "invalid $var: control characters are not allowed; using $default"
    return 0
  fi
  if ! "$validator" "$value"; then
    _sshp_warn "invalid $var value; using $default"
    return 0
  fi
  typeset -g "$target=$value"
}

_sshp_load_ssh_g_fields() {
  local raw=${SSH_PICKER_SSH_G_FIELDS-}
  local cleaned field result=()

  [[ $raw == *[![:space:]]* ]] || return 0
  if _sshp_has_control_char "$raw"; then
    _sshp_warn "invalid SSH_PICKER_SSH_G_FIELDS: control characters are not allowed; using $_SSHP_SSH_G_FIELDS"
    return 0
  fi
  cleaned=${raw//,/ }
  setopt localoptions noglob
  set -- ${=cleaned}
  if [[ $# -eq 0 ]]; then
    _sshp_warn "invalid SSH_PICKER_SSH_G_FIELDS value; using $_SSHP_SSH_G_FIELDS"
    return 0
  fi
  for field in "$@"; do
    case $field in
      ''|[!abcdefghijklmnopqrstuvwxyz]*|*[!abcdefghijklmnopqrstuvwxyz0123456789]*)
        _sshp_warn "invalid SSH_PICKER_SSH_G_FIELDS value; using $_SSHP_SSH_G_FIELDS"
        return 0
        ;;
    esac
    result+=("$field")
  done
  _SSHP_SSH_G_FIELDS="${result[*]}"
}

# Load settings from optional SSH_PICKER_* variables set by the user's dotfiles.
_sshp_load_config() {
  local editor

  _sshp_reset_config_defaults

  editor=${SSH_PICKER_EDITOR-}
  if [[ -n $editor ]]; then
    case $editor in
      *[![:space:]]*)
        if _sshp_has_control_char "$editor"; then
          _sshp_warn "invalid SSH_PICKER_EDITOR: control characters are not allowed; using $_SSHP_EDITOR"
        else
          _SSHP_EDITOR=$editor
        fi
        ;;
    esac
  fi

  _sshp_load_ssh_g_fields

  _sshp_load_binding SSH_PICKER_ACTIVATION_KEY _SSHP_ACTIVATION ctrl-o _sshp_valid_activation_key
  _sshp_load_binding SSH_PICKER_EDIT_COMMAND _SSHP_EDIT_COMMAND tab _sshp_valid_action_key
  _sshp_load_binding SSH_PICKER_EDIT_CONFIG _SSHP_EDIT_CONFIG ctrl-e _sshp_valid_action_key
  _sshp_load_binding SSH_PICKER_SPLIT_SIDE_BY_SIDE _SSHP_SPLIT_SIDE_BY_SIDE ctrl-s _sshp_valid_action_key
  _sshp_load_binding SSH_PICKER_SPLIT_BELOW _SSHP_SPLIT_BELOW ctrl-x _sshp_valid_action_key
  _sshp_load_binding SSH_PICKER_COPY_HOSTNAME _SSHP_COPY_HOSTNAME ctrl-y _sshp_valid_action_key

  if ! _sshp_action_bindings_unique; then
    _sshp_warn "duplicate fzf action keys in SSH_PICKER_* settings; using default action bindings"
    _SSHP_EDIT_COMMAND='tab'
    _SSHP_EDIT_CONFIG='ctrl-e'
    _SSHP_SPLIT_SIDE_BY_SIDE='ctrl-s'
    _SSHP_SPLIT_BELOW='ctrl-x'
    _SSHP_COPY_HOSTNAME='ctrl-y'
  fi
}

# Only interactive shells install the widget and key bindings.
[[ -o interactive ]] || return 0
_sshp_load_config

# Open "ssh <host>" in a new split pane. $1 = v (side by side) or h (below), $2 = host
_sshp_split() {
  local dir="$1" host="$2"
  local cmd="ssh ${(q)host}" flag=-h
  [[ $dir == h ]] && flag=-v
  if [[ -n $TMUX ]]; then
    tmux split-window $flag "$cmd"
  else
    print -u2 "ssh-picker: splitting requires tmux"
  fi
}

_sshp_zle_key() {
  local letter=${1#ctrl-}
  REPLY="^${(U)letter}"
}

fzf-ssh-widget() {
  local out key line host f editor expect bind_copy header ssh_g_pattern preview
  local -a files=()

  # Collect existing SSH config files; exit cleanly if none exist
  for f in ~/.ssh/config ~/.ssh/config.d/*(N); do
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
        printf "%s" "$m" | jq -C . 2>/dev/null || printf "%s\n" "$m"
        printf "\n"
      fi
      printf "%s\n" "--- SSH ---"
      ssh -G "$h" 2>/dev/null | grep -iE "^(__SSHP_FIELDS__) "
  '
  preview=${preview/__SSHP_FIELDS__/$ssh_g_pattern}

  out=$(awk '
      FNR==1                  { n=0; t=""; m="" }
      tolower($0) ~ /^[ \t]*#[ \t]*tags:/ {
        t = $0; sub(/^[^:]*:[ \t]*/, "", t); next
      }
      tolower($0) ~ /^[ \t]*#[ \t]*meta:/ {
        m = $0; sub(/^[^:]*:[ \t]*/, "", m); next
      }
      tolower($1)=="host" {
        n=0
        for (i=2; i<=NF; i++)
          if ($i !~ /[*?!]/) {
            cur[++n]=$i; ip[$i]=""; tags[$i]=t; meta[$i]=m
          }
        t=""; m=""
      }
      tolower($1)=="match"    { n=0; t=""; m="" }
      tolower($1)=="hostname" { for (j=1; j<=n; j++) ip[cur[j]]=$2 }

      END { for (h in ip) printf "%-30s\t\033[90m%-16s\033[0m\t\033[36m%s\033[0m\t%s\t%s\n", h, ip[h], tags[h], meta[h], ip[h] }
    ' "${files[@]}" \
    | sort \
    | fzf --ansi --height=40% --reverse --border --prompt='ssh > ' \
          --delimiter='\t' --with-nth=1..3 \
          --header="$header" \
          --expect="$expect" \
          --bind="$bind_copy" \
          --preview "$preview" \
          --preview-window='right:45%,<54(down:40%)')
  zle reset-prompt

  key=${out%%$'\n'*}
  line=${out#*$'\n'}
  host=${line%%[[:space:]]*}
  [[ -z $out || -z $host || $line == $out ]] && return

  if [[ $key == "$_SSHP_EDIT_COMMAND" ]]; then
    BUFFER="ssh ${(q)host} "; CURSOR=${#BUFFER}
  elif [[ $key == "$_SSHP_EDIT_CONFIG" ]]; then
    local loc
    loc=$(awk -v h="$host" 'tolower($1)=="host"{for(i=2;i<=NF;i++) if($i==h){print FNR ":" FILENAME; exit}}' "${files[@]}")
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
