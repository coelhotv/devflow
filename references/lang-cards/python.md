# Python Audit Card (`*.py`)

> High-precision defect checklist only. Ignore formatting, naming, and PEP8 style nitpicks.

## Mutable Defaults & Closure Capture
- Flag mutable default arguments (`def f(items=[])`, `{}`, `set()`); defaults are shared across calls — require `None` default + initialization inside body.
- Flag lambdas/closures defined inside loops capturing the loop variable by reference without default-arg binding (`lambda i=i: ...`).

## Exception Handling
- Flag bare `except:` (catches `KeyboardInterrupt`, `SystemExit`, `CancelledError`).
- Flag broad `except Exception:` that silently swallows errors (`pass`, returning success/empty) or catches `asyncio.CancelledError` (in 3.8+ `BaseException`, but custom wrappers/retry loops often catch broadly) without logging or re-raising.
- Flag `assert` used for runtime validation of external input (stripped under `python -O`).

## `None` vs Falsy Boundaries & Identity
- Flag `if not x:` or `x or default` when `0`, `0.0`, `""`, `False`, or `[]` are valid domain values; require `if x is None:`.
- Flag `is` / `is not` comparing against literals (`str`, `int`, `tuple`) instead of `==` / `!=`.

## Injection & Unsafe Deserialization
- Flag `subprocess.*(..., shell=True)` or `os.system(...)` with interpolated/external input; require argument list (`shell=False`).
- Flag `pickle.loads`, `marshal.loads`, `yaml.load(...)` without `SafeLoader` (`yaml.safe_load`), or `eval`/`exec` on untrusted data.
- Flag SQL queries built with f-strings, `%`, or `+` concatenation instead of parameterized bindings.

## Async Blocking & Resource Management
- Flag blocking sync I/O inside `async def` (`time.sleep`, `requests.*`, `subprocess.run`, sync DB/HTTP clients) stalling the event loop.
- Flag `asyncio.create_task(...)` whose task reference is discarded (can be GC'd mid-flight) or coroutines never awaited.
- Flag text `open(...)` without a `with` context manager or without explicit `encoding="utf-8"` (platform-dependent locale default).
