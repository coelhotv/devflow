# Shell Audit Card (`*.sh`, `*.bash`)

> High-precision defect checklist only. Ignore formatting, indentation, and style preferences.

## `set -e` / `set -euo pipefail` Traps
- Flag `[ cond ] && cmd` or `[[ cond ]] && cmd` as the **last statement** of a function or script under `set -e`: when `cond` is false, the function returns exit `1` and aborts the caller. Require `if ...; then ...; fi` or `|| true`.
- Flag `local x="$(cmd)"` (and `export x="$(cmd)"`): `local` always returns `0`, silently masking a non-zero exit status from `cmd` under `set -e`. Require `local x; x="$(cmd)"`.
- Flag pipelines under `pipefail` where benign `grep` (exit `1` on zero matches) or `head` (`SIGPIPE`) aborts the script without `|| true`.

## Word Splitting, Globbing & Arrays
- Flag unquoted `$var` or `$(cmd)` in paths, arguments, or `[ $var = ... ]` (breaks on spaces, globs, or empty values).
- Flag unquoted array expansions (`${arr[@]}` instead of `"${arr[@]}"`) and `for f in $(ls ...)` / `for f in $(cat ...)` instead of `while IFS= read -r`.
- Check empty-array expansion under `set -u` on bash 3.2 (macOS): `"${arr[@]}"` fails with `unbound variable` when empty unless guarded (`"${arr[@]:-}"` or length check).

## Command Injection
- Flag `eval`, `bash -c "... $var ..."`, `sh -c`, or unescaped variable interpolation inside `ssh host "... $var ..."` when inputs derive from branch names, paths, PR metadata, or external output.

## Subshells, Loop `stdin` & Temp Cleanup
- Flag `cmd | while IFS= read -r ...` that mutates outer shell variables (runs in a subshell; mutations are lost after `done`). Use `< <(...)` or redirect.
- Flag child commands inside `while read` loops (`ssh`, `claude`, `agy`, `gh`, `ffmpeg`, `python3`) that read `stdin` without `</dev/null` or a dedicated fd (`<&3`), silently draining remaining loop lines.
- Flag `mktemp` file/dir creation without a safe `trap 'rm -rf ...' EXIT` cleanup (verify single quotes vs intended expansion timing).
