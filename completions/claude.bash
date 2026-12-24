# shellcheck shell=bash
# bash completion for `claude --model` / `claude --provider` (shmulcode).
#
# Generated at build time from the same listing data as `shmulcode models
# --json`; the word lists below are static, no process runs at TAB time.
# Every position that is not a --model/--provider value is delegated to a
# previously registered `claude` completion, else to default completion.

_shmulcode_prev_fn="${_shmulcode_prev_fn:-}"
if _shmulcode_spec="$(complete -p claude 2>/dev/null)"; then
  case "$_shmulcode_spec" in
    *" -F "*)
      _shmulcode_cap="${_shmulcode_spec#* -F }"
      _shmulcode_cap="${_shmulcode_cap%% *}"
      # Re-sourcing sees our own registration: keep the earlier capture.
      if [[ "$_shmulcode_cap" != _shmulcode_claude_complete ]]; then
        _shmulcode_prev_fn="$_shmulcode_cap"
      fi
      ;;
  esac
fi
unset _shmulcode_spec _shmulcode_cap

_shmulcode_providers=(@PROVIDERS@)
# shmulcode-subcommands: @SUBCOMMANDS@
_shmulcode_subcommands=(@SUBCOMMANDS@)
_shmulcode_all_models=(@ALL_MODELS@)

_shmulcode_delegate() {
  if [[ -n "$_shmulcode_prev_fn" ]] && declare -F "$_shmulcode_prev_fn" >/dev/null; then
    "$_shmulcode_prev_fn" "$@"
    return
  fi
  compopt -o default 2>/dev/null
  COMPREPLY=()
  return 0
}

_shmulcode_claude_complete() {
  local cur="${COMP_WORDS[COMP_CWORD]:-}" flag="" prov="" w i nxt sub unq
  local -a cand=()

  # A leading subcommand or a bare `--` before the cursor: not ours.
  if ((COMP_CWORD >= 2)); then
    for sub in "${_shmulcode_subcommands[@]}"; do
      if [[ "${COMP_WORDS[1]:-}" == "$sub" ]]; then
        _shmulcode_delegate "$@"
        return
      fi
    done
  fi
  for ((i = 1; i < COMP_CWORD; i++)); do
    if [[ "${COMP_WORDS[i]}" == "--" ]]; then
      _shmulcode_delegate "$@"
      return
    fi
  done

  if [[ "$cur" == "=" ]]; then
    cur=""
    flag="${COMP_WORDS[COMP_CWORD - 1]:-}"
  elif ((COMP_CWORD >= 2)) && [[ "${COMP_WORDS[COMP_CWORD - 1]}" == "=" ]]; then
    flag="${COMP_WORDS[COMP_CWORD - 2]}"
  elif ((COMP_CWORD >= 1)); then
    flag="${COMP_WORDS[COMP_CWORD - 1]}"
  fi

  case "$flag" in
    --provider)
      cand=("${_shmulcode_providers[@]}")
      ;;
    --model)
      for ((i = 1; i < COMP_CWORD; i++)); do
        w="${COMP_WORDS[i]}"
        nxt="${COMP_WORDS[i + 1]:-}"
        if [[ "$w" == "--provider" ]]; then
          if [[ "$nxt" == "=" ]]; then
            ((i + 2 < COMP_CWORD)) && prov="${COMP_WORDS[i + 2]}"
          elif ((i + 1 < COMP_CWORD)); then
            prov="$nxt"
          fi
        elif [[ "$w" == --provider=* ]]; then
          prov="${w#--provider=}"
        fi
      done
      case "$prov" in
@PROVIDER_CASES@
        *) cand=("${_shmulcode_all_models[@]}") ;;
      esac
      ;;
    *)
      _shmulcode_delegate "$@"
      return
      ;;
  esac

  unq="${cur//\\/}"
  COMPREPLY=()
  for w in ${cand[@]+"${cand[@]}"}; do
    if [[ "$w" == "$unq"* ]]; then
      COMPREPLY+=("$(printf '%q' "$w")")
    fi
  done
  return 0
}

complete -F _shmulcode_claude_complete claude
