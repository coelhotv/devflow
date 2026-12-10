# Swift Audit Card (`*.swift`)

> High-precision defect checklist only. Ignore formatting, naming, and SwiftLint style preferences.

## Crash Paths & Unchecked Access
- Flag force-unwrap (`!`), `try!`, `as!`, and implicitly unwrapped optionals (`T!`) on external payloads, JSON decoding, JS/RN bridge inputs, `UserDefaults`, or HealthKit samples.
- Flag unchecked `Array` indexing (`samples[0]`, `items[i]`) without `.first` / bounds check (`indices.contains(i)`).
- Flag `fatalError` / `preconditionFailure` on reachable runtime error paths instead of typed error propagation.

## ARC Retain Cycles & Lifetime
- Flag strong `self` capture inside `@escaping` closures stored on `self` (callbacks, `Timer.scheduledTimer`, `NotificationCenter.addObserver`, Combine `.sink` stored in `self.cancellables`).
- Flag `[unowned self]` in escaping or async closures (`Task`, network callbacks, timers) where `self` can deallocate before execution — require `[weak self]`.
- Flag `NotificationCenter` observers, `Timer`, or `HKObserverQuery` started without teardown on deinit/dismissal.

## Swift Concurrency & Actor Isolation
- Flag `actor` reentrancy bugs: state/invariants checked *before* an `await` and assumed still valid *after* `await` (other tasks can mutate actor state across suspension).
- Flag UI/`@Published`/`@Observable` state mutated off `@MainActor` from background tasks or completion handlers.
- Flag `.task(id:)` or `Task` handlers not checking `Task.isCancelled` (or `try Task.checkCancellation()`) before committing state, allowing stale async responses to overwrite newer state.
- Flag `CheckedContinuation` / `UnsafeContinuation` paths that can resume twice or leak without resuming on an error/early return, and `@unchecked Sendable` / `nonisolated(unsafe)` without synchronization.

## HealthKit, PII & Secret Leakage
- Flag HealthKit data, PII, auth tokens, or credentials logged via `print`, `NSLog`, or `Logger` without `privacy: .private` / redaction, or written to unencrypted `UserDefaults`.
- Flag HealthKit queries omitting authorization/empty-data handling or background delivery completion callbacks.
