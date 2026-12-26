#!/usr/bin/env bash
# Content projects (.memokit/config.json): root lookup and config. Sourced.
# bash 3.2-safe. Nothing here reads a file outside core/ or the project.

# The MKC_* variables are read by the scripts that source this file.
# shellcheck disable=SC2034
MKC_LIB_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# mkc_git_top DIR -- the nearest folder at or above DIR that holds .git; works
# without git installed.
mkc_git_top() {
  local d="$1"
  while [ -n "$d" ]; do
    if [ -e "$d/.git" ]; then printf '%s\n' "$d"; return 0; fi
    d="${d%/*}"
  done
  return 1
}

# mkc_root DIR -- prints the content project's root, or returns 1. $HOME and
# above are not searched; a code project on the way up or at the root's git top wins.
# A config or .memokit folder of another user is not a project: anyone can plant
# one in a shared folder; neither is one reached through a link (-O follows it).
# With MKC_WHY set, stderr says when that is the reason.
mkc_root() {
  local d home="" top why
  d="$(CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P)" || return 1
  if [ -n "${HOME:-}" ]; then home="$(CDPATH='' cd -P -- "$HOME" 2>/dev/null && pwd -P)"; fi
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    case "$home/" in "$d"/*) return 1 ;; esac
    # on every folder of the way up: a code project inside a content project
    if [ -e "$d/.claude/memokit.json" ]; then return 1; fi
    if [ -f "$d/.memokit/config.json" ]; then
      why=""
      if [ ! -O "$d/.memokit/config.json" ]; then
        why=".memokit/config.json belongs to another user"
      elif [ ! -O "$d/.memokit" ]; then
        why=".memokit belongs to another user"
      elif [ -L "$d/.memokit" ]; then
        why=".memokit is a link"
      elif [ -L "$d/.memokit/config.json" ]; then
        why=".memokit/config.json is a link"
      fi
      if [ -n "$why" ]; then
        if [ -n "${MKC_WHY:-}" ]; then printf 'memokit: %s/%s; it is ignored.\n' "$d" "$why" >&2; fi
        return 1
      fi
      if top="$(mkc_git_top "$d")" && [ -e "$top/.claude/memokit.json" ]; then return 1; fi
      printf '%s\n' "$d"
      return 0
    fi
    d="${d%/*}"
  done
  return 1
}

# mkc_code_project DIR -- DIR belongs to a code project. $HOME and above are not
# searched, as for the root of a content project.
mkc_code_project() { mkc_code_root "$1" >/dev/null; }

# mkc_code_root DIR -- prints the code project's root (the nearest folder with
# .claude/memokit.json, also as a link), or returns 1.
mkc_code_root() {
  local d home=""
  d="$(CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P)" || return 1
  if [ -n "${HOME:-}" ]; then home="$(CDPATH='' cd -P -- "$HOME" 2>/dev/null && pwd -P)"; fi
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    case "$home/" in "$d"/*) return 1 ;; esac
    if [ -e "$d/.claude/memokit.json" ] || [ -L "$d/.claude/memokit.json" ]; then
      printf '%s\n' "$d"
      return 0
    fi
    d="${d%/*}"
  done
  return 1
}

# mkc_state_file ROOT -- prints docs/STATE.md of ROOT (a physical path) when it
# is a regular file of the current user, not a link, in a docs/ folder that is
# not a link: nothing outside the project is read or written. 1: it does not
# exist; 2: it (or docs/, even without a STATE.md) must not be used.
mkc_state_file() {
  local f="$1/docs/STATE.md"
  if [ -L "$1/docs" ]; then return 2; fi
  if [ ! -e "$f" ] && [ ! -L "$f" ]; then return 1; fi
  if [ -L "$f" ] || [ ! -f "$f" ] || [ ! -O "$f" ]; then return 2; fi
  printf '%s\n' "$f"
}

# mkc_load_config ROOT -- sets MKC_*; returns 1 when the config is invalid
# (MKC_CONFIG_ERR names the key, or says jq / parse).
# shellcheck disable=SC2034
mkc_load_config() {
  local out
  MKC_CONFIG_ERR=""; MKC_CONFIG_WARN=""; MKC_NAME=""; MKC_TAG=""; MKC_LANG="en"
  MKC_SHARED_RULES=""; MKC_LIMIT_CLAUDE=300000; MKC_LIMIT_CODEX=175000
  MKC_LIMIT_ANTIGRAVITY=175000
  if ! command -v jq >/dev/null 2>&1; then MKC_CONFIG_ERR="jq"; return 1; fi
  out="$(jq -r -f "$MKC_LIB_DIR/config-content.jq" "$1/.memokit/config.json" 2>/dev/null)" || out=""
  # the filter's output always starts with MKC_CONFIG_ERR=
  case "$out" in
    MKC_CONFIG_ERR=*) eval "$out" ;;
    *) MKC_CONFIG_ERR="parse" ;;
  esac
  [ -z "$MKC_CONFIG_ERR" ]
}
