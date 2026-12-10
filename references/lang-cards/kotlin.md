# Kotlin Audit Card (`*.kt`, `*.kts`)

> High-precision defect checklist only. **FORBIDDEN** to flag style (`when` vs `if`, expression body `=`, naming, `val` vs `var`, `Sequence` micro-style).

## Null-Safety & RN / Expo / JNI Bridge
- Flag non-null assertion `!!` and unguarded Java/Android SDK platform types (`T!`) that can return `null` at runtime (e.g., `Intent.getStringExtra`, `Bundle`, `ConnectivityManager`, `Activity`).
- Flag React Native / Expo module `Promise` bugs: `promise.resolve(...)` or `promise.reject(...)` called more than once across branches, or left dangling (never settled) on an exception or early-return path.

## Coroutines & Lifecycle
- Flag `GlobalScope.launch` / `GlobalScope.async` (unstructured concurrency leaking past component lifecycle).
- Flag `CoroutineScope` owned by a module/activity/service not cancelled in lifecycle teardown (`onCatalystInstanceDestroy`, `invalidate`, `onDestroy`, `onCleared`).
- Flag `catch (e: Exception)` or `runCatching { ... }` inside `suspend` functions or coroutines that swallows `CancellationException` without rethrowing (breaks structured cancellation).
- Flag blocking I/O (`Thread.sleep`, synchronous network/file reads) on `Dispatchers.Main` or inside `Dispatchers.Default`.

## Closeable Resource Leaks
- Flag `Cursor`, `InputStream`, `OutputStream`, `ParcelFileDescriptor`, `TypedArray`, `BufferedReader`, or `MediaMetadataRetriever` opened without `.use { ... }` (or `.recycle()` / `try-finally` close on every path).

## Android API Level & Permission Guards
- Flag Android framework APIs added above `minSdkVersion` called without an explicit `if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.*)` guard.
- Flag dangerous-permission or foreground-service/alarm APIs missing `SecurityException` handling or runtime permission check before invocation.
