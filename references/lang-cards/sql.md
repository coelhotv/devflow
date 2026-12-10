# SQL Audit Card (`*.sql`)

> High-precision defect checklist only. Ignore formatting, casing, and dialect style.

## Destructive DDL & Locks
- Flag `DROP TABLE`, `DROP COLUMN`, `TRUNCATE`, or `DELETE` without `WHERE` lacking archive/backfill/safe down-path.
- Flag `ALTER TABLE ... ADD COLUMN ... NOT NULL` without `DEFAULT` or backfill covering existing rows.
- Flag `CREATE INDEX` or `DROP INDEX` on live/large tables without `CONCURRENTLY` (takes `ACCESS EXCLUSIVE` / table lock).
- Flag type narrowing (`VARCHAR(n)`, numeric downcast) or `UNIQUE` addition without deduplicating existing rows.

## Three-Valued NULL Logic
- Flag `NOT IN (subquery)` when the subquery column can be `NULL` (evaluates to `UNKNOWN`, returning zero rows); require `NOT EXISTS` or `WHERE col IS NOT NULL`.
- Flag `= NULL` or `!= NULL` / `<> NULL` instead of `IS NULL` / `IS NOT NULL`.

## RLS & Multi-Tenant Isolation
- Flag any new/modified RLS policy, view, or RPC missing an `auth.uid()`, `user_id`, or tenant predicate, or using `USING (true)` / `WITH CHECK (true)` on tenant-owned tables without an explicit service-role/public justification.
- Flag `SECURITY DEFINER` functions missing a pinned `SET search_path = public, pg_temp` or interpolating dynamic SQL in `EXECUTE`.

## Postgres / Supabase Grants (`ADR-119` / `R-325`)
- New or `DROP + CREATE` objects in `public` start closed: verify minimal explicit `GRANT` (`SELECT`/`INSERT`/`UPDATE`/`DELETE`/`EXECUTE`) only to required roles; `DROP ...` + `CREATE ...` without re-granting causes `42501 permission denied`.
- Flag `GRANT ALL` or `TRUNCATE` granted to `authenticated`, or any `GRANT` to `anon` outside an explicit allowlist.
- **DO NOT** flag missing `REVOKE ... FROM anon` as a bug.

## Constraints & Test Parity
- Verify `CHECK (...)` enum/status lists match application Zod/TS enums verbatim; flag drifted or missing values.
- When sibling `.test.sql` tests exist in the PR, verify new constraints, RLS policies, and RPCs have coverage assertions.
