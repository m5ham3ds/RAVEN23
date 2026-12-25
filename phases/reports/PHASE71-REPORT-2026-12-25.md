# PHASE71 report — Persistent source manifest integrity

Date: 25 December 2026  
Repository: `m5ham3ds/RAVEN23`  
Branch: `main`

## Root cause

A disk revision stores a SHA-256 hash of the sanitized manifest JSON. On load, the code was verifying the hash by parsing the JSON into a Dart `SourceRepositoryManifest` model and re-serializing it. Legacy source aliases/defaulted fields can change during that conversion, so a valid persisted revision could be reported as corrupt. The cache-first path then had no usable catalogue after a process restart.

## Fix

Disk-backed verification now hashes the exact persisted manifest JSON object. Memory-only revisions still use the original in-memory model hash. All other integrity controls remain enabled, including document content hashes and safe body path checks.

## Acceptance boundary

The persistent artifact-store regression test now exercises a second store instance and must pass before APK build proceeds. No claim is made yet that physical playback has been verified; that still requires installing the resulting APK and trying movie/episode playback with a slow or unavailable repository.
