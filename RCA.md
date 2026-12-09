# n8n Data Injection Incident — Root-Cause Analysis

## Executive summary
The primary root cause was the 115,343,360-byte payload sent by the `n8n-payload-worker` before JSON serialization. The JavaScript data runner could not serialize the string and failed at `JSON.stringify` (`RangeError: Invalid string length`). The 300-second execution timeout was a secondary symptom: execution never recovered after serialization failed and remained stalled until its configured task-runner deadline.

## Evidence timeline
- `2026-11-30T10:00:01Z`: the worker log records `INFO Starting Data Injection for PG DB batch=all`.
- `2026-11-30T10:00:04Z`: the worker records `ERROR RangeError: Invalid string length at JSON.stringify (payload_bytes=115343360)`.
- `2026-11-30T10:05:04Z`: the worker records `ERROR Task execution timed out after 300 seconds` and exits 1.

The payload is created as `110 * 1024 * 1024` bytes, so the log's 115,343,360-byte value is consistent with the code under test. The worker is now bounded with `mem_limit: 256m`; if a future process exceeds that limit, Docker records `OOMKilled=true` and a non-zero container exit instead of allowing the host to become memory constrained.

## Root cause versus timeout
Increasing the reverse-proxy timeout would not repair serialization. It would only delay the HTTP failure and permit the stalled task to consume resources longer. Removing memory limits would similarly make host-wide OOM more likely. The containment fix is to reject or chunk oversized workflow payloads, enforce bounded worker memory, and retain observability around serialization and task-runner failures.

## Containment and follow-up
1. Batch large database ingestion jobs below runner limits.
2. Preserve a `mem_limit` on every automation and database container.
3. Alert on worker restarts/OOM and task-runner failures.
4. Review upstream workflow retries and idempotency before re-enabling the batch.

Inspect live evidence with `docker inspect n8n-payload-worker`, `docker logs n8n-payload-worker --timestamps`, and `docker logs pgvector --timestamps` after starting the stack. Do not draw an OOM conclusion unless Docker's inspect result contains `OOMKilled: true` for the worker.
